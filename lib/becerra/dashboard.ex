defmodule Becerra.Dashboard do
  @moduledoc "Read model for the management dashboard."

  import Ecto.Query

  alias Becerra.Accounts.User
  alias Becerra.Authorization
  alias Becerra.Dispatch
  alias Becerra.Dispatch.{DispatcherFeed, NotificationDispatcher, RoutingRule, Topic}
  alias Becerra.Feeds.{Entry, Feed}
  alias Becerra.Repo
  alias Becerra.Telegram.AuthorizedUser
  alias Becerra.Telegram.Delivery, as: TelegramDelivery

  @doc "Dispatcher overview the signed-in account may manage."
  def overview(%User{} = user) do
    user |> visible_dispatchers() |> Enum.map(&dispatcher_view/1)
  end

  @doc "Aggregate statistics for the dashboard overview, scoped to visible dispatchers."
  def overview_stats(%User{} = user) do
    dispatcher_ids = user |> visible_dispatchers() |> Enum.map(& &1.id)
    feed_ids = visible_feed_ids(dispatcher_ids)

    %{
      forums: length(dispatcher_ids),
      feeds: Feed |> where([feed], feed.id in subquery(feed_ids)) |> Repo.aggregate(:count),
      topics:
        Topic |> where([topic], topic.dispatcher_id in ^dispatcher_ids) |> Repo.aggregate(:count),
      users: AuthorizedUser |> Repo.aggregate(:count),
      delivered: delivered_count(dispatcher_ids),
      error_feeds:
        Feed
        |> where([feed], feed.id in subquery(feed_ids) and not is_nil(feed.last_error))
        |> Repo.aggregate(:count)
    }
  end

  @doc "One row per visible dispatcher with topic, feed, and error counts."
  def forum_stats(%User{} = user) do
    dispatchers = visible_dispatchers(user)
    dispatcher_ids = Enum.map(dispatchers, & &1.id)

    topic_counts =
      grouped_counts(
        Topic
        |> where([topic], topic.dispatcher_id in ^dispatcher_ids)
        |> group_by([topic], topic.dispatcher_id)
        |> select([topic], {topic.dispatcher_id, count(topic.id)})
      )

    feed_counts =
      grouped_counts(
        DispatcherFeed
        |> where([source], source.dispatcher_id in ^dispatcher_ids)
        |> group_by([source], source.dispatcher_id)
        |> select([source], {source.dispatcher_id, count(source.id)})
      )

    error_counts =
      grouped_counts(
        DispatcherFeed
        |> join(:inner, [source], feed in assoc(source, :feed))
        |> where(
          [source, feed],
          source.dispatcher_id in ^dispatcher_ids and not is_nil(feed.last_error)
        )
        |> group_by([source], source.dispatcher_id)
        |> select([source], {source.dispatcher_id, count(source.id)})
      )

    Enum.map(dispatchers, fn dispatcher ->
      %{
        dispatcher: dispatcher,
        topic_count: Map.get(topic_counts, dispatcher.id, 0),
        feed_count: Map.get(feed_counts, dispatcher.id, 0),
        error_feed_count: Map.get(error_counts, dispatcher.id, 0)
      }
    end)
  end

  @doc "Topics, feeds, and integrations of one forum the user may manage."
  def forum_detail(%User{} = user, chat_id) when is_integer(chat_id) do
    with %NotificationDispatcher{} = dispatcher <- Dispatch.get_dispatcher(chat_id),
         true <- visible?(user, dispatcher) do
      subscriptions = Becerra.Webhooks.list(dispatcher)

      {:ok,
       %{
         dispatcher: dispatcher,
         topics: Dispatch.list_topics(dispatcher),
         sources: Dispatch.list_sources(dispatcher, 100),
         subscriptions: subscriptions,
         webhook_deliveries: Becerra.Webhooks.last_deliveries(Enum.map(subscriptions, & &1.id)),
         telegram: telegram_counts(dispatcher.id),
         tokens: Becerra.DispatcherTokens.list(dispatcher)
       }}
    else
      _missing -> :error
    end
  end

  @doc "One feed within one forum: its routing rules, metadata, and latest entries."
  def feed_detail(%User{} = user, chat_id, feed_id)
      when is_integer(chat_id) and is_integer(feed_id) do
    with %NotificationDispatcher{} = dispatcher <- Dispatch.get_dispatcher(chat_id),
         true <- visible?(user, dispatcher),
         %DispatcherFeed{} = source <- Dispatch.get_source(dispatcher, feed_id),
         %Feed{} = feed <- Repo.get(Feed, feed_id) do
      rules =
        RoutingRule
        |> where([rule], rule.dispatcher_feed_id == ^source.id)
        |> order_by([rule], rule.id)
        |> preload(:topic)
        |> Repo.all()

      entries =
        Entry
        |> where([entry], entry.feed_id == ^feed_id)
        |> order_by([entry], desc: entry.inserted_at, desc: entry.id)
        |> limit(10)
        |> Repo.all()

      {:ok,
       %{
         dispatcher: dispatcher,
         source: source,
         feed: feed,
         rules: rules,
         topics: Dispatch.list_topics(dispatcher),
         entries: entries
       }}
    else
      _missing -> :error
    end
  end

  def visible_dispatchers(%User{telegram_user_id: nil}), do: []

  def visible_dispatchers(%User{telegram_user_id: telegram_id}) do
    if Authorization.owner?(telegram_id) do
      NotificationDispatcher |> order_by([d], d.id) |> Repo.all()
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

  @doc "Human label for a forum: its title, else a masked chat id."
  def forum_label(%NotificationDispatcher{title: title}) when is_binary(title) and title != "",
    do: title

  def forum_label(%NotificationDispatcher{} = dispatcher),
    do: "Forum " <> mask_number(dispatcher.forum_chat_id)

  @doc "Masks a long numeric id, keeping its first and last two digits."
  def mask_number(nil), do: "—"

  def mask_number(id) when is_integer(id) do
    text = Integer.to_string(id)

    if String.length(text) <= 4,
      do: text,
      else: String.slice(text, 0, 2) <> "…" <> String.slice(text, -2, 2)
  end

  defp dispatcher_view(%NotificationDispatcher{} = dispatcher) do
    topics =
      Becerra.Dispatch.Topic
      |> where([t], t.dispatcher_id == ^dispatcher.id)
      |> order_by([t], t.id)
      |> Repo.all()

    rules =
      Becerra.Dispatch.RoutingRule
      |> where([r], r.dispatcher_id == ^dispatcher.id)
      |> order_by([r], r.id)
      |> Repo.all()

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
    TelegramDelivery
    |> join(:inner, [delivery], event in assoc(delivery, :topic_event))
    |> join(:inner, [delivery, event], topic in assoc(event, :topic))
    |> where([delivery, event, topic], topic.dispatcher_id == ^dispatcher_id)
    |> group_by([delivery], delivery.state)
    |> select([delivery], {delivery.state, count(delivery.id)})
    |> Repo.all()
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

  defp visible?(%User{} = user, %NotificationDispatcher{id: id}) do
    Enum.any?(visible_dispatchers(user), &(&1.id == id))
  end

  defp visible_feed_ids(dispatcher_ids) do
    DispatcherFeed
    |> distinct(true)
    |> where([source], source.dispatcher_id in ^dispatcher_ids)
    |> select([source], source.feed_id)
  end

  defp delivered_count(dispatcher_ids) do
    TelegramDelivery
    |> join(:inner, [delivery], event in assoc(delivery, :topic_event))
    |> join(:inner, [delivery, event], topic in assoc(event, :topic))
    |> where(
      [delivery, event, topic],
      topic.dispatcher_id in ^dispatcher_ids and delivery.state == :delivered
    )
    |> select([delivery], count(delivery.id))
    |> Repo.one()
  end

  defp grouped_counts(query), do: query |> Repo.all() |> Map.new()
end
