# Migrating from the kustomize manifests

Before the Helm chart, the repository deployed the dashboard with kustomize
(`make k8s-up`, or `kubectl apply -k` on its `dev` or `prod` overlay). Those
manifests are gone; the chart replaces them. This page moves an existing
install onto the chart **without losing the stored session**, then shows how to
move a team that shared one token onto server mode.

What the old manifests created, all in the namespace `yana-chan-4k`:

| Object | Name | Kept by the migration |
| :- | :- | :- |
| Deployment | `yana-chan-4k` | no, replaced by the chart's `yanachan` |
| Service | `yana-chan-4k` | no, replaced by the chart's `yanachan` |
| Secret | `yana-chan-4k` (`gh-token`, `github-client-id`) | yes, read as it is |
| PVC | `yana-chan-4k-state` (`settings.json`, `session.json`) | yes, mounted as it is |

The chart names its own objects after the release, `yanachan`. Rather than copy
the session onto a new volume, the install below points the chart at the old
PVC and the old Secret.

## Only used `make k8s-up` for development?

Nothing on the old volume is worth keeping. Remove the old install, then bring
up the new one, and sign in once more:

```sh
kubectl delete namespace yana-chan-4k --wait
make k8s-up
```

## Move an install onto the chart

```sh
NS=yana-chan-4k
kubectl -n $NS delete deployment/yana-chan-4k service/yana-chan-4k   # keeps the PVC and the Secret
helm install yanachan oci://ghcr.io/christiannarbon/charts/yanachan --version 0.1.0 -n $NS \
  --set auth.mode=local \
  --set auth.existingSecret=yana-chan-4k \
  --set persistence.existingClaim=yana-chan-4k-state \
  --wait
```

Then reach it as before, through a port-forward:

```sh
kubectl -n $NS port-forward svc/yanachan 19080:19080
```

What each part does:

- **The old Deployment goes first.** Its pod holds the ReadWriteOnce volume and
  writes `session.json`; two pods writing the same file is how a session gets
  lost. Deleting the Deployment and the Service leaves the PVC and the Secret
  alone.
- **`auth.mode=local`** keeps today's behaviour: one stored token, no login, a
  port-forward to reach it. The chart's default is server mode, which refuses
  to render without an OAuth App client ID, a public URL and an access policy.
- **`auth.existingSecret=yana-chan-4k`** reads the old Secret unchanged. Its
  keys, `gh-token` and `github-client-id`, are the ones the chart reads in local
  mode.
- **`persistence.existingClaim=yana-chan-4k-state`** mounts the old volume at
  `/data`, where the session and settings already are. The chart creates no PVC
  of its own, so there is no size to match.
- **Neither object belongs to the release.** `helm uninstall` never deletes
  them, and you delete them yourself when you no longer need them.
- **The namespace keeps its old labels.** The chart runs under Pod Security
  `restricted`; to enforce it:

  ```sh
  kubectl label namespace $NS pod-security.kubernetes.io/enforce=restricted --overwrite
  ```

- **The image now comes from GHCR**, `ghcr.io/christiannarbon/yanachan`, at the
  chart's version. A mirror is the chart's `image.registry` (see its
  [air-gapped example](../../charts/yanachan/examples/air-gapped.yaml)).

If you deployed the old `prod` overlay with your own values on top, put them in
a values file and pass it with `-f`. Every old setting has a chart value;
[the chart README](../../charts/yanachan/README.md) lists them.

**Rollback.** `helm uninstall yanachan -n $NS` (the PVC and the Secret stay),
then `kubectl apply -k` the overlay from a checkout of the release you came from.
The session is still on the volume.

### Keeping the old names instead

If something outside the cluster depends on the names `yana-chan-4k`
(monitoring, a NetworkPolicy, a script), install with
`--set fullnameOverride=yana-chan-4k` instead. The chart then names everything
as before and takes the old PVC over, which needs some preparation:

```sh
SIZE=$(kubectl -n $NS get pvc yana-chan-4k-state -o jsonpath='{.spec.resources.requests.storage}')
kubectl -n $NS delete deployment/yana-chan-4k service/yana-chan-4k
kubectl -n $NS annotate pvc yana-chan-4k-state meta.helm.sh/release-name=yanachan \
  meta.helm.sh/release-namespace=$NS --overwrite
kubectl -n $NS label pvc yana-chan-4k-state app.kubernetes.io/name- app.kubernetes.io/part-of- \
  app.kubernetes.io/managed-by=Helm --overwrite
helm install yanachan oci://ghcr.io/christiannarbon/charts/yanachan --version 0.1.0 -n $NS \
  --set auth.mode=local --set fullnameOverride=yana-chan-4k --set persistence.size=$SIZE --wait
```

The annotation and the `managed-by` label let Helm adopt the PVC. The two old
labels come off first because Helm 4 applies its manifests server-side: the
labels `kubectl apply` set belong to kubectl, and Helm 4 refuses to overwrite
them with a conflict error. Helm 3 does not mind either way. `persistence.size`
must equal the existing claim's size, because Kubernetes refuses to shrink a PVC. The
chart keeps the adopted PVC on `helm uninstall`, as it keeps its own.

## Moving a team onto server mode

For a deployment several people were sharing through one token. In server mode
every person signs in with their own GitHub account and sees their own queues.

1. **Create an OAuth App** as described in
   [GitHub OAuth App or GitHub App](github-app.md). Its callback URL is the URL
   users will open plus `/api/auth/callback`, for example
   `https://yana.example.com/api/auth/callback`.
2. **Nothing to provide for Redis.** Server mode brings the chart's
   [bundled Valkey](bundled-valkey.md). For a managed one, see
   [`examples/external-redis/`](../../examples/external-redis/README.md).
3. **Add three keys to the existing Secret:** the OAuth App's client secret, a
   session key and a Valkey password you generate now. The `gh-token` key may
   stay; server mode never reads it.

   ```sh
   read -rs CLIENT_SECRET   # paste the OAuth App's client secret, then Enter
   kubectl -n $NS patch secret yana-chan-4k --type merge -p "$(printf \
     '{"stringData":{"github-client-secret":"%s","session-keys":"%s","redis-password":"%s"}}' \
     "$CLIENT_SECRET" "$(head -c32 /dev/urandom | base64)" "$(head -c24 /dev/urandom | base64)")"
   unset CLIENT_SECRET
   ```

4. **Upgrade the release in server mode** with a values file such as:

   ```yaml
   # team-values.yaml
   auth:
     mode: server
     publicURL: https://yana.example.com
     clientId: your-oauth-app-client-id
     allowedOrgs: [your-org]
     existingSecret: yana-chan-4k
   replicaCount: 2
   pdb:
     enabled: true
   ingress:
     enabled: true
     className: your-ingress-class
     hosts:
       - host: yana.example.com
     tls:
       - hosts: [yana.example.com]
         secretName: yanachan-tls
   networkPolicy:
     enabled: true
   ```

   ```sh
   helm upgrade yanachan oci://ghcr.io/christiannarbon/charts/yanachan --version 0.1.0 \
     -n $NS -f team-values.yaml --wait
   ```

   The [server-mode example](../../charts/yanachan/examples/server-mode/README.md)
   explains the route, the HTTPRoute alternative and the NetworkPolicy. With
   `fullnameOverride`, keep it in this file.
5. **What users notice.** Everyone signs in as themselves and sees their own
   queues. The old shared `settings.json` (followed teams and organisations) is
   **not** migrated: each person adds theirs again once.
6. **Clean up the old token.** Server mode is stateless, so the pod no longer
   mounts the volume, but the PVC `yana-chan-4k-state` is still there with the
   shared token in `session.json`. Revoke that token in GitHub, then delete the
   PVC so the token does not sit on a disk:

   ```sh
   kubectl -n $NS delete pvc yana-chan-4k-state
   ```

   From here `replicaCount` may go higher; the replicas share the bundled Valkey.
