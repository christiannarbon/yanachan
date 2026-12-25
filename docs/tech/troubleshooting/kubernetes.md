# Troubleshooting: Kubernetes

```sh
make k8s-status    # pods, PVC, service, and whether the tunnel is alive
make k8s-logs      # follow the pod logs
```

`make k8s-status` also tells you when nothing is deployed at all.

## `make k8s-up` stops at the rollout

`helm upgrade --install --wait` gives up after five minutes. See why:

```sh
kubectl -n yana-chan-4k describe pod -l app.kubernetes.io/instance=yanachan
```

**`helm` refuses before anything starts.** Usually a value: `make k8s-validate`
renders the developer-loop values the same way and names the problem. If you
point `CHART_VALUES` at your own file, it must set `auth.mode: local`: the chart
defaults to server mode, which refuses to render without an OAuth App, a public
URL and an access policy.

**`violates PodSecurity "restricted"`.** `k8s-up` labels the namespace
`restricted`, as the chart is tested. Something in your values (an `extraEnv`
is fine; a privileged sidecar is not) asks for more than that.

**`ErrImageNeverPull` / `ImagePullBackOff`.** The image lives only in your local
cluster's node and `imagePullPolicy` is `IfNotPresent`. Load it:

```sh
make k8s-load
```

**Pending, unbound PVC.** The PVC `yanachan-state` needs a default
StorageClass (or `persistence.storageClass` in your values). On minikube
that is `standard` and it is on by default; on a bare cluster you may not have
one.

**`CreateContainerConfigError`.** Usually the secret. Both local-mode keys are
optional, so this points at something else in the env block — check the describe
output.

## The pod runs but `/api/health` never answers

The container listens on `:19080`; the chart owns `GHDASH_ADDR` and refuses an
`extraEnv` that overrides it, so the probes and the service always match.

The health endpoint is deliberately exempt from the Host allowlist so probes can
address the pod by IP — a probe failing with a 403 means something else is in
front of it.

## The tunnel dies

```sh
make k8s-tunnel      # restarts it
make k8s-untunnel    # stops it
make k8s-open        # foreground instead, so you can see it fail
```

The background port-forward keeps its pid in `.k8s-portforward.pid` and its
output in `.k8s-portforward.log`, both at the repository root. `k8s-tunnel`
polls `/api/health` for 30 seconds and reports the log path if it never comes up.

A port-forward drops when the pod restarts. `make k8s-tunnel` after any
`k8s-restart`.

## The secret did not take

The pod reads the secret at startup, so a changed secret needs a restart:

```sh
make k8s-restart
```

To check what is actually in it:

```sh
kubectl -n yana-chan-4k get secret yanachan \
  -o jsonpath='{.data.gh-token}' | base64 -d | wc -c
```

Zero bytes means `make k8s-secret` ran without a token — either you answered `N`
at the prompt, or there was no terminal attached, which is treated as "no".
Set `GH_TOKEN` in the environment to skip the prompt:

```sh
GH_TOKEN=$(gh auth token) make k8s-secret k8s-restart
```

## Changes to the chart are not taking effect

```sh
make k8s-validate    # lints the chart and schema-checks the developer-loop render
make k8s-up          # rebuilds the image and upgrades the release
```

`k8s-up` sets the image ID as a pod annotation, so a rebuilt `yanachan:dev`
rolls the pod even though the tag did not change. Then check which values file
you are on: every `k8s-*` target uses `CHART_VALUES`, by default
`deploy/values-local.yaml`. `helm get values yanachan -n yana-chan-4k` shows
what the release was installed with.

## The rollout hangs on a second pod

In local mode the chart renders `strategy: Recreate` with one replica, on
purpose: the state directory is a ReadWriteOnce volume, so the old pod must
release it before the new one can start. The chart refuses `replicaCount` above
1 in local mode for the same reason.

## `make k8s-down` deleted my session

That is what it does — the chart keeps the PVC on `helm uninstall`, and
`k8s-down` deletes it afterwards on purpose, because the session lives on it.
Sign in again next time. `make k8s-restart` is the non-destructive option when all you
want is a fresh pod.

The cluster itself survives `k8s-down`; only the app's namespace goes.

## The app 403s through the tunnel

The tunnel presents as `localhost`, which is on the allowlist, so this normally
cannot happen. If you reach the app under any other name — an Ingress, a proxy —
that name must be in `GHDASH_ALLOWED_HOSTS`. See
[networking](networking.md#403-unrecognised-host-header) and note the warning
there about authenticating proxies: the pod holds a GitHub token and has no
login of its own.
