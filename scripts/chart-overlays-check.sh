#!/usr/bin/env bash
# Renders the examples/ overlays from this repository's chart and checks what
# they produce: the kustomize overlay through kustomize's helmCharts, the
# external-Redis values through helm template, and the Argo CD and Flux
# manifests against their CRD schemas.
#
#   K8S_VERSION=1.37.3 scripts/chart-overlays-check.sh
#
# Needs kustomize 5.8.1 or newer (older ones call a flag Helm 4 removed), Helm
# and kubeconform on PATH.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
k8s="${K8S_VERSION:?set K8S_VERSION to the Kubernetes version to validate against}"
crds='https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "  ok $*"; }
# The value line that follows an env var's name in a render.
env_value() { grep -A1 "name: $1\$" "$2" | tail -n1; }

kustomize version
out="$tmp/kustomize.yaml"
kustomize build --enable-helm --load-restrictor LoadRestrictionsNone "$root/examples/kustomize-local" >"$out"

grep -q 'team.example.com/owner' "$out" || fail "kustomize: the patch was not applied"
ok "kustomize: patch applied"
[[ "$(env_value GHDASH_AUTH_MODE "$out")" == *'value: server'* ]] || fail "kustomize: not server mode"
ok "kustomize: server mode"
[[ "$(env_value GHDASH_REDIS_URL "$out")" == *yanachan-valkey* ]] || fail "kustomize: the bundled Valkey is not wired"
ok "kustomize: bundled Valkey wired"
grep -q '^kind: StatefulSet' "$out" || fail "kustomize: no Valkey StatefulSet"
ok "kustomize: Valkey StatefulSet rendered"
# The Valkey's own volume comes from volumeClaimTemplates, so any PVC object is the app's.
! grep -q '^kind: PersistentVolumeClaim' "$out" || fail "kustomize: an app PVC was rendered"
ok "kustomize: no app PVC"
! grep -q '^kind: Secret' "$out" || fail "kustomize: a Secret was rendered"
ok "kustomize: no Secret"
! grep -q 'helm.sh/hook: test' "$out" || fail "kustomize: the helm test Pod was rendered (skipTests)"
ok "kustomize: no test Pod"
kubeconform -strict -summary -kubernetes-version "$k8s" "$out"

out="$tmp/external-redis.yaml"
helm template yanachan "$root/charts/yanachan" -f "$root/examples/external-redis/values.yaml" >"$out"
! grep -q '^kind: StatefulSet' "$out" || fail "external-redis: the bundled Valkey was rendered"
ok "external-redis: no bundled Valkey"
[[ "$(env_value GHDASH_REDIS_URL "$out")" == *'rediss://redis.example.internal:6378/0'* ]] \
  || fail "external-redis: GHDASH_REDIS_URL is not the external URL"
ok "external-redis: external URL"
kubeconform -strict -summary -kubernetes-version "$k8s" "$out"

out="$tmp/values-only.yaml"
helm template yanachan "$root/charts/yanachan" -f "$root/examples/values-only/values.yaml" >"$out"
! grep -q '^kind: PersistentVolumeClaim' "$out" || fail "values-only: an app PVC was rendered"
ok "values-only: rendered, no app PVC"
kubeconform -strict -summary -kubernetes-version "$k8s" "$out"

kubeconform -strict -summary -kubernetes-version "$k8s" \
  -schema-location default -schema-location "$crds" \
  "$root/examples/argocd/application.yaml" \
  "$root/examples/flux/ocirepository.yaml" \
  "$root/examples/flux/helmrelease.yaml"
