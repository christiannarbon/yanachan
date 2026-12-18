# Installing the chart in your own repository

Every example here is an organisation install in **server mode**: each person
signs in with their own GitHub account through an OAuth App, two stateless
replicas serve them, and sessions and settings go to the chart's **bundled
Valkey** (see [The bundled Valkey](../docs/usage/bundled-valkey.md)). Nothing to
install for Redis. For a managed Redis or Valkey instead, start from
[`external-redis/`](external-redis/). A GKE example with Memorystore for
Valkey is planned under `charts/yanachan/examples/gke/`.

None of them needs this repository. They pull the published chart,
`oci://ghcr.io/christiannarbon/charts/yanachan`, and add your configuration on
top, the way you would for any other vendor chart.

## Which one to choose

| Example | Choose it when |
| :- | :- |
| [`values-only/`](values-only/) | You run `helm install` / `helm upgrade` yourself, or from a pipeline. The simplest: one values file. |
| [`external-redis/`](external-redis/) | The same, with your own managed Redis or Valkey instead of the bundled one. |
| [`kustomize/`](kustomize/) | Your deployment repository is kustomize, or you need a change the chart has no value for (an annotation, a sidecar, a label your policy engine wants). Kustomize renders the chart, then applies your patches. |
| [`argocd/`](argocd/) | Argo CD syncs your cluster. One `Application` pulls the chart and holds the values. |
| [`flux/`](flux/) | Flux syncs your cluster. An `OCIRepository` pulls the chart and a `HelmRelease` holds the values. |
| GKE (planned, `charts/yanachan/examples/gke/`) | Google Kubernetes Engine with Memorystore for Valkey and Workload Identity. |

The chart's own [values examples](../charts/yanachan/examples/) (air-gapped,
corporate proxy, OpenShift, GitHub Enterprise Server, External Secrets) are
values files you can merge into any of these.

## The chart version

Every example pins `0.1.0`, never a range. A range lets a chart upgrade reach
your cluster without a commit in your repository. To upgrade, read the
[changelog](../CHANGELOG.md), then change the one version line in the example
you use: `--version` for Helm, `version:` for kustomize, `targetRevision:` for
Argo CD, `ref.semver:` for Flux. The chart version and the image version are
the same number, so the image moves with it.

## Before you start

1. **Create the OAuth App** as described in
   [GitHub OAuth App or GitHub App](../docs/usage/github-app.md), with the
   callback URL `https://yana.example.com/api/auth/callback` (your host). Its
   client ID goes in `auth.clientId`; it is not a secret.
2. **Create the Secret** `yanachan` in the namespace `yana-chan-4k`, with three
   keys: `github-client-secret` (from the OAuth App), `session-keys` and
   `redis-password`. With the bundled Valkey, `redis-password` is a value you
   generate once; with an external Redis it is that service's password. The
   examples never contain it, and it never goes into Git as plain text. Three
   ways to create it follow.

The session keys can open every GitHub token stored in Valkey, and the Valkey
password lets anyone who can reach Valkey read those sealed tokens. Treat both
like the tokens themselves.

### 1. By hand, once

```sh
kubectl create namespace yana-chan-4k
read -rs CLIENT_SECRET   # paste the OAuth App's client secret, then Enter
kubectl -n yana-chan-4k create secret generic yanachan \
  --from-literal=github-client-secret="$CLIENT_SECRET" \
  --from-literal=session-keys="$(head -c32 /dev/urandom | base64)" \
  --from-literal=redis-password="$(head -c24 /dev/urandom | base64)"
unset CLIENT_SECRET
```

The easiest to get wrong: typing the client secret into the command puts it in
your shell history, hence `read -rs`. The generated values never appear on
screen. Nothing is in Git, so a rebuilt cluster needs the Secret created again,
and a new `session-keys` signs everyone out.

### 2. Sealed Secrets

With [Sealed Secrets](https://github.com/bitnami-labs/sealed-secrets) in the
cluster, build the same Secret with `--dry-run=client -o yaml`, pipe it through
`kubeseal`, and commit the `SealedSecret`. Only the controller in your cluster
can decrypt it. Never commit the unsealed YAML, and do not keep it in a
temporary file.

### 3. External Secrets

With [External Secrets](https://external-secrets.io), an `ExternalSecret` pulls
`github-client-secret`, `session-keys` and `redis-password` from your secret
manager into the Secret `yanachan`. The chart's
[`external-secrets.yaml`](../charts/yanachan/examples/external-secrets.yaml)
has the mapping for every key. Your secret manager then holds the session keys:
do not back it up to the same place as the Valkey volume.

In Argo CD and Flux, the `SealedSecret` or `ExternalSecret` can live next to
the release; their READMEs say how to order the two.

## Replace before you install

`yana.example.com`, `your-org`, `your-oauth-app-client-id`,
`your-ingress-class` and `team.example.com` are placeholders.
`yana.example.com` must be the same host in `auth.publicURL`, the route and
the OAuth App's callback URL.
