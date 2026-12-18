# Kustomize on top of the chart

For repositories that are kustomize already, or for a change the chart has no
value for. `helmCharts:` renders the published chart with
[`values.yaml`](values.yaml), then ordinary `patches:` apply.
[`patches/team-labels.yaml`](patches/team-labels.yaml) adds a pod annotation
as an example.

## You need kustomize 5.8.1 or newer, standalone

```sh
kustomize version   # v5.8.1 or newer
```

Kustomize up to 5.7 runs `helm version -c`, a flag Helm 4 removed, and fails
with `unknown shorthand flag: 'c' in -c`. The kustomize built into `kubectl`
1.33 is 5.6.0, so **`kubectl kustomize` and `kubectl apply -k` do not work
here**. Install the standalone binary
([releases](https://github.com/kubernetes-sigs/kustomize/releases)) next to
Helm 3.8+ or Helm 4.

## Steps

1. Do [Before you start](../README.md#before-you-start).
2. Replace the placeholders in [`values.yaml`](values.yaml) and the patch.
3. Render and apply. **Pass the namespace to `kubectl`:**

   ```sh
   kustomize build --enable-helm . | kubectl apply -n yana-chan-4k -f -
   ```

To upgrade, change `version:` in [`kustomization.yaml`](kustomization.yaml).

## Notes

- **Why `-n yana-chan-4k`.** From 5.8.0 kustomize no longer applies the
  kustomization's `namespace:` to what `helm template` renders
  ([kustomize#6058](https://github.com/kubernetes-sigs/kustomize/issues/6058)),
  and the chart's resources do not name a namespace themselves. Without `-n`,
  they land in your current namespace. The `namespace:` line stays: it still
  applies to resources you add here yourself (a `SealedSecret`, say).
- **`skipTests: true`** keeps the chart's `helm test` Pod out of the output.
  Without it, the test Pod is rendered as an ordinary resource and runs once,
  usually before the Service is ready, and fails.
- **`charts/`.** Kustomize downloads the chart into `charts/` next to
  `kustomization.yaml`. Add it to your `.gitignore`.
- **Patches see the rendered names.** With `releaseName: yanachan` the
  Deployment is `yanachan` and the Valkey StatefulSet `yanachan-valkey`.
- Rather than patching a value the chart already has (`podAnnotations`,
  `resources`, `nodeSelector`), set it in `values.yaml`.
