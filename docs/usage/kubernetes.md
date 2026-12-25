# Kubernetes

This page is the **developer loop** on a local cluster. To deploy for an
organisation, install the published chart in server mode: see
[Installing the chart](../../examples/README.md) and the
[chart README](../../charts/yanachan/README.md).

One command up, one command down. Aimed at a local cluster — minikube by
default.

```sh
make k8s-up      # cluster, image, secret, deploy, wait, tunnel
make k8s-down    # tunnel down, delete, wait for the namespace to go
```

`make k8s-up` is the whole sequence: it starts minikube if it is not running,
builds the image from your working tree and loads it into the node (it never
pulls from GHCR), applies the secret, installs the chart in **local mode** with
`helm upgrade --install --wait`, then opens a background port-forward and polls
`/api/health` until it answers. It prints the URL when it is ready. Run it again
after a code change: the rebuilt image rolls the pod.

Local mode is one developer, their own `gh` token, reached through the tunnel:
no OAuth App and no Valkey. To run the dashboard for a team, use the chart in
server mode, its default, with worked examples for
[server mode behind an Ingress or HTTPRoute](../../charts/yanachan/examples/server-mode/README.md)
and for
[local mode behind oauth2-proxy](../../charts/yanachan/examples/oauth2-proxy/README.md).
Its Redis side is described in [The bundled Valkey](bundled-valkey.md).

For platform teams, `charts/yanachan/examples/` also holds values files, each
explained in its header:
[a complete production install](../../charts/yanachan/examples/production.yaml),
[an internal registry mirror](../../charts/yanachan/examples/air-gapped.yaml),
[an egress proxy and a corporate CA](../../charts/yanachan/examples/corporate-proxy.yaml),
[OpenShift](../../charts/yanachan/examples/openshift.yaml),
[credentials from External Secrets](../../charts/yanachan/examples/external-secrets.yaml)
and [GitHub Enterprise Server](../../charts/yanachan/examples/ghes.yaml) (untested).
The chart validates its values against `values.schema.json`, so a misspelt key
or a value of the wrong shape fails the install instead of being ignored. It
never creates the Secret; the app reads it only at start, so run
`kubectl rollout restart` after changing it.

## Targets

| Target | What it does |
| --- | --- |
| `make k8s-up` | everything, then a tunnel on <http://localhost:19080> |
| `make k8s-down` | uninstalls the release, deletes the PVC, waits for the namespace |
| `make k8s-status` | pods, PVC, service, and whether the tunnel is alive |
| `make k8s-logs` | follow the pod logs |
| `make k8s-tunnel` | restart the background port-forward |
| `make k8s-untunnel` | stop it |
| `make k8s-open` | port-forward in the foreground instead |
| `make k8s-restart` | roll the pod, to pick up a changed secret or image |
| `make k8s-load` | rebuild the image and push it into the node |
| `make k8s-validate` | lint the chart and schema-check the developer-loop render |

The background tunnel keeps its pid in `.k8s-portforward.pid` and its output in
`.k8s-portforward.log`, both at the repository root, so `k8s-down` and
`make down` can always find and stop it.

## Layout

```
charts/yanachan/            the chart, the same one organisations install
deploy/values-local.yaml    the developer loop's values: local mode, image yanachan:dev, laptop-sized
```

The release is `yanachan` in the namespace `yana-chan-4k`, so the objects are
the Deployment, Service and Secret `yanachan` and the PVC `yanachan-state`.
`k8s-up` labels the namespace Pod Security `restricted`, the policy the chart is
tested against. `CHART_VALUES` points at another values file:

```sh
make k8s-up CHART_VALUES=$HOME/yana-values.yaml
```

Upgrading from the old kustomize manifests? See
[Migrating from the kustomize manifests](migrating-from-kustomize.md).

## The token in the cluster

`make k8s-secret` runs as part of `k8s-up`. If your gh CLI is logged in it asks
before doing anything:

```
  Forward your gh CLI token into the cluster? [y/N]
```

Answer no and the app comes up with no token, ready for the OAuth device flow.
Answer yes and the token is stored in the `yanachan` secret, which the pod
reads as `GH_TOKEN` — and the app still makes you approve it on the first screen
before it is used. Set `GH_TOKEN=...` in the environment to skip the prompt,
which is also what happens when there is no terminal attached.

Both secret keys — `gh-token` and `github-client-id` — are optional in local
mode, so the pod starts without a secret at all.

Changing the secret after the pod is running needs `make k8s-restart`.

## Exposing it

In local mode the service is ClusterIP and the tunnel is the way in. The pod
holds a GitHub token and has no login of its own, so the chart refuses an
Ingress, an HTTPRoute or a non-ClusterIP service in local mode unless
`exposure.authenticatedBy` names the authenticating proxy in front of it
([the oauth2-proxy example](../../charts/yanachan/examples/oauth2-proxy/README.md)).
The proxy's hostname then has to be in `GHDASH_ALLOWED_HOSTS`, which the chart
fills from the route hosts. See [the security model](../tech/architecture/security.md).

For a dashboard several people share on a hostname, use
[server mode](authentication.md#server-mode) instead, which signs each of them
in ([the server-mode example](../../charts/yanachan/examples/server-mode/README.md)).

## Pod hardening

Set by the chart in every mode, and covered by its unit tests:

- `runAsNonRoot`, uid 10001, `seccompProfile: RuntimeDefault`
- `readOnlyRootFilesystem: true`, with an `emptyDir` on `/tmp`
- all capabilities dropped, no privilege escalation
- `automountServiceAccountToken: false` — the pod never talks to the Kubernetes
  API, so it has no business holding a service account token
- in local mode, `strategy: Recreate` and one replica, because the state
  directory is a ReadWriteOnce volume that the old pod must release first

## State

On the PVC `yanachan-state`, mounted at `/data`. The chart keeps the PVC on
`helm uninstall`, so a reinstall finds the stored session again. **`make
k8s-down` deletes the PVC on purpose**, and with it the stored session — you
will sign in again next time.

Things not coming up? [Kubernetes troubleshooting](../tech/troubleshooting/kubernetes.md).
