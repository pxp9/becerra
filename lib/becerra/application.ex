defmodule Becerra.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  alias Becerra.Telegram.Bot

  @impl true
  def start(_type, _args) do
    children =
      [
        BecerraWeb.Telemetry,
        Becerra.Repo,
        {Oban, Application.fetch_env!(:becerra, Oban)},
        {DNSCluster, query: Application.get_env(:becerra, :dns_cluster_query) || :ignore},
        {Phoenix.PubSub, name: Becerra.PubSub}
      ] ++ telegram_children() ++ [BecerraWeb.Endpoint]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Becerra.Supervisor]
    Supervisor.start_link(children, opts)
  end

  defp telegram_children do
    case ExGram.Token.fetch() do
      nil ->
        []

      token ->
        Bot.attach_debug_logger()
        [ExGram, {Bot, method: :polling, token: token, handler_mode: :sync}]
    end
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    BecerraWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
