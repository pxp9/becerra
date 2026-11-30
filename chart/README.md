# becerra Helm chart

Runs the Becerra release (Phoenix + Oban) in Kubernetes. The image contains
the OTP release, so the pod is just `bin/becerra start`.

## Build and push the image

Elixir and Erlang are pinned only in `.tool-versions`; pass the matching image:

```sh
ELIXIR_IMAGE="elixir:$(awk '$1=="elixir"{print $2}' .tool-versions)-slim"
docker build --build-arg ELIXIR_IMAGE="$ELIXIR_IMAGE" -t ghcr.io/<owner>/becerra:0.1.0 .
docker push ghcr.io/<owner>/becerra:0.1.0
```

CI does the same with plain `docker build`/`docker push` commands.

## Install

Environment values live outside this repo (for the homelab:
`/etc/nixos/k8s/becerra/values.yaml`):

```sh
helm upgrade --install becerra ./chart \
  --namespace becerra \
  -f /etc/nixos/k8s/becerra/values.yaml
```

The namespace, Traefik route, HTTPS redirect, and cert-manager Certificate come
from the cluster's ingress configuration (in the homelab: nixos-home's
`services.nix`, which expects this release to be named `becerra` and to
expose its Service port as `http`). The chart defaults to `ingress.enabled:
false`; turn it on only where no shared ingress exists.

## Requirements

- PostgreSQL is bundled by default (see [Database](#database)); with
  `postgres.enabled: false` provide `DATABASE_URL` in the referenced Secret.
- Secrets: `SECRET_KEY_BASE`, `BOT_OWNER`, `TELEGRAM_BOT_TOKEN`,
  `TELEGRAM_OIDC_CLIENT_ID`, `TELEGRAM_OIDC_CLIENT_SECRET` (plus `DATABASE_URL`
  only for an external database). Use `existingSecret`; do not commit them in
  values.
- Migrations run as an init container (`Becerra.Release.migrate()`); disable with
  `migrations.enabled=false` and run them yourself if you prefer.
- Probes use `/livez` (no dependencies) and `/readyz` (database `SELECT 1`).
- Keep `replicaCount: 1`: ExGram starts one long poller per application instance,
  so multiple replicas would compete for updates from the same bot.
- The Telegram bot uses outbound long polling and removes any existing bot webhook
  on startup. ExGram keeps its polling offset in memory; queued Oban jobs survive
  restarts, but unqueued Telegram updates may be skipped on startup.

## Database

The chart bundles PostgreSQL by default:

- Deployment + ClusterIP Service named `<release>-postgres`
- password generated once and preserved across upgrades (`lookup` on the Secret)
- node-local `PersistentVolume` (`hostPath`, `DirectoryOrCreate`) plus a
  `no-provisioner` StorageClass, matching the homelab's per-service volumes
- the app and its migration init container get `DATABASE_URL` built from the
  Postgres credentials, so it does not need to be in the app secret

Set `postgres.enabled: false` for an external database and provide
`DATABASE_URL` in the app secret instead.

Migrations run as an **init container** (`Becerra.Release.migrate()`) rather than
a Helm hook, so they always wait for the bundled Postgres and finish before the
app container starts.
