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

- PostgreSQL: set `DATABASE_URL` in the referenced Secret.
- Secrets: `SECRET_KEY_BASE`, `DATABASE_URL`, `BOT_OWNER`, `TELEGRAM_BOT_TOKEN`,
  `TELEGRAM_OIDC_CLIENT_ID`, `TELEGRAM_OIDC_CLIENT_SECRET`. Use
  `existingSecret`; do not commit them in values.
- Migrations run as a pre-install/pre-upgrade Job
  (`Becerra.Release.migrate()`); disable with `migrations.enabled=false` and run
  them yourself if you prefer.
- Probes use `/livez` (no dependencies) and `/readyz` (database `SELECT 1`).
- Keep `replicaCount: 1`: Oban scheduling and the Telegram long poller assume a
  single leader. Scale out only after adding Oban peer/leader configuration.
- The Telegram bot uses outbound long polling, so no inbound bot webhook is
  needed; only the dashboard/API/MCP need ingress.
