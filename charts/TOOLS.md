# Chart tooling

Every tool the chart's checks use, pinned. Each version was read from the
tool's release page on the date given; bump it there, here, and wherever the
last column says, together.

| Tool | Version | Checked | Used in | Install |
| --- | --- | --- | --- | --- |
| Helm 4 | `v4.3.2` | 2026-12-04 | `chart.yml` (lint, schema, install) | `azure/setup-helm` in CI; locally `brew install helm` |
| Helm 3 | `v3.22.1` | 2026-12-04 | `chart.yml` (lint) | `azure/setup-helm` in CI |
| helm-unittest | `v1.3.0` | 2026-12-04 | `chart.yml` (lint), `make chart-test` | the release tarball, checked against its sha256 and unpacked into `$HELM_PLUGINS` (below) |
| kubeconform | `v0.8.0` | 2026-12-04 | `chart.yml` (schema), `make chart-schema` | the release tarball, checked against its sha256 |
| helm-docs | `v1.15.1` | 2026-12-04 | `chart.yml` (docs), `make chart-docs` | `go run github.com/norwoodj/helm-docs/cmd/helm-docs@v1.15.1` (the Makefile does this) |
| kustomize | `v5.8.3` | 2026-12-18 | `chart.yml` (overlays), `make chart-overlays` | the standalone release tarball, checked against its sha256; locally `brew install kustomize`. Never `kubectl kustomize`: before 5.8.1 it calls `helm version -c`, which Helm 4 removed |
| kind | `v0.33.0` | 2026-12-04 | `chart.yml` (install), `make chart-install-test` | `helm/kind-action` in CI; locally `brew install kind` |
| `helm/kind-action` | `v1.15.2` | 2026-12-04 | `chart.yml` (install) | pinned by commit SHA |
| `azure/setup-helm` | `v5.1.0` | 2026-12-04 | `chart.yml` | pinned by commit SHA |

Kubernetes versions for the schema check: `1.35.11` and `1.37.3`, the newest
patch the [schema catalog](https://github.com/yannh/kubernetes-json-schema) has
of the oldest and newest minors in
[the support policy](../docs/usage/support-policy.md). `CHART_K8S_VERSIONS` in
the Makefile.

## helm-unittest on Helm 4

`helm plugin install https://github.com/helm-unittest/helm-unittest --version v1.3.0`
works on Helm 3. On Helm 4 it fails with
`plugin source does not support verification` unless verification is turned off
with `--verify=false` (measured on Helm v4.2.4, 2026-09-25); Helm 3 has no
`--verify` flag at all. Rather than install unverified, CI downloads the
release's platform tarball, checks it against the sha256 pinned in
`chart.yml`, and unpacks it into the plugins directory, which both Helm majors
load. The same works locally (macOS on Apple silicon shown; the tarball's
sha256 is in the release's `helm-unittest-checksum.sha`):

```sh
dir="$(helm env HELM_PLUGINS)/unittest"
mkdir -p "$dir"
curl -sSfLo /tmp/untt.tgz https://github.com/helm-unittest/helm-unittest/releases/download/v1.3.0/helm-unittest-macos-arm64-1.3.0.tgz
echo "8935d30523bcfe29775ea0a42aa2a3947cc409a5a9037a92b2aaaa2430bfd5c4  /tmp/untt.tgz" | shasum -a 256 -c
tar xzf /tmp/untt.tgz -C "$dir"
helm unittest --help
```

## helm lint on Helm 4

Helm 4's `helm lint` passes a chart whose template calls `fail`, so
`make chart-lint` also renders every values file with `helm template`. Neither
Helm major's `helm lint` takes `--api-versions`, so values files that turn on an
HTTPRoute (which needs the Gateway API) are rendered but not linted
(`CHART_NOLINT` in the Makefile).
