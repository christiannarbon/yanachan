#!/usr/bin/env bash
# Installs the chart once per values file into its own Pod Security "restricted"
# namespace, and checks over HTTP that it runs as configured.
#
#   KUBECONFIG=/tmp/kind.kubeconfig scripts/chart-install-test.sh charts/yanachan/ci/*-values.yaml
#
# Expects the image the values files name (yanachan:ci) to be loaded into the
# cluster already. Refuses anything but a kind cluster, and never falls back to
# ~/.kube/config.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
CHART=$ROOT/charts/yanachan
REL=yanachan
APP_SELECTOR=app.kubernetes.io/name=yanachan,app.kubernetes.io/instance=$REL
# busybox 1.38.0, multi-arch index digest checked 2026-11-13.
BUSYBOX=busybox:1.38.0@sha256:a46257e06c82ad85242d0d38077d0a52d9896389ca60a1a59d3463db586e5fa4

[ $# -gt 0 ] || { echo "usage: KUBECONFIG=... $0 VALUES_FILE..." >&2; exit 2; }
[ -n "${KUBECONFIG:-}" ] || { echo "set KUBECONFIG to the test cluster's kubeconfig; ~/.kube/config is never used" >&2; exit 2; }
ctx=$(kubectl config current-context)
case "$ctx" in
  kind-*) ;;
  *) echo "refusing to run against $ctx: only a kind cluster is disposable" >&2; exit 2 ;;
esac

ns=""
pf_pid=""
client_secret=ci-placeholder-client-secret

stop_forward() {
  if [ -n "$pf_pid" ]; then kill "$pf_pid" 2>/dev/null || true; wait "$pf_pid" 2>/dev/null || true; pf_pid=""; fi
}

dump() {
  local rc=$?
  stop_forward
  if [ "$rc" -ne 0 ] && [ -n "$ns" ]; then
    echo "--- failed in namespace $ns; pods:" >&2
    kubectl -n "$ns" get pods -o wide >&2 || true
    kubectl -n "$ns" describe pods >&2 || true
    for p in $(kubectl -n "$ns" get pods -o name 2>/dev/null); do
      echo "--- logs $p" >&2
      kubectl -n "$ns" logs "$p" --all-containers --tail=50 >&2 || true
    done
  fi
  exit "$rc"
}
trap dump EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

# kubectl port-forward to a random local port; sets $port and $pf_pid.
forward() {
  stop_forward
  local log
  log=$(mktemp)
  kubectl -n "$ns" port-forward "$1" :19080 >"$log" 2>&1 &
  pf_pid=$!
  for _ in $(seq 1 30); do
    port=$(sed -n 's/^Forwarding from 127\.0\.0\.1:\([0-9]*\) .*/\1/p' "$log" | head -1)
    [ -n "$port" ] && break
    sleep 1
  done
  rm -f "$log"
  [ -n "$port" ] || fail "port-forward to $1 did not start"
}

# The app pins the Host header; localhost is always allowed, and is the
# public URL's host in the ci files.
code() { curl -s -o /dev/null -w '%{http_code}' -H 'Host: localhost:19080' "$@"; }

check_http() {
  local mode=$1
  forward "svc/$REL"
  local base=http://127.0.0.1:$port
  curl -sf -H 'Host: localhost:19080' "$base/api/health" | grep -q '"status":"ok"' || fail "/api/health"
  curl -sf -H 'Host: localhost:19080' "$base/" | grep -q 'id="app"' || fail "/ has no app"
  curl -sf -H 'Host: localhost:19080' "$base/api/auth/status" | grep -q "\"authMode\":\"$mode\"" || fail "authMode is not $mode"
  [ "$(code "$base/api/board")" = 401 ] || fail "/api/board is not 401"
  [ "$(curl -s -o /dev/null -w '%{http_code}' -H 'Host: evil.example' "$base/api/auth/status")" = 403 ] \
    || fail "an unknown Host is not refused"

  if [ "$mode" = server ]; then
    [ "$(code -X POST "$base/api/auth/device/start")" = 404 ] || fail "device flow is not 404 in server mode"
    local headers
    headers=$(curl -s -o /dev/null -D - -H 'Host: localhost:19080' "$base/api/auth/login")
    head -1 <<<"$headers" | grep -q ' 302' || fail "/api/auth/login is not a 302"
    local location
    location=$(grep -i '^location:' <<<"$headers" | tr -d '\r' | cut -d' ' -f2-)
    case "$location" in https://github.com/login/oauth/authorize*) ;; *) fail "login redirects to $location" ;; esac
    grep -q 'client_id=ci-placeholder-client-id' <<<"$location" || fail "login has no client_id"
    grep -q 'code_challenge_method=S256' <<<"$location" || fail "login has no PKCE"
    [ "$(code "$base/api/ready")" = 200 ] || fail "/api/ready is not 200"
  fi
  stop_forward
}

# Neither the client secret nor the Redis password may reach any log.
check_logs() {
  local p
  for p in $(kubectl -n "$ns" get pods -o name); do
    if kubectl -n "$ns" logs "$p" --all-containers 2>/dev/null \
        | grep -q -F -e "$client_secret" -e "$redis_password"; then
      fail "a secret is in the log of $p"
    fi
  done
}

restarts() {
  kubectl -n "$ns" get pods -l "$APP_SELECTOR" \
    -o jsonpath='{range .items[*]}{.metadata.name}={.status.containerStatuses[0].restartCount}{"\n"}{end}' | sort
}

# Readiness follows Redis: with Valkey gone the pods leave the Service but are
# not restarted, and come back when it does.
check_readiness_follows_redis() {
  local before pod
  before=$(restarts)
  [ "$(wc -l <<<"$before")" -eq 2 ] || fail "expected two app pods, got: $before"
  kubectl -n "$ns" scale statefulset/$REL-valkey --replicas=0 >/dev/null
  kubectl -n "$ns" wait --for=condition=Ready=false pod -l "$APP_SELECTOR" --timeout 60s >/dev/null
  pod=$(kubectl -n "$ns" get pods -l "$APP_SELECTOR" -o jsonpath='{.items[0].metadata.name}')
  forward "pod/$pod"
  [ "$(code "http://127.0.0.1:$port/api/health")" = 200 ] || fail "/api/health is not 200 without Valkey"
  [ "$(code "http://127.0.0.1:$port/api/ready")" = 503 ] || fail "/api/ready is not 503 without Valkey"
  stop_forward
  sleep 60
  [ "$(restarts)" = "$before" ] || fail "app pods restarted without Valkey: $(restarts)"
  kubectl -n "$ns" scale statefulset/$REL-valkey --replicas=1 >/dev/null
  kubectl -n "$ns" wait --for=condition=Ready pod -l "$APP_SELECTOR" --timeout 120s >/dev/null
}

# A one-shot busybox pod that tries the Valkey port; prints REACHABLE or BLOCKED.
probe_valkey() {
  local pns=$1 name=$2 labels=$3
  kubectl -n "$pns" apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: $name
  labels: {$labels}
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  securityContext:
    runAsNonRoot: true
    runAsUser: 65534
    seccompProfile: {type: RuntimeDefault}
  containers:
    - name: probe
      image: $BUSYBOX
      command: [sh, -c, "nc -z -w 3 $REL-valkey.$ns.svc.cluster.local 6379 && echo REACHABLE || echo BLOCKED"]
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities: {drop: [ALL]}
EOF
  kubectl -n "$pns" wait --for=jsonpath='{.status.phase}'=Succeeded "pod/$name" --timeout 120s >/dev/null
  kubectl -n "$pns" logs "$name"
  kubectl -n "$pns" delete pod "$name" --wait=false >/dev/null
}

# kindnet enforces NetworkPolicy, so only the app's pods reach the bundled Valkey.
check_valkey_isolation() {
  local outsider=$ns-outsider
  kubectl create namespace "$outsider" >/dev/null
  kubectl label namespace "$outsider" pod-security.kubernetes.io/enforce=restricted >/dev/null
  [ "$(probe_valkey "$outsider" outsider 'app: outsider')" = BLOCKED ] \
    || { kubectl delete namespace "$outsider" --wait=false >/dev/null; fail "Valkey is reachable from another namespace"; }
  kubectl delete namespace "$outsider" --wait=false >/dev/null
  [ "$(probe_valkey "$ns" app-probe "app.kubernetes.io/name: yanachan, app.kubernetes.io/instance: $REL")" = REACHABLE ] \
    || fail "Valkey is not reachable from a pod with the app's labels"
}

n=0
for file in "$@"; do
  n=$((n + 1))
  ns=yana-ci-$n
  render=$(helm template "$REL" "$CHART" -f "$file")
  mode=$(grep -A1 'name: GHDASH_AUTH_MODE' <<<"$render" | sed -n 's/.*value: "\(.*\)"/\1/p')
  bundled=false
  grep -q '^kind: StatefulSet' <<<"$render" && bundled=true

  kubectl create namespace "$ns" >/dev/null
  kubectl label namespace "$ns" \
    pod-security.kubernetes.io/enforce=restricted \
    pod-security.kubernetes.io/enforce-version=latest >/dev/null
  # Generated per run and never written to disk.
  redis_password=$(head -c24 /dev/urandom | base64 | tr -d '/+=')
  kubectl -n "$ns" create secret generic "$REL" \
    --from-literal=github-client-secret="$client_secret" \
    --from-literal=session-keys="$(head -c32 /dev/urandom | base64)" \
    --from-literal=redis-password="$redis_password" >/dev/null

  if [ "$mode" = server ] && [ "$bundled" = false ]; then
    kubectl -n "$ns" apply -f "$CHART/ci/valkey.yaml" >/dev/null
    kubectl -n "$ns" rollout status deploy/valkey --timeout 120s >/dev/null
  fi

  helm install "$REL" "$CHART" -n "$ns" -f "$file" --wait --timeout 180s >/dev/null
  helm test "$REL" -n "$ns" | grep -qE 'Phase:[[:space:]]+Succeeded' || fail "helm test did not succeed"
  expected=$(helm get values "$REL" -n "$ns" -a -o json | jq -r .auth.mode)
  [ "$expected" = "$mode" ] || fail "rendered mode $mode, release says $expected"

  check_http "$mode"

  if [ "$mode" = server ]; then
    # The bundled Valkey keeps its data on a PVC; the app never has one.
    app_pvcs=$(kubectl -n "$ns" get pvc -o name | grep -v "/data-$REL-valkey-" || true)
    [ -z "$app_pvcs" ] || fail "server mode has a PVC: $app_pvcs"
    if [ "$bundled" = true ]; then
      kubectl -n "$ns" get statefulset "$REL-valkey" >/dev/null || fail "no bundled Valkey"
    else
      if kubectl -n "$ns" get statefulset -o name | grep -q valkey; then fail "a Valkey StatefulSet next to an external Redis"; fi
    fi
    ready=$(kubectl -n "$ns" get deploy "$REL" -o jsonpath='{.status.readyReplicas}')
    want=$(kubectl -n "$ns" get deploy "$REL" -o jsonpath='{.spec.replicas}')
    [ "$ready" = "$want" ] || fail "$ready of $want replicas Ready"
    check_logs
    if [ "$(basename "$file")" = server-values.yaml ]; then
      check_readiness_follows_redis
      check_valkey_isolation
      check_logs
    fi
  fi

  # Local mode's Recreate strategy means a short outage, hence --wait.
  helm upgrade "$REL" "$CHART" -n "$ns" -f "$file" --wait --timeout 180s >/dev/null
  helm uninstall "$REL" -n "$ns" --wait >/dev/null
  if [ "$mode" = local ]; then
    kubectl -n "$ns" get pvc "$REL-state" >/dev/null || fail "uninstall deleted the local-mode PVC"
  fi
  kubectl delete namespace "$ns" --timeout 180s >/dev/null
  ns=""
  echo "ok $file"
done
