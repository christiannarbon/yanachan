# yanachan

![Version: 0.1.0](https://img.shields.io/badge/Version-0.1.0-informational?style=flat-square) ![Type: application](https://img.shields.io/badge/Type-application-informational?style=flat-square) ![AppVersion: 0.1.0](https://img.shields.io/badge/AppVersion-0.1.0-informational?style=flat-square)

Yana-chan 4K is a pull request dashboard for GitHub: the pull requests waiting
on you, the ones you opened, and the week's activity, for every repository your
GitHub account can see. This chart runs it on Kubernetes, hardened for a Pod
Security `restricted` namespace.

## Auth modes

- **server** (the default). Every user signs in with GitHub and sees what their
  own account can see. Sessions and settings live in the chart's bundled Valkey,
  or in a Redis/Valkey you point it at, so the app pods are stateless and can
  run as several replicas.
- **local**. One stored GitHub token and no login, kept on a PVC. It is never
  exposed without an authenticating proxy in front: the chart refuses an
  Ingress, an HTTPRoute or a non-ClusterIP Service until
  `exposure.authenticatedBy` names one.

See [the security model](../../docs/tech/architecture/security.md) and
[GitHub OAuth App or GitHub App](../../docs/usage/github-app.md).

**Prerequisites:** an OAuth App (or a GitHub App) whose callback URL is your
public URL plus `/api/auth/callback`. Nothing for Redis: the chart runs its own
Valkey unless `valkey.enabled=false` (see
[The bundled Valkey](../../docs/usage/bundled-valkey.md)).

## Install

The chart never creates the Secret. Create it first:

```sh
kubectl create namespace yanachan
kubectl -n yanachan create secret generic yanachan \
  --from-literal=github-client-secret=<client-secret> \
  --from-literal=session-keys="$(head -c32 /dev/urandom | base64)" \
  --from-literal=redis-password="$(head -c24 /dev/urandom | base64 | tr -d '/+=')"
```

Then install:

```sh
helm install yanachan oci://ghcr.io/christiannarbon/charts/yanachan \
  --version 0.1.0 -n yanachan \
  --set auth.publicURL=https://<host> \
  --set auth.clientId=<client-id> \
  --set 'auth.allowedOrgs[0]=<org>'
```

Worked values files for production, an internal registry mirror, an egress
proxy, OpenShift, External Secrets and GitHub Enterprise Server are in
[`examples/`](examples/), with routes in
[`examples/server-mode/`](examples/server-mode/README.md). The values are
checked against `values.schema.json`, so a misspelt key fails the install.

## Requirements

Kubernetes: `>=1.30.0-0`

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| affinity | object | `{}` | Affinity. |
| allowedHosts | list | `[]` | Extra Host names the app answers to (GHDASH_ALLOWED_HOSTS). Ingress and HTTPRoute hosts, and the auth.publicURL host, are added automatically. |
| auth.allowAnyUser | bool | `false` | Let any GitHub user sign in (GHDASH_ALLOW_ANY_USER). Server mode needs this, allowedOrgs or allowedUsers. |
| auth.allowedOrgs | list | `[]` | Organisations whose members may sign in (GHDASH_ALLOWED_ORGS). |
| auth.allowedUsers | list | `[]` | Individual GitHub logins, or id:<n> user IDs, that may sign in (GHDASH_ALLOWED_USERS). |
| auth.clientId | string | `""` | OAuth App (the default) or GitHub App client ID (GITHUB_CLIENT_ID). Not a secret. Required in server mode; in local mode empty means the Secret's clientId key, if any. |
| auth.existingSecret | string | `""` | Secret holding the credentials. Empty means the full name. The chart never creates it. |
| auth.githubAppTokenMaxAge | string | `""` | Override for sessions with a refresh token: GitHub Apps with expiring tokens (GHDASH_GITHUB_APP_TOKEN_MAX_AGE). Refreshes are invisible, so a short value costs users nothing. Empty means tokenMaxAge. |
| auth.mode | string | `"server"` | server (every user signs in with GitHub; sessions in Redis/Valkey; stateless) or local (one stored token, no login, port-forward only, PVC). |
| auth.oauthAppTokenMaxAge | string | `""` | Override for sessions without a refresh token: OAuth Apps, and GitHub Apps with token expiry off (GHDASH_OAUTH_APP_TOKEN_MAX_AGE). Each rotation is a brief redirect for the user. Empty means tokenMaxAge. |
| auth.publicURL | string | `""` | URL users open, scheme and host only, no path (GHDASH_PUBLIC_URL). Required in server mode. The OAuth App's callback is this plus /api/auth/callback. |
| auth.redis.caConfigMap | string | `""` | ConfigMap holding the CA bundle for rediss:// with a private CA (Memorystore in-transit encryption). Mounted read-only; sets GHDASH_REDIS_CA_FILE. |
| auth.redis.caKey | string | `"ca.crt"` | Key inside the ConfigMap or Secret that holds the PEM bundle. |
| auth.redis.caSecret | string | `""` | Secret holding the CA bundle instead of a ConfigMap. Set at most one of caConfigMap and caSecret. |
| auth.redis.prefix | string | `""` | Key prefix (GHDASH_REDIS_PREFIX), so several installs can share one instance. Empty means the app default, yana:. |
| auth.redis.url | string | `""` | External Redis/Valkey URL (GHDASH_REDIS_URL), only with valkey.enabled=false. redis://host:6379/0 or rediss://host:6378 for TLS. Never put a password in it; use the redis-password Secret key. |
| auth.secretKeys.clientId | string | `"github-client-id"` | Key holding the OAuth client ID (local mode only, optional, for the device flow). |
| auth.secretKeys.clientSecret | string | `"github-client-secret"` | Key holding the GitHub client secret (server mode, required). |
| auth.secretKeys.redisPassword | string | `"redis-password"` | Key holding the Redis/Valkey password. Required with the bundled Valkey (it sets Valkey's password); optional for an external Redis. |
| auth.secretKeys.sessionKeys | string | `"session-keys"` | Key holding GHDASH_SESSION_KEYS, comma-separated base64 32-byte keys (server mode, required). |
| auth.secretKeys.token | string | `"gh-token"` | Key holding a GitHub token (local mode only, optional). |
| auth.sessionIdle | string | `""` | Idle session lifetime, a Go duration such as 168h (GHDASH_SESSION_IDLE). Empty means the app default. |
| auth.sessionMax | string | `""` | Absolute session lifetime, a Go duration such as 720h (GHDASH_SESSION_MAX). Empty means the app default. |
| auth.tokenMaxAge | string | `""` | Token rotation policy for both app kinds, a Go duration between 15m and sessionMax (GHDASH_TOKEN_MAX_AGE). Empty means the app default, 8h. |
| defaultLimit | int | `25` | Starting value for the per-query pull request cap (GHDASH_LIMIT). |
| exposure.authenticatedBy | string | `""` | Local mode only: what authenticates users in front of the dashboard, for example oauth2-proxy. Required in local mode when ingress, httpRoute or a non-ClusterIP service exposes the pod. Ignored in server mode, which authenticates by itself. |
| extraEnv | list | `[]` | Extra environment variables for the container. |
| fullnameOverride | string | `""` | Override the full resource name. With the release named yanachan this is already yanachan. |
| github.graphqlEndpoint | string | `"https://api.github.com/graphql"` | GraphQL endpoint. Change it for GitHub Enterprise Server (untested). |
| github.restEndpoint | string | `"https://api.github.com"` | REST endpoint, used only to revoke a token on sign-out. GitHub Enterprise Server: https://HOST/api/v3 (untested). |
| github.webUrl | string | `"https://github.com"` | Web URL users sign in at (web flow and device flow). Change it for GitHub Enterprise Server (untested). |
| global.imagePullSecrets | list | `[]` | Pull secrets added to the pod, for example for a private mirror. |
| global.imageRegistry | string | `""` | Registry host that replaces image.registry, for mirrors and air-gapped installs. |
| httpRoute.annotations | object | `{}` | Route annotations. |
| httpRoute.enabled | bool | `false` | Render a Gateway API HTTPRoute. Needs the Gateway API CRDs, and in local mode exposure.authenticatedBy. |
| httpRoute.hostnames | list | `[]` | Hostnames for the route. |
| httpRoute.parentRefs | list | `[]` | Gateways the route attaches to. |
| image.digest | string | `""` | Image digest (sha256:...). When set it wins over the tag. |
| image.pullPolicy | string | `"IfNotPresent"` | Image pull policy. |
| image.registry | string | `"ghcr.io"` | Registry host. Empty means the repository is used as written. |
| image.repository | string | `"christiannarbon/yanachan"` | Image repository. |
| image.tag | string | `""` | Image tag. Empty means the chart's appVersion. |
| ingress.annotations | object | `{}` | Ingress annotations, for example your controller's external-auth settings. |
| ingress.className | string | `""` | IngressClass name. |
| ingress.enabled | bool | `false` | Render an Ingress. In local mode it needs exposure.authenticatedBy. |
| ingress.hosts | list | `[]` | Hosts and paths. Paths default to / (Prefix). |
| ingress.tls | list | `[]` | TLS blocks. |
| livenessProbe | object | `{"httpGet":{"path":"/api/health","port":"http"},"initialDelaySeconds":10,"periodSeconds":30}` | Liveness: /api/health never touches Redis. |
| nameOverride | string | `""` | Override the chart name used in resource names. |
| networkPolicy.egress.dns | bool | `true` | Allow DNS to any destination on port 53. |
| networkPolicy.egress.extra | list | `[]` | Extra egress rules, for example to an HTTP proxy. |
| networkPolicy.egress.https | bool | `true` | Allow HTTPS (443) to any destination, for api.github.com. |
| networkPolicy.egress.redis.enabled | bool | `true` | Server mode: allow egress to Redis/Valkey. Ignored in local mode. |
| networkPolicy.egress.redis.port | int | `6379` | External Redis port. 6379 by default; Memorystore with in-transit encryption uses 6378. The bundled Valkey always uses 6379. |
| networkPolicy.egress.redis.to | list | `[]` | External Redis only (valkey.enabled=false): peers it lives at, any NetworkPolicyPeer passed through verbatim (ipBlock for a managed instance's private IP, podSelector for an in-cluster one). Empty means any destination on that port. Ignored with the bundled Valkey, which is allowed automatically. |
| networkPolicy.enabled | bool | `false` | Render a NetworkPolicy for the app pod. The bundled Valkey has its own, rendered whenever it is enabled. |
| networkPolicy.ingressFrom | list | `[]` | Peers allowed to reach the dashboard port, besides pods in the release namespace. Any NetworkPolicyPeer, passed through verbatim: podSelector, namespaceSelector or ipBlock (for example a cloud load balancer's health-check ranges). |
| nodeSelector | object | `{}` | Node selector. |
| pdb.enabled | bool | `false` | Render a PodDisruptionBudget (maxUnavailable 1). Server mode with replicaCount > 1 only. |
| persistence.annotations | object | `{}` | Annotations for the PVC. |
| persistence.existingClaim | string | `""` | Use an existing PVC instead of creating one. |
| persistence.size | string | `"1Gi"` | Local mode only: size of the state volume holding settings.json and session.json. Server mode mounts no volume. |
| persistence.storageClass | string | `""` | StorageClass for the state volume. Empty means the cluster default. |
| podAnnotations | object | `{}` | Extra pod annotations. |
| podLabels | object | `{}` | Extra pod labels. |
| podSecurityContext | object | `{"fsGroup":10001,"runAsNonRoot":true,"runAsUser":10001,"seccompProfile":{"type":"RuntimeDefault"}}` | Pod security context. Set runAsUser and fsGroup to null on OpenShift. |
| priorityClassName | string | `""` | PriorityClass name. |
| proxy.httpProxy | string | `""` | HTTP_PROXY. |
| proxy.httpsProxy | string | `""` | HTTPS_PROXY for calls to GitHub. |
| proxy.noProxy | string | `""` | NO_PROXY. |
| readinessProbe | object | `{"httpGet":{"path":"/api/ready","port":"http"},"initialDelaySeconds":2,"periodSeconds":10}` | Readiness: /api/ready answers 503 in server mode while Redis is unreachable, so the pod leaves the Service without restarting. |
| replicaCount | int | `1` | Number of pods. Server mode only (stateless); local mode must leave it at 1. |
| resources | object | `{"limits":{"cpu":"500m","memory":"256Mi"},"requests":{"cpu":"20m","memory":"48Mi"}}` | Container resources. |
| securityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"readOnlyRootFilesystem":true}` | Container security context. |
| service.annotations | object | `{}` | Service annotations. |
| service.port | int | `19080` | Service port. |
| service.type | string | `"ClusterIP"` | Service type. Local mode has no login, so keep it ClusterIP and reach it through a port-forward. |
| serviceAccount.annotations | object | `{}` | Annotations for the ServiceAccount. |
| serviceAccount.create | bool | `true` | Create a ServiceAccount for the pod. It never mounts a token either way. |
| serviceAccount.name | string | `""` | Name of the ServiceAccount. Empty means the full name. |
| tolerations | list | `[]` | Tolerations. |
| trustedCA.configMapName | string | `""` | ConfigMap of extra PEM CA certificates to trust, for TLS-inspecting proxies. Every key becomes a file. |
| valkey.affinity | object | `{}` | Affinity for the Valkey pod. |
| valkey.enabled | bool | `true` | Run a Valkey for sessions and settings inside the release (server mode only). Set false and set auth.redis.url to use a managed Redis/Valkey instead. |
| valkey.image.digest | string | `"sha256:bf09d58e96d6b4524a15396b65b242bbe18beebbcc15a04d8ee75ddac62fae0b"` | Multi-arch index digest. When set it wins over the tag. |
| valkey.image.pullPolicy | string | `"IfNotPresent"` | Image pull policy. |
| valkey.image.registry | string | `"docker.io"` | Registry host. global.imageRegistry replaces it, as for the app image. |
| valkey.image.repository | string | `"valkey/valkey"` | Image repository. |
| valkey.image.tag | string | `"9.1.3-alpine"` | Image tag. |
| valkey.maxmemory | string | `"192mb"` | maxmemory for Valkey. Keep it below resources.limits.memory. Eviction is off (noeviction): a full Valkey refuses writes rather than silently signing users out. |
| valkey.nodeSelector | object | `{}` | Node selector for the Valkey pod. |
| valkey.persistence.enabled | bool | `true` | Keep Valkey's data (AOF) on a PVC, so a Valkey restart keeps sessions and settings. Off: an emptyDir, and every Valkey restart signs everyone out and resets their settings. |
| valkey.persistence.size | string | `"1Gi"` | PVC size. |
| valkey.persistence.storageClass | string | `""` | StorageClass. Empty means the cluster default. |
| valkey.persistence.whenDeleted | string | `"Retain"` | What happens to the PVC when the release is uninstalled (Retain or Delete). |
| valkey.podAnnotations | object | `{}` | Extra pod annotations. |
| valkey.podSecurityContext | object | `{"fsGroup":1000,"runAsGroup":1000,"runAsNonRoot":true,"runAsUser":999,"seccompProfile":{"type":"RuntimeDefault"}}` | Pod security context. The IDs are the image's valkey user and group. Set runAsUser, runAsGroup and fsGroup to null on OpenShift. |
| valkey.resources | object | `{"limits":{"cpu":"500m","memory":"256Mi"},"requests":{"cpu":"20m","memory":"64Mi"}}` | Container resources. |
| valkey.securityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"readOnlyRootFilesystem":true}` | Container security context. |
| valkey.tolerations | list | `[]` | Tolerations for the Valkey pod. |
