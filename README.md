<p align="center">
  <img src="priv/static/images/becerra-logo.svg" alt="" width="240">
</p>

<h1 align="center">Becerra</h1>

A Phoenix feed reader for Telegram forum groups. It polls feeds, routes entries
to topics, delivers them to Telegram, and pushes the same events to HTTPS
webhook subscribers. A dashboard and an MCP server manage groups, feeds,
routing rules, webhooks, and API tokens.

## Development

Erlang and Elixir versions live in `.tool-versions` (asdf/mise format). The Nix
flake reads the same file, and `erlef/setup-beam` reads it in CI, so there is one
source of truth. Either enter the dev shell with `nix develop` or install them
with asdf/mise.

Docker and Docker Compose are assumed to be installed on the host, not by
`flake.nix`. With Docker running, enter the dev shell (or activate your asdf/mise
toolchain) and start PostgreSQL before running Mix. Use the normal Git flake
rather than `path:.` so the ignored `.env` stays out of the Nix store:

```sh
docker compose up -d --wait postgres
mix setup
mix phx.server
```

Compose initializes the development cluster on first use and persists it in the
`postgres-data` volume. Phoenix dev and test connect as `becerra` using the
local-only password `becerra`. That role is not a superuser; it has
`CREATEDB` so Mix can create and reset its own dev and test databases. The
`postgres` superuser is separate and is not used by Phoenix.

### Local dashboard preview

In `MIX_ENV=dev`, `mix ecto.setup` creates and migrates the database, then seeds
the local account and a Telegram forum following the NYT Technology RSS feed.
Sign in at [localhost:4000/login](http://localhost:4000/login)
with username and password `pmarquez`. The account is linked to the numeric
`BOT_OWNER` from the shell or `.env`, or to local fixture ID `1` if unset.
No Telegram OAuth credentials or DNS setup are needed.

The seed in `priv/repo/seeds.exs` uses the existing `becerra_dev` database.
Run `mix run priv/repo/seeds.exs` to restore missing sample data and the demo
login without running migrations. Normal app startup, test, and production do
not run the seed. Dev binds to localhost and does not run the Telegram poller,
OIDC discovery, or background job queues.

PostgreSQL is exposed only on `127.0.0.1:5432`. If the port is taken, run
`export PGPORT=55432` in the same shell before starting Compose and running Mix.
Use `docker compose stop` to stop the service without deleting data.

The role initialization script runs only on a fresh volume. If you already
started the earlier Compose setup, back up any data you want to keep before
recreating its volume. `docker compose down --volumes` deletes the local
database volume and is only appropriate for disposable data.

The dev endpoint listens on [localhost:4000](http://localhost:4000).
Run `mix precommit` from the Nix shell with PostgreSQL running. It checks the
Hex lockfile, formatting, migration safety, Gettext catalogs, compiler warnings,
Credo, Sobelow, incremental Dialyzer, and tests. Sobelow is report-only
(`exit: false`); the other checks fail the alias on errors.

Dialyzer runs through `scripts/dialyzer.sh` (called by `precommit`), uses the
dev build by default, and caches its PLT and metrics under `_build/dev`. It only
needs `mix`, `elixir` and `dialyzer` on PATH, so the same script runs locally and
in CI; `DIALYZER_MIX_ENV` overrides the build. Run
`MIX_ENV=test mix gettext.extract --merge` to refresh translation catalogs. Write migrations with explicit `up/0` and `down/0`; use
`mix excellent_migrations.check_safety` to check them without running them.

## Container image and Helm chart

Elixir/Erlang are pinned in `.tool-versions`; the `Dockerfile` takes the matching
official image as a build argument, so nothing is duplicated:

```sh
ELIXIR_IMAGE="elixir:$(awk '$1=="elixir"{print $2}' .tool-versions)-slim"
docker build --build-arg ELIXIR_IMAGE="$ELIXIR_IMAGE" -t ghcr.io/pxp9/becerra:0.1.0 .
docker push ghcr.io/pxp9/becerra:0.1.0
```

### Continuous integration

`.github/workflows/ci.yml` runs on GitHub-hosted runners with standard Mix and
Docker commands only:

- `test` — `erlef/setup-beam` with `version-file: .tool-versions`, Postgres
  service, `mix deps.get`, `mix precommit`. Runs on pushes and pull requests.
- `image` — resolves `elixir:<version>-slim` from `.tool-versions`, then plain
  `docker build`/`docker push` to `ghcr.io/<owner>/becerra` using the workflow's
  `GITHUB_TOKEN` (`packages: write`), so no extra registry secret is needed.
  Pull requests build with no login and no push; pushes to `main` and `v*`
  publish the chart `appVersion`, `sha-<short>`, and `latest` on `main`.

The package is **public**, so Kubernetes pulls it with no image pull secret; set
its visibility to public once, after the first push.

The chart lives in `chart/` (release image, ConfigMap/Secret wiring, probes,
pre-upgrade migration Job, Traefik/cert-manager-friendly Ingress). Per-environment
values are kept out of this repo — for the homelab they are in
`/etc/nixos/k8s/becerra/values.yaml`.

```sh
helm upgrade --install becerra ./chart \
  --namespace becerra \
  -f /etc/nixos/k8s/becerra/values.yaml
```

In the homelab, **ingress is shared and owned by nixos-home**
(`modules/hosts/nixos-home/services.nix`): namespace, Traefik route, HTTPS
redirect, and the cert-manager Certificate. The chart's own Ingress is therefore
disabled there and only the Deployment, Service, ConfigMap, Secret, and migration
Job are installed. The registry entry refers to the release name and port:

```nix
becerra = {
  host = "becerra.pmarquez.net";
  ingress = { namespace = "becerra"; service = "becerra"; port = "http"; };
};
```

Apply that (`just deploy ingress`) before the first Helm release; it creates the
namespace too. Secrets come from `existingSecret`: `SECRET_KEY_BASE`, `DATABASE_URL`,
`BOT_OWNER`, `TELEGRAM_BOT_TOKEN`, `TELEGRAM_OIDC_CLIENT_ID`,
`TELEGRAM_OIDC_CLIENT_SECRET`. Keep one replica: Oban and the Telegram poller
assume a single leader.

## Probes

`GET /livez` is liveness: plain `text/plain` `ok`, no session, no database call, so
an outage never triggers a restart loop. `GET /readyz` is readiness: it runs a
`SELECT 1` with a 2s timeout and returns `503` when the database is unreachable, so
traffic is withheld instead of erroring. Both are excluded from `force_ssl` in
production.

K3s leaves probes to the workload definition, so the Helm chart will set:

```yaml
livenessProbe:
  httpGet: {path: /livez, port: http}
  initialDelaySeconds: 5
  periodSeconds: 10
  failureThreshold: 3
readinessProbe:
  httpGet: {path: /readyz, port: http}
  initialDelaySeconds: 5
  periodSeconds: 5
  failureThreshold: 2
```

## Feed polling

Send `/subscribe` and reply with the feed URL. Enabled feeds are stored per dispatcher
in PostgreSQL and picked up without a restart. The app accepts valid HTTP(S)
feed URLs; enforce any destination restrictions at the infrastructure layer.
Redirects are not followed, so use the final feed URL.

A failed poll records `last_error` and `last_error_at` without touching
`last_fetched_at`; the dashboard shows “last fetch failed: …”, and the owner can
send `/status` for instance health (failing feeds, pending/failed/uncertain
deliveries). A successful poll clears the error.

A new subscription triggers an immediate fetch and queues everything currently
in the feed for that dispatcher. This does not resend entries to other groups
already following the feed. Existing subscriptions are not replayed on upgrade.

After a successful fetch, the next regular poll is scheduled five minutes later.
Oban keeps at most one pending or running fetch job per shared feed. Later polls
only queue newly seen entries. A saved topic event is not a confirmed Telegram
delivery; large initial batches may take longer because of Telegram rate limits.

## Routing

One Telegram user can own multiple notification dispatchers, each tied to one
Telegram forum group. Registering a dispatcher also registers its General topic.
A shared feed is enabled separately for each dispatcher:

- With no rules for that feed on that dispatcher, send to General.
- With rules, send to every distinct matching topic. If none match, send nothing.
- A rule must target an existing topic in the same dispatcher.
- A rule either matches all items or matches a case-insensitive title substring.

## Telegram bot

1. Get a bot token from [@BotFather](https://t.me/BotFather). Set
   `TELEGRAM_BOT_TOKEN` and `BOT_OWNER` (your numeric Telegram user ID) in
   the production process environment. Phoenix refuses to start with a bot
   token but no valid owner.
2. Deploy the app against a migrated database. Production never reads `.env`.
   For local dashboard work, use the [local preview](#local-dashboard-preview)
   instead of connecting to Telegram.
3. Add the bot to a Telegram forum group as an administrator with **Manage
   Topics**. Run `/register` and then `/subscribe`; reply with the feed URL
   when asked. New entries go to General while the feed has no routing rules.
4. Use `/new_topic` to create a topic or `/bind` inside an existing topic;
   the bot asks for its name. In that topic, use `/attach`, pick a feed from
   the list, and reply with a title filter such as `Release` (or `*` for all
   entries). `/route` also opens this conversation.
5. In DM, use `/help`, `/groups`, or `/subscribe`. The bot asks which forum
   group to use if there isn't exactly one owned group. DMs never get feed
   notifications.
6. `/rules` lists routing rules; `/unsubscribe` stops following a feed (and
   removes its rules); `/detach` deletes a rule. `/unsubscribe` and `/detach`
   run in the forum group, where the feed/rule numbers are unambiguous.
   The owner also has `/authorize`, `/revoke`, `/authorized`, and `/status`.

`/whoami` works for everyone, including strangers: it prints the sender's own
Telegram user ID, name, username, chat, and topic, plus whether they are the
owner, authorized, or still waiting for access. Use it to collect the ID you
need for `/authorize` and `/revoke`.

Only the **instance owner** (`BOT_OWNER`) and users they explicitly authorize
may administer the bot. Everyone else, including administrators of their own
groups, is denied. The owner runs `/authorize USER_ID`, `/revoke USER_ID`, and
`/authorized`; the owner is always allowed and cannot be revoked. Grants live in
`telegram_authorized_users`, so a restart does not lose them.

Use `/cancel` to exit a prompt. Conversations expire after 10 minutes of
waiting and are scoped to your user, chat, and topic.

An empty token disables Telegram. The bot uses outbound long polling, not
Telegram webhooks; if the token already has a Telegram webhook, remove that
webhook first. Feed messages request a preview of the entry link when one is
available; administration replies do not. Confirmed Telegram sends record a
delivery time. An ambiguous send is marked uncertain instead of being retried
automatically.

## Dashboard accounts

Open `/signup` to create a username/password account, or `/login` and choose
**Continue with Telegram**. Telegram accounts are created with the name and
username from Telegram, both editable in `/settings`.

Every account is **unverified until linked to an authorized Telegram identity**,
because groups are owned by Telegram users. A password account can link Telegram
from `/settings` at any time. Unverified accounts can only reach `/settings`.

Telegram sign-in uses [ueberauth_oidcc](https://hexdocs.pm/ueberauth_oidcc/)
(OIDC authorization code flow via Oidcc). Set `TELEGRAM_OIDC_CLIENT_ID` and
`TELEGRAM_OIDC_CLIENT_SECRET` from BotFather → Login Widget, and register the
exact callback URL your browser uses (`…/auth/telegram/callback`) in BotFather.
Only that callback needs to be reachable, and it must be reachable *by your
browser* (Telegram never calls it), so a LAN/VPN URL works. Production refuses
to boot without the client credentials.

## Webhook subscriptions

External systems subscribe to a **topic**, not a feed, so they receive whatever
the routing rules send there. Create a bearer token on the **dashboard** (API
tokens section) and copy it once; then call the JSON API on the machine running
Becerra (it does not need a public address; deliveries are outbound):

```sh
curl -X POST http://localhost:4000/api/subscriptions \
  -H "Authorization: Bearer $TOKEN" -H "content-type: application/json" \
  -d '{"topic_id": 3, "url": "https://agent.example/hooks/releases"}'
```

The response includes `secret` **once**; the dashboard shows it once too. `GET /api/subscriptions` lists the
dispatcher's subscriptions without secrets; `DELETE /api/subscriptions/:id`
removes one. Callbacks must use HTTPS; plain HTTP is rejected. Each topic allows
up to 20 callbacks.

### MCP

The same management surface is exposed over MCP (Streamable HTTP, JSON-RPC 2.0,
stateless) at `POST /mcp`, authenticated with the same bearer token:

```json
{"mcpServers":{"becerra":{"type":"http","url":"http://localhost:4000/mcp",
  "headers":{"Authorization":"Bearer <token>"}}}}
```

Tools: `list_topics`, `list_feeds`, `add_feed`, `remove_feed`,
`list_routing_rules`, `create_routing_rule`, `update_routing_rule`,
`delete_routing_rule`, `list_webhook_subscriptions`,
`create_webhook_subscription`, `delete_webhook_subscription`,
`list_api_tokens`, `create_api_token`, `revoke_api_token`. Everything is scoped
to the token's dispatcher; secrets (`secret`, `token`) are returned once, and
feed URLs omit query strings.

### Delivery signing

Deliveries are signed and independent of Telegram:

```text
X-Becerra-Event: evt_123
X-Becerra-Signature: t=1795900000,v1=<hex hmac-sha256 of "t.BODY">
```

Compute the same HMAC with the base64url-decoded secret and compare in constant
time. Retries happen for transport errors, 408, 425, 429, and 5xx up to six
attempts; other 4xx responses fail immediately. `id` in the body
(`evt_<event_id>`) is stable across retries, so receivers can deduplicate.

The body contains the event ID, topic `{id, name}`, and entry
`{title, url, published_at}`. **Feed URLs are never included**, because they may
carry API tokens.
