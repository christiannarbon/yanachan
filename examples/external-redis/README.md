# With a managed Redis or Valkey

The same install as [`values-only/`](../values-only/), for an organisation that
already runs Redis or Valkey: ElastiCache, Azure Cache for Redis, Memorystore
outside GKE, or its own.

## What the service must offer

- **Redis 6.2 or newer, or Valkey**, one endpoint (no Cluster, no Sentinel).
  The full list is in [Redis or Valkey for server mode](../../docs/usage/redis.md#requirements).
- **AUTH on.** Its password goes in the Secret's `redis-password` key, never in
  the URL. An ACL user limited to the app's key prefix is better still
  ([hardening](../../docs/usage/redis.md#hardening)).
- **TLS preferred:** a `rediss://` URL. The example uses port 6378, as
  Memorystore does with in-transit encryption; use your service's port.
- **Reachable from the namespace** `yana-chan-4k`. With
  `networkPolicy.enabled: true` the app may only connect to the address under
  `networkPolicy.egress.redis.to` on `networkPolicy.egress.redis.port`.

## Steps

1. Do [Before you start](../README.md#before-you-start). `redis-password` is
   your service's password, not a generated one.
2. If the server's certificate comes from a private CA, deliver the CA as a
   ConfigMap named `redis-ca` with the PEM bundle under `ca.crt`:

   ```sh
   kubectl -n yana-chan-4k create configmap redis-ca --from-file=ca.crt=server-ca.pem
   ```

   A CA certificate is public, so a ConfigMap is fine. If your service uses a
   public CA, remove `auth.redis.caConfigMap`.
3. Replace the URL, the IP address and the other placeholders in
   [`values.yaml`](values.yaml), then install:

   ```sh
   helm install yanachan oci://ghcr.io/christiannarbon/charts/yanachan \
     --version 0.1.0 -n yana-chan-4k --create-namespace -f values.yaml
   ```

The pods stay unready (`/api/ready` answers 503) until Redis answers, so a
wrong URL, password or firewall rule shows up as a rollout that never finishes.

## Backups

**Never back up Redis and the `session-keys` Secret to the same place.** Either
alone yields no token; together they yield every live user's GitHub token. If
your managed service snapshots automatically, keep the Secret's backups (or
your secret manager) somewhere else.

## Sharing an instance

Several installs can share one instance if each sets its own
`auth.redis.prefix`, ideally with its own ACL user limited to that prefix.
