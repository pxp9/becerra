defmodule Becerra.Dispatch do
  @moduledoc "Manages dispatchers, forum topics, and feed-to-topic routing."

  import Ecto.Query

  alias Becerra.Dispatch.{
    DispatcherFeed,
    NotificationDispatcher,
    RoutingRule,
    Topic,
    TopicEvent
  }

  alias Becerra.Feeds
  alias Becerra.Feeds.{Feed, PollFeed}
  alias Becerra.Repo
  alias Becerra.Telegram.DeliverTopicEvent
  alias Becerra.Webhooks
  alias Ecto.Changeset

  @doc "Registers a forum group and its General topic atomically."
  def register_dispatcher(attrs) do
    Repo.transact(fn ->
      with {:ok, dispatcher} <-
             Repo.insert(NotificationDispatcher.changeset(%NotificationDispatcher{}, attrs)),
           {:ok, _general} <- Repo.insert(Topic.general_changeset(dispatcher)) do
        {:ok, dispatcher}
      end
    end)
  end

  def get_dispatcher(chat_id), do: Repo.get_by(NotificationDispatcher, forum_chat_id: chat_id)

  @doc "Updates dashboard-editable dispatcher fields, such as its title or invite link."
  def update_dispatcher(%NotificationDispatcher{} = dispatcher, attrs) do
    dispatcher
    |> NotificationDispatcher.changeset(attrs)
    |> Repo.update()
  end

  def list_owned_dispatchers(owner_id) do
    NotificationDispatcher
    |> where([d], d.owner_telegram_id == ^owner_id)
    |> order_by([d], d.id)
    |> Repo.all()
  end

  @doc "Every registered dispatcher, regardless of owner."
  def all_dispatchers do
    NotificationDispatcher |> order_by([d], d.id) |> Repo.all()
  end

  @doc "Dispatchers visible to actor: every dispatcher for the instance owner, otherwise their own."
  def list_managed_dispatchers(actor_id) do
    query =
      NotificationDispatcher
      |> order_by([d], d.id)
      |> limit(100)

    if Becerra.Authorization.owner?(actor_id),
      do: query |> Repo.all(),
      else: query |> where([d], d.owner_telegram_id == ^actor_id) |> Repo.all()
  end

  def list_topics(%NotificationDispatcher{id: id}) do
    Topic
    |> where([topic], topic.dispatcher_id == ^id)
    |> order_by([topic], topic.id)
    |> Repo.all()
  end

  def list_sources(%NotificationDispatcher{id: id}, limit) do
    DispatcherFeed
    |> where([source], source.dispatcher_id == ^id)
    |> order_by([source], source.feed_id)
    |> preload(:feed)
    |> limit(^limit)
    |> Repo.all()
  end

  def get_source(%NotificationDispatcher{id: id}, feed_id) do
    Repo.get_by(DispatcherFeed, dispatcher_id: id, feed_id: feed_id)
  end

  def get_topic(%NotificationDispatcher{id: id}, thread_id) when thread_id in [nil, 1] do
    Topic
    |> where([t], t.dispatcher_id == ^id and is_nil(t.telegram_thread_id))
    |> Repo.one()
  end

  def get_topic(%NotificationDispatcher{id: id}, thread_id) do
    Repo.get_by(Topic, dispatcher_id: id, telegram_thread_id: thread_id)
  end

  def register_topic(%NotificationDispatcher{id: dispatcher_id}, attrs) do
    %Topic{dispatcher_id: dispatcher_id}
    |> Topic.changeset(attrs)
    |> Repo.insert()
  end

  @doc "Registers a Telegram thread, optionally refreshing its name when known."
  def ensure_topic(%NotificationDispatcher{} = dispatcher, thread_id, name, opts \\ []) do
    on_conflict = if opts[:rename], do: {:replace, [:name, :updated_at]}, else: :nothing

    result =
      %Topic{dispatcher_id: dispatcher.id}
      |> Topic.changeset(%{telegram_thread_id: thread_id, name: name})
      |> Repo.insert(
        conflict_target: [:dispatcher_id, :telegram_thread_id],
        on_conflict: on_conflict,
        returning: true
      )

    case result do
      {:ok, %Topic{id: nil}} -> {:ok, get_topic(dispatcher, thread_id)}
      result -> result
    end
  end

  def follow_feed_url(%NotificationDispatcher{} = dispatcher, attrs) do
    {template, feed_attrs} = Map.pop(attrs, "link_template")

    Repo.transact(fn ->
      with {:ok, feed} <- Feeds.get_or_create_feed(feed_attrs["url"], feed_attrs) do
        enable_feed(dispatcher, feed, template)
      end
    end)
  end

  def enable_feed(dispatcher, %Feed{} = feed),
    do: enable_feed(dispatcher, feed, feed.link_template)

  defp enable_feed(%NotificationDispatcher{id: dispatcher_id}, %Feed{id: feed_id}, template) do
    Repo.transact(fn ->
      with {:ok, source} <- insert_enabled_source(dispatcher_id, feed_id, template),
           {:ok, _job} <- PollFeed.enqueue_now(feed_id) do
        {:ok, source}
      end
    end)
  end

  @doc "Follows a feed and installs its topic rule before the first poll can run."
  def subscribe(%NotificationDispatcher{} = dispatcher, %Feed{} = feed, topic) do
    Repo.transact(fn ->
      with {:ok, source} <- subscription_source(dispatcher, feed),
           :ok <- ensure_subscription_rule(source, topic) do
        {:ok, source}
      end
    end)
  end

  defp subscription_source(dispatcher, feed) do
    source =
      DispatcherFeed
      |> where([source], source.dispatcher_id == ^dispatcher.id and source.feed_id == ^feed.id)
      |> lock("FOR UPDATE")
      |> Repo.one()

    case source do
      nil -> enable_feed(dispatcher, feed)
      source -> {:ok, source}
    end
  end

  defp ensure_subscription_rule(_source, nil), do: :ok

  defp ensure_subscription_rule(source, %Topic{id: topic_id}) do
    exists? =
      RoutingRule
      |> where([rule], rule.dispatcher_feed_id == ^source.id and rule.topic_id == ^topic_id)
      |> where([rule], rule.match_kind == :all)
      |> Repo.exists?()

    if exists? do
      :ok
    else
      case create_rule(source, %{topic_id: topic_id, match_kind: :all}) do
        {:ok, _rule} -> :ok
        {:error, _reason} = error -> error
      end
    end
  end

  def initial_poll_pending?(feed_id) do
    DispatcherFeed
    |> where([source], source.feed_id == ^feed_id and not is_nil(source.initial_pending_at))
    |> Repo.exists?()
  end

  defp insert_enabled_source(dispatcher_id, feed_id, template) do
    %DispatcherFeed{}
    |> DispatcherFeed.changeset(%{dispatcher_id: dispatcher_id, feed_id: feed_id})
    |> DispatcherFeed.link_template_changeset(template)
    |> Changeset.put_change(:initial_pending_at, DateTime.utc_now(:microsecond))
    |> Repo.insert()
  end

  @doc "Updates Telegram links for this forum only, without changing the shared feed."
  def update_link_template(dispatcher, feed_id, template) do
    case get_source(dispatcher, feed_id) do
      nil ->
        {:error, :not_found}

      source ->
        source
        |> DispatcherFeed.link_template_changeset(template)
        |> Repo.update(stale_error_field: :link_template)
    end
  end

  @doc "Stops polling a feed for this dispatcher; its routing rules cascade away."
  def disable_feed(%NotificationDispatcher{id: dispatcher_id}, feed_id) do
    {count, _} =
      DispatcherFeed
      |> where([source], source.dispatcher_id == ^dispatcher_id and source.feed_id == ^feed_id)
      |> Repo.delete_all()

    if count > 0, do: {:ok, :removed}, else: {:error, :not_found}
  end

  def list_rules(%NotificationDispatcher{id: dispatcher_id}) do
    RoutingRule
    |> where([rule], rule.dispatcher_id == ^dispatcher_id)
    |> order_by([rule], rule.id)
    |> Repo.all()
  end

  def get_rule(%NotificationDispatcher{id: dispatcher_id}, rule_id) do
    Repo.get_by(RoutingRule, id: rule_id, dispatcher_id: dispatcher_id)
  end

  def update_rule(%RoutingRule{} = rule, attrs) do
    rule |> RoutingRule.changeset(attrs) |> Repo.update()
  end

  def delete_rule(%NotificationDispatcher{id: dispatcher_id}, rule_id) do
    {count, _} =
      RoutingRule
      |> where([rule], rule.id == ^rule_id and rule.dispatcher_id == ^dispatcher_id)
      |> Repo.delete_all()

    if count > 0, do: {:ok, :deleted}, else: {:error, :not_found}
  end

  @doc "Enables an existing feed and starts its first poll."
  def follow_feed(%NotificationDispatcher{} = dispatcher, feed_id) do
    case Repo.get(Feed, feed_id) do
      nil -> {:error, :feed_not_found}
      feed -> enable_feed(dispatcher, feed)
    end
  end

  def create_rule(%DispatcherFeed{id: dispatcher_feed_id, dispatcher_id: dispatcher_id}, attrs) do
    %RoutingRule{dispatcher_feed_id: dispatcher_feed_id, dispatcher_id: dispatcher_id}
    |> RoutingRule.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Returns distinct topics for an entry from an enabled feed.

  General is the fallback when no rule matches.
  """
  def route_topics(%DispatcherFeed{} = source, title) do
    source
    |> Repo.preload(routing_preloads(), force: true)
    |> matching_topics(title)
  end

  @doc false
  def ingestion_sources(feed_id) do
    DispatcherFeed
    |> where(feed_id: ^feed_id)
    |> Repo.all()
    |> Repo.preload(routing_preloads())
  end

  @doc false
  def record_topic_events(sources, new_entries, current_entries, now) do
    for source <- sources,
        %{id: entry_id, title: title} <- entries_for(source, new_entries, current_entries),
        %{id: topic_id} <- matching_topics(source, title) do
      %{entry_id: entry_id, topic_id: topic_id, inserted_at: now}
    end
    |> Enum.chunk_every(1_000)
    |> Enum.each(&insert_and_enqueue/1)

    pending_ids = for source <- sources, source.initial_pending_at, do: source.id

    DispatcherFeed
    |> where([source], source.id in ^pending_ids)
    |> Repo.update_all(set: [initial_pending_at: nil])

    :ok
  end

  defp entries_for(%DispatcherFeed{initial_pending_at: nil}, new_entries, _current),
    do: new_entries

  defp entries_for(%DispatcherFeed{}, _new, current_entries), do: current_entries

  defp insert_and_enqueue([]), do: {:ok, []}

  defp insert_and_enqueue(events) do
    {_count, inserted} =
      Repo.insert_all(TopicEvent, events,
        on_conflict: :nothing,
        conflict_target: [:entry_id, :topic_id],
        returning: [:id, :topic_id]
      )

    subscriptions = Webhooks.active_for_topics(Enum.map(inserted, & &1.topic_id))
    now = DateTime.utc_now(:microsecond)

    jobs =
      inserted
      |> Enum.sort_by(& &1.id)
      |> Enum.flat_map(fn event ->
        [DeliverTopicEvent.new(%{topic_event_id: event.id})] ++
          Webhooks.enqueue(event, Map.get(subscriptions, event.topic_id, []), now)
      end)

    Oban.insert_all(jobs)
  end

  defp routing_preloads do
    general_topics = Topic |> where([topic], is_nil(topic.telegram_thread_id))
    [routing_rules: :topic, dispatcher: [topics: general_topics]]
  end

  defp matching_topics(%DispatcherFeed{routing_rules: rules, dispatcher: dispatcher}, title) do
    rules
    |> Stream.filter(&RoutingRule.matches?(&1, title))
    |> Stream.map(& &1.topic)
    |> Enum.uniq_by(& &1.id)
    |> case do
      [] -> dispatcher.topics
      topics -> topics
    end
  end
end
