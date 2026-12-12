# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

# Tests drive the OIDC callback directly and never contact the provider, so the
# issuer worker is not started there (it would only log jwks_load_failed retries).
if config_env() != :test do
  config :ueberauth_oidcc, :issuers, [
    %{name: :telegram, issuer: "https://oauth.telegram.org"}
  ]

  config :ueberauth, Ueberauth,
    providers: [
      telegram:
        {Ueberauth.Strategy.Oidcc,
         issuer: :telegram,
         client_id: {:system, "TELEGRAM_OIDC_CLIENT_ID"},
         client_secret: {:system, "TELEGRAM_OIDC_CLIENT_SECRET"},
         scopes: ["openid", "profile"],
         callback_path: "/auth/telegram/callback"}
    ]
end

config :ex_gram,
  adapter: ExGram.Adapter.Req,
  json_engine: Jason,
  polling: [allowed_updates: ["message"], delete_webhook: true]

config :becerra,
  ecto_repos: [Becerra.Repo],
  generators: [timestamp_type: :utc_datetime]

config :becerra, Oban,
  repo: Becerra.Repo,
  queues: [
    feed_schedules: 1,
    feed_fetches: 5,
    telegram_admin: 1,
    telegram_schedules: 1,
    telegram_deliveries: 1,
    webhooks: 5,
    dispatches: 1
  ],
  plugins: [
    {Oban.Plugins.Cron,
     crontab: [
       {"* * * * *", Becerra.Feeds.SchedulePolls},
       {"* * * * *", Becerra.Telegram.ScheduleDeliveries},
       {"0 * * * *", Becerra.Dispatch.RefreshForumTitles}
     ]},
    {Oban.Lifeline, rescue_after: {5, :minutes}},
    {Oban.Plugins.Pruner, max_age: 7 * 24 * 60 * 60}
  ]

# Configure the endpoint
config :becerra, BecerraWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: BecerraWeb.ErrorHTML, json: BecerraWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Becerra.PubSub,
  live_view: [signing_salt: "H1FR152U"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Nix builds assets with the tools pinned in flake.nix instead of downloading them.
if esbuild_path = System.get_env("MIX_ESBUILD_PATH") do
  config :esbuild, path: esbuild_path
end

if tailwind_path = System.get_env("MIX_TAILWIND_PATH") do
  config :tailwind, path: tailwind_path
end

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  becerra: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.0",
  becerra: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
