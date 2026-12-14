defmodule Becerra.Telegram.Deliveries do
  @moduledoc "Claims Telegram work durably and tracks confirmed notification deliveries."

  use Gettext, backend: BecerraWeb.Gettext

  import Ecto.Query

  alias Becerra.Dispatch
  alias Becerra.Dispatch.{DispatcherFeed, TopicEvent}
  alias Becerra.Repo
  alias Becerra.Telegram.{Bot, Delivery}
  alias ExGram.Model.Message

  def pending_ids(limit) do
    TopicEvent
    |> join(:left, [event], delivery in Delivery, on: delivery.topic_event_id == event.id)
    |> where([event, delivery], is_nil(delivery.id) or delivery.state == :pending)
    |> order_by([event], event.id)
    |> select([event], event.id)
    |> limit(^limit)
    |> Repo.all()
  end

  @doc "Returns the most recent confirmed Telegram delivery for this dispatcher feed."
  def last_delivered_at(%DispatcherFeed{dispatcher_id: dispatcher_id, feed_id: feed_id}) do
    Delivery
    |> join(:inner, [delivery], event in assoc(delivery, :topic_event))
    |> join(:inner, [delivery, event], entry in assoc(event, :entry))
    |> join(:inner, [delivery, event, entry], topic in assoc(event, :topic))
    |> where(
      [delivery, event, entry, topic],
      entry.feed_id == ^feed_id and topic.dispatcher_id == ^dispatcher_id
    )
    |> where([delivery], delivery.state == :delivered)
    |> select([delivery], max(delivery.delivered_at))
    |> Repo.one()
  end

  def expire_sends do
    now = DateTime.utc_now(:microsecond)
    cutoff = DateTime.add(now, -120, :second)

    {count, result} =
      Delivery
      |> where([delivery], delivery.state == :sending and delivery.updated_at < ^cutoff)
      |> Repo.update_all(
        set: [state: :uncertain, error_reason: "interrupted_send", updated_at: now]
      )

    if count > 0, do: Becerra.Stats.notify_changed()
    {count, result}
  end

  def deliver(event_id, client) do
    with %TopicEvent{} = event <- Repo.get(TopicEvent, event_id),
         %Delivery{id: delivery_id} <- claim(event_id) do
      event = Repo.preload(event, [:entry, topic: :dispatcher])
      finish(delivery_id, send_message(event, client))
    else
      nil -> :ok
    end
  end

  defp claim(event_id) do
    now = DateTime.utc_now(:microsecond)

    pending =
      Delivery
      |> where([delivery], delivery.state == :pending)
      |> update(set: [state: :sending, updated_at: ^now])

    {_count, claims} =
      Repo.insert_all(
        Delivery,
        [%{topic_event_id: event_id, state: :sending, inserted_at: now, updated_at: now}],
        on_conflict: pending,
        conflict_target: :topic_event_id,
        returning: [:id]
      )

    List.first(claims)
  end

  defp send_message(%TopicEvent{entry: entry, topic: topic}, client) do
    title = String.trim(entry.title || "")

    title =
      if title == "", do: gettext("Untitled feed entry"), else: String.byte_slice(title, 0, 1_024)

    url = entry.url && String.byte_slice(delivery_url(entry, topic.dispatcher), 0, 2_048)
    date = entry.published_at && Calendar.strftime(entry.published_at, "%d-%m-%Y")
    text = Enum.join(Enum.reject([title, url, date], &is_nil/1), "\n\n")

    preview_url = if url == entry.url, do: url

    opts = client ++ Bot.message_options(topic.telegram_thread_id, preview_url)
    ExGram.send_message(topic.dispatcher.forum_chat_id, text, opts)
  end

  # Only Telegram delivery uses the forum's template. Entries and webhooks keep the original URL.
  defp delivery_url(entry, dispatcher) do
    case Dispatch.get_source(dispatcher, entry.feed_id) do
      %DispatcherFeed{link_template: template} when is_binary(template) ->
        String.replace(template, "%{url}", entry.url)

      _no_template ->
        entry.url
    end
  end

  defp finish(id, {:ok, %Message{message_id: message_id}})
       when is_integer(message_id) and message_id > 0 do
    complete(id,
      state: :delivered,
      message_id: message_id,
      delivered_at: DateTime.utc_now(:microsecond),
      error_reason: nil
    )
  end

  defp finish(id, {:error, %ExGram.Error{code: 429, metadata: metadata}}) do
    delay =
      case metadata do
        %{parameters: %{retry_after: seconds}} when is_integer(seconds) and seconds > 0 -> seconds
        _ -> 30
      end

    :ok = complete(id, state: :pending, error_reason: "rate_limited")
    {:snooze, delay}
  end

  defp finish(id, {:error, %ExGram.Error{code: status}})
       when is_integer(status) and status in 400..499 do
    complete(id, state: :failed, error_reason: "telegram_http_#{status}")
  end

  defp finish(id, _ambiguous) do
    complete(id, state: :uncertain, error_reason: "unconfirmed_send")
  end

  defp complete(id, attrs) do
    {count, _} =
      Delivery
      |> where([delivery], delivery.id == ^id and delivery.state == :sending)
      |> Repo.update_all(set: Keyword.put(attrs, :updated_at, DateTime.utc_now(:microsecond)))

    if count > 0, do: Becerra.Stats.notify_changed()
    :ok
  end
end
