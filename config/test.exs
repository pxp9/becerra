import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :becerra, Becerra.Repo,
  username: "becerra",
  password: "becerra",
  hostname: "127.0.0.1",
  port: String.to_integer(System.get_env("PGPORT", "5432")),
  database: "becerra_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

config :becerra, Oban, testing: :manual

config :becerra, Becerra.Accounts.Password, iterations: 1_000

# A test-only owner; individual tests still authorize their actors as needed.
config :becerra, Becerra.Authorization, owner_telegram_id: 999

config :becerra, Becerra.Feeds.Fetcher, http_options: [plug: {Req.Test, Becerra.Feeds.Fetcher}]

config :becerra, Becerra.Webhooks.Deliver,
  http_options: [plug: {Req.Test, Becerra.Webhooks.Deliver}]

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :becerra, BecerraWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "mdAN4KigGgadpMLUO9tksDI7x6wdUmUIjbDtGiXY2kYNOB7mC96xoacjWsEUgoIE",
  server: false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true
