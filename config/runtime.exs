import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/becerra start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :becerra, BecerraWeb.Endpoint, server: true
end

config :becerra, BecerraWeb.Endpoint,
  http: [port: String.to_integer(System.get_env("PORT", "4000"))]

if config_env() == :dev do
  # Reload browser tabs when matching files change.
  config :becerra, BecerraWeb.Endpoint,
    live_reload: [
      web_console_logger: true,
      patterns: [
        # Static assets, except user uploads
        ~r"priv/static/(?!uploads/).*\.(js|css|png|jpeg|jpg|gif|svg)$"E,
        # Gettext translations
        ~r"priv/gettext/.*\.po$"E,
        # Router, Controllers, LiveViews and LiveComponents
        ~r"lib/becerra_web/router\.ex$"E,
        ~r"lib/becerra_web/(controllers|live|components)/.*\.(ex|heex)$"E
      ]
    ]
end

if config_env() == :test do
  # Tests use fixtures and the Compose database, even if the caller exported app secrets.
  Enum.each(~w(TELEGRAM_BOT_TOKEN BOT_OWNER SECRET_KEY_BASE DATABASE_URL), &System.delete_env/1)
else
  local_env =
    if config_env() == :dev do
      {vars, _binding} = Code.eval_file(Path.join(__DIR__, "runtime/dev.exs"))
      vars
    else
      %{}
    end

  preview? = config_env() == :dev

  oidc_client_id =
    "TELEGRAM_OIDC_CLIENT_ID"
    |> System.get_env(Map.get(local_env, "TELEGRAM_OIDC_CLIENT_ID", ""))
    |> String.trim()

  oidc_client_secret =
    "TELEGRAM_OIDC_CLIENT_SECRET"
    |> System.get_env(Map.get(local_env, "TELEGRAM_OIDC_CLIENT_SECRET", ""))
    |> String.trim()

  if (oidc_client_id == "" or oidc_client_secret == "") and config_env() == :prod do
    raise """
    TELEGRAM_OIDC_CLIENT_ID and TELEGRAM_OIDC_CLIENT_SECRET are required:
    get them from BotFather -> your bot -> Login Widget.
    """
  end

  config :ueberauth_oidcc, :providers,
    telegram: [
      client_id: if(preview?, do: "", else: oidc_client_id),
      client_secret: if(preview?, do: "", else: oidc_client_secret)
    ]

  config :becerra, Becerra.Accounts.Password,
    iterations: String.to_integer(System.get_env("PASSWORD_HASH_ITERATIONS", "310000"))

  bot_token =
    if preview? do
      ""
    else
      "TELEGRAM_BOT_TOKEN"
      |> System.get_env(Map.get(local_env, "TELEGRAM_BOT_TOKEN", ""))
      |> String.trim()
    end

  if bot_token != "" do
    if not Regex.match?(~r/\A[0-9]+:[A-Za-z0-9_-]+\z/, bot_token) do
      raise "TELEGRAM_BOT_TOKEN must be a valid BotFather token"
    end

    config :becerra, Becerra.Telegram.Client, token: bot_token
  end

  # The owner is dashboard authorization, not bot transport: configure it even when
  # the bot token is empty (for example while Telegram is disabled locally).
  bot_owner =
    "BOT_OWNER"
    |> System.get_env(Map.get(local_env, "BOT_OWNER", ""))
    |> String.trim()

  owner_id =
    cond do
      Regex.match?(~r/\A[1-9][0-9]{0,18}\z/, bot_owner) ->
        String.to_integer(bot_owner)

      preview? and bot_owner == "" ->
        1

      preview? ->
        raise "BOT_OWNER must be the numeric Telegram user ID"

      bot_token != "" ->
        raise "BOT_OWNER is required when TELEGRAM_BOT_TOKEN is set: use the owner's numeric Telegram user ID"

      true ->
        nil
    end

  if owner_id do
    config :becerra, Becerra.Authorization, owner_telegram_id: owner_id
  end

  if preview? do
    # Use the existing dev database and keep demo data strictly local.
    config :becerra, :dev_seeds, true
    config :becerra, BecerraWeb.Endpoint, http: [ip: {127, 0, 0, 1}]
    config :becerra, Oban, queues: false, plugins: false
    config :ueberauth_oidcc, :issuers, []
  end
end

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :becerra, Becerra.Repo,
    # ssl: true,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
    socket_options: maybe_ipv6

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.get_env("PHX_HOST") || "example.com"

  config :becerra, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :becerra, BecerraWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://bandit.hexdocs.pm/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :becerra, BecerraWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://plug.hexdocs.pm/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :becerra, BecerraWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.
end
