defmodule Becerra.Webhooks.Payload do
  @moduledoc "Builds and signs the JSON event body. Feed URLs are never included."

  alias Becerra.Webhooks.Delivery

  def encode(%Delivery{topic_event: %{entry: entry, topic: topic, id: event_id}}) do
    Jason.encode!(%{
      id: "evt_#{event_id}",
      type: "feed.entry",
      topic: %{id: topic.id, name: topic.name},
      entry: %{
        title: bounded(entry.title, 1_024),
        url: bounded(entry.url, 2_048),
        published_at: entry.published_at && DateTime.to_iso8601(entry.published_at)
      }
    })
  end

  def signature(secret, timestamp, body) do
    digest = :crypto.mac(:hmac, :sha256, secret, "#{timestamp}.#{body}")
    "t=#{timestamp},v1=#{Base.encode16(digest, case: :lower)}"
  end

  def timestamp, do: System.system_time(:second)

  defp bounded(nil, _limit), do: nil
  defp bounded(value, limit), do: String.slice(value, 0, limit)
end
