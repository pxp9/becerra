defmodule Becerra.Webhooks do
  @moduledoc "Topic-scoped HTTPS subscriptions and their independent delivery records."

  import Ecto.Query

  alias Becerra.Dispatch.NotificationDispatcher
  alias Becerra.Repo
  alias Becerra.Webhooks.{Deliver, Delivery, Subscription}

  @max_per_topic 20

  @doc "Registers an HTTPS callback for one topic of the dispatcher."
  def subscribe(%NotificationDispatcher{} = dispatcher, attrs) do
    result =
      Repo.transact(fn ->
        with {:ok, topic} <- fetch_topic(dispatcher, attrs["topic_id"]),
             {:ok, _count} <- check_capacity(topic),
             {:ok, subscription} <- insert_subscription(dispatcher, topic, attrs) do
          {:ok, {subscription, subscription.secret}}
        end
      end)

    case result do
      {:ok, {subscription, secret}} -> {:ok, subscription, secret}
      {:error, reason} -> {:error, reason}
    end
  end

  def list(%NotificationDispatcher{id: id}) do
    Repo.all(
      from subscription in Subscription,
        where: subscription.dispatcher_id == ^id,
        order_by: subscription.id
    )
  end

  def revoke(%NotificationDispatcher{id: id}, subscription_id) do
    case Repo.delete_all(
           from subscription in Subscription,
             where: subscription.id == ^subscription_id and subscription.dispatcher_id == ^id
         ) do
      {1, _} -> {:ok, :revoked}
      {0, _} -> {:error, :not_found}
    end
  end

  @doc "Enabled subscriptions for topics that just received events."
  def active_for_topics(topic_ids) do
    Subscription
    |> where([s], s.topic_id in ^topic_ids and s.state == :active)
    |> Repo.all()
    |> Enum.group_by(& &1.topic_id)
  end

  @doc "Creates pending delivery rows and Oban jobs for one new topic event."
  def enqueue(%{id: event_id}, subscriptions, now) do
    {_count, inserted} = insert_pending(event_id, subscriptions, now)

    Enum.map(inserted, &Deliver.new(%{delivery_id: &1.id}))
  end

  defp insert_pending(_event_id, [], _now), do: {0, []}

  defp insert_pending(event_id, subscriptions, now) do
    rows =
      Enum.map(subscriptions, fn subscription ->
        %{
          subscription_id: subscription.id,
          topic_event_id: event_id,
          state: :pending,
          attempts: 0,
          inserted_at: now,
          updated_at: now
        }
      end)

    Repo.insert_all(Delivery, rows,
      on_conflict: :nothing,
      conflict_target: [:subscription_id, :topic_event_id],
      returning: [:id]
    )
  end

  def get_delivery(id) do
    Delivery
    |> Repo.get(id)
    |> case do
      nil -> nil
      delivery -> Repo.preload(delivery, [:subscription, topic_event: [:entry, :topic]])
    end
  end

  @doc "Latest delivery row per subscription, for the dashboard."
  def last_deliveries([]), do: %{}

  def last_deliveries(subscription_ids) do
    Delivery
    |> where([d], d.subscription_id in ^subscription_ids)
    |> distinct([d], d.subscription_id)
    |> order_by([d], asc: d.subscription_id, desc: d.id)
    |> Repo.all()
    |> Map.new(&{&1.subscription_id, &1})
  end

  @doc "Claims a pending delivery so overlapping jobs cannot both send."
  def claim(%Delivery{id: id}) do
    now = DateTime.utc_now(:microsecond)

    {count, _} =
      Repo.update_all(
        from(delivery in Delivery, where: delivery.id == ^id and delivery.state == :pending),
        set: [state: :sending, updated_at: now],
        inc: [attempts: 1]
      )

    count == 1
  end

  def finish(%Delivery{id: id}, attrs) do
    {_count, _} =
      Repo.update_all(
        from(delivery in Delivery, where: delivery.id == ^id),
        set: Keyword.put(attrs, :updated_at, DateTime.utc_now(:microsecond))
      )

    :ok
  end

  def mark_retry(%Delivery{id: id}, status, error) do
    {_count, _} =
      Repo.update_all(
        from(delivery in Delivery, where: delivery.id == ^id),
        set: [
          state: :pending,
          last_status: status,
          last_error: error,
          updated_at: DateTime.utc_now(:microsecond)
        ]
      )

    :ok
  end

  def pending_ids_for(limit), do: pending_ids(limit)

  def pending_ids(limit) do
    Repo.all(
      from delivery in Delivery,
        where: delivery.state == :pending,
        order_by: delivery.id,
        limit: ^limit,
        select: delivery.id
    )
  end

  @doc "Marks stalled sends as failed instead of retrying them blindly."
  def expire_sends do
    cutoff = DateTime.add(DateTime.utc_now(:microsecond), -120, :second)

    Repo.update_all(
      from(delivery in Delivery,
        where: delivery.state == :sending and delivery.updated_at < ^cutoff
      ),
      set: [state: :failed, last_error: "interrupted", updated_at: DateTime.utc_now(:microsecond)]
    )
  end

  defp fetch_topic(dispatcher, topic_id) do
    case Integer.parse(to_string(topic_id || "")) do
      {id, ""} ->
        case Repo.get_by(Becerra.Dispatch.Topic, id: id, dispatcher_id: dispatcher.id) do
          nil -> {:error, :topic_not_found}
          topic -> {:ok, topic}
        end

      _invalid ->
        {:error, :topic_not_found}
    end
  end

  defp check_capacity(topic) do
    count =
      Repo.aggregate(from(s in Subscription, where: s.topic_id == ^topic.id), :count)

    if count < @max_per_topic, do: {:ok, count}, else: {:error, :too_many_subscriptions}
  end

  defp insert_subscription(dispatcher, topic, attrs) do
    %Subscription{}
    |> Subscription.changeset(%{
      dispatcher_id: dispatcher.id,
      topic_id: topic.id,
      url: attrs["url"],
      created_by_telegram_id: attrs["created_by_telegram_id"]
    })
    |> Ecto.Changeset.put_change(:secret, :crypto.strong_rand_bytes(32))
    |> Repo.insert()
  end
end
