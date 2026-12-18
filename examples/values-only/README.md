# A values file

The Helm-native overlay: the published chart plus one file of your own.

1. Do [Before you start](../README.md#before-you-start): the OAuth App and the
   Secret `yanachan` in `yana-chan-4k`.
2. Replace the placeholders in [`values.yaml`](values.yaml).
3. Install:

   ```sh
   helm install yanachan oci://ghcr.io/christiannarbon/charts/yanachan \
     --version 0.1.0 -n yana-chan-4k --create-namespace -f values.yaml
   ```

4. Point DNS for `yana.example.com` at the Ingress address
   (`kubectl -n yana-chan-4k get ingress yanachan`) and sign in.

Upgrade by changing `--version` and running `helm upgrade` with the same
arguments.

## Notes

- There is no top-level `persistence` block: in server mode the app mounts no
  volume. The only disk is the bundled Valkey's PVC, which keeps sessions and
  settings across a Valkey restart and survives `helm uninstall`
  ([details](../../docs/usage/bundled-valkey.md#persistence)).
- `networkPolicy.enabled: true` admits only pods in `yana-chan-4k` to the
  dashboard. Add your ingress controller's namespace under
  `networkPolicy.ingressFrom` (commented in the file). Egress to the bundled
  Valkey is allowed automatically.
- To merge in another of the chart's
  [examples](../../charts/yanachan/examples/) (a proxy, a mirror), pass it as a
  second `-f`.
