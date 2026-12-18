# Flux

An [`OCIRepository`](ocirepository.yaml) pulls the published chart from GHCR,
and a [`HelmRelease`](helmrelease.yaml) installs it with your values. GHCR
serves the chart publicly, so neither needs credentials.

1. Do [Before you start](../README.md#before-you-start).
2. Replace the placeholders in [`helmrelease.yaml`](helmrelease.yaml), and add
   both files, plus a `Namespace` `yana-chan-4k` if nothing else creates it,
   to the Flux `Kustomization` that syncs your cluster.

To upgrade, change `ref.semver` in [`ocirepository.yaml`](ocirepository.yaml)
and commit. It names one exact version, not a range, so nothing upgrades
without a commit.

## Notes

- **Order the Secret first.** If a Flux `Kustomization` creates the Secret
  `yanachan` (from a `SealedSecret` or an `ExternalSecret`), list it under the
  HelmRelease's `dependsOn` (commented in the file). Otherwise the pods wait in
  `CreateContainerConfigError` until the Secret appears.
- **Do not use `valuesFrom` for the client secret, the session keys or the
  Redis password.** Flux would merge them into the Helm values, and Helm stores
  every value in its release Secret, where anyone who can read Secrets in the
  namespace can read them. They stay in the Secret `yanachan`, which the chart
  only references by name.
- **Signature verification** is commented out in
  [`ocirepository.yaml`](ocirepository.yaml) until the chart is signed. Once it
  is, uncomment the `verify` block and Flux refuses a chart the release
  workflow did not sign.
- **Helm tests** do not run unless you set `spec.test.enable: true`.
- **Uninstalling** keeps the bundled Valkey's PVC
  (`valkey.persistence.whenDeleted: Retain`), so a reinstall with the same
  Secret signs nobody out
  ([details](../../docs/usage/bundled-valkey.md#uninstalling)).
