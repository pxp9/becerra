defmodule Becerra.Dashboard do
  @moduledoc "Read model for the management dashboard."

  import Ecto.Query

  alias Becerra.Accounts.User
  alias Becerra.Authorization
  alias Becerra.Dispatch
  alias Becerra.Dispatch.NotificationDispatcher
  alias Becerra.Repo
  alias Becerra.Telegram.Delivery, as: TelegramDelivery

  @doc "Dispatcher overview the signed-in account may manage."
  def overview(%User{} = user) do
    user |> visible_dispatchers() |> Enum.map(&dispatcher_view/1)
  end

  def visible_dispatchers(%User{telegram_user_id: nil}), do: []

  def visible_dispatchers(%User{telegram_user_id: telegram_id}) do
    if Authorization.owner?(telegram_id) do
      Repo.all(from d in NotificationDispatcher, order_by: d.id)
    else
      Dispatch.list_owned_dispatchers(telegram_id)
    end
  end

  def owns?(%User{telegram_user_id: nil}, _dispatcher), do: false

  def owns?(%User{telegram_user_id: telegram_id}, %NotificationDispatcher{} = dispatcher) do
    Authorization.owner?(telegram_id) or telegram_id == dispatcher.owner_telegram_id
  end

  @doc "Hides query strings, which often carry feed API tokens."
  def mask_url(url) when is_binary(url) do
    %{URI.parse(url) | query: nil, fragment: nil, userinfo: nil}
    |> URI.to_string()
  end

  def mask_url(_url), do: ""

  defp dispatcher_view(%NotificationDispatcher{} = dispatcher) do
    topics =
      Repo.all(
        from t in Becerra.Dispatch.Topic,
          where: t.dispatcher_id == ^dispatcher.id,
          order_by: t.id
      )

    rules =
      Repo.all(
        from r in Becerra.Dispatch.RoutingRule,
          where: r.dispatcher_id == ^dispatcher.id,
          order_by: r.id
      )

    subscriptions = Becerra.Webhooks.list(dispatcher)

    %{
      dispatcher: dispatcher,
      topics: topics,
      sources: Dispatch.list_sources(dispatcher, 50),
      rules: rules,
      subscriptions: subscriptions,
      webhook_deliveries: Becerra.Webhooks.last_deliveries(Enum.map(subscriptions, & &1.id)),
      telegram: telegram_counts(dispatcher.id),
      tokens: Becerra.DispatcherTokens.list(dispatcher)
    }
  end

  @doc "Telegram delivery counters for one dispatcher, by state."
  def telegram_counts(dispatcher_id) do
    Repo.all(
      from delivery in TelegramDelivery,
        join: event in assoc(delivery, :topic_event),
        join: topic in assoc(event, :topic),
        where: topic.dispatcher_id == ^dispatcher_id,
        group_by: delivery.state,
        select: {delivery.state, count(delivery.id)}
    )
    |> Map.new()
  end

  @doc "Human label for a stored fetch error code."
  def fetch_error_label(nil), do: nil

  def fetch_error_label("http_status:" <> status) do
    "HTTP " <> status
  end

  def fetch_error_label(code) do
    code |> String.replace("_", " ") |> String.capitalize()
  end
end
