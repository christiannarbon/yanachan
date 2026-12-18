# Argo CD

One `Application` pulls the published chart from GHCR and holds the values.
GHCR serves the chart publicly, so Argo CD needs no repository credentials.

1. Do [Before you start](../README.md#before-you-start). **The Secret
   `yanachan` must exist before the first sync**, or the app pods wait in
   `CreateContainerConfigError` until it does (and the Valkey pod, which reads
   its password from it, too).
2. Replace the placeholders in [`application.yaml`](application.yaml) and apply
   it to the namespace Argo CD runs in:

   ```sh
   kubectl apply -n argocd -f application.yaml
   ```

To upgrade, change `targetRevision` and commit.

## The chart reference

[`application.yaml`](application.yaml) uses the form Argo CD's
[Helm guide](https://argo-cd.readthedocs.io/en/stable/user-guide/helm/)
documents for OCI charts: `repoURL: ghcr.io/christiannarbon/charts` with no
`oci://`, and the chart name in `chart`. Argo CD's
[OCI guide](https://argo-cd.readthedocs.io/en/stable/user-guide/oci/) also
documents `repoURL: oci://ghcr.io/christiannarbon/charts/yanachan` with
`path: .` and no `chart`. Both pull the same chart; use whichever your Argo CD
version and your other Applications use.

## Keeping the Secret in the same Application

A `SealedSecret` or `ExternalSecret` that produces `yanachan` can be synced by
Argo CD too: put it in a second source (or a separate Application) and give it
the annotation `argocd.argoproj.io/sync-wave: "-1"`, so it is applied before
the chart's resources.

## Notes

- **Helm tests do not run.** Argo CD skips the chart's `helm test` hook, so
  nothing extra appears in the namespace. Run `helm test` yourself if you want
  it; it needs Helm's release record, which an Argo CD install does not keep.
- **Deleting the Application signs nobody out.** Sessions and settings live on
  the bundled Valkey's PVC, which the StatefulSet keeps when it is deleted
  (`valkey.persistence.whenDeleted: Retain`). Re-creating the Application, with
  the same Secret, picks them up again. Deleting that PVC by hand does sign
  everyone out and reset their settings
  ([details](../../docs/usage/bundled-valkey.md#uninstalling)). With an
  external Redis, nothing in the cluster holds them at all.
- **`networkPolicy.enabled: true`** admits only pods in `yana-chan-4k` to the
  dashboard. Add your ingress controller's namespace under
  `networkPolicy.ingressFrom`.
