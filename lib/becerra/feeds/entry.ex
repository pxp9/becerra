defmodule Becerra.Feeds.Entry do
  @moduledoc "A normalized feed entry, deduplicated within its feed."

  use Ecto.Schema

  alias Becerra.Feeds.Feed
  alias FeedReader.Item

  schema "feed_entries" do
    belongs_to :feed, Feed
    field :fingerprint, :binary
    field :title, :string
    field :url, :string
    field :published_at, :utc_datetime_usec
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  def attributes(%Item{} = item, feed_id, now) do
    %{
      feed_id: feed_id,
      fingerprint:
        item |> identity() |> :erlang.term_to_binary() |> then(&:crypto.hash(:sha256, &1)),
      title: item.title,
      url: web_url(item.canonical_url),
      published_at: utc(item.published_at),
      inserted_at: now
    }
  end

  defp identity(%Item{uuid: id}) when is_binary(id) and id != "", do: {:id, id}
  defp identity(%Item{canonical_url: url}) when is_binary(url) and url != "", do: {:url, url}

  defp identity(%Item{} = item) do
    {:content, item.title, utc(item.published_at), item.content_full || item.content_summary}
  end

  defp utc(nil), do: nil
  defp utc(time), do: time |> DateTime.to_unix(:microsecond) |> DateTime.from_unix!(:microsecond)

  defp web_url(url) when is_binary(url) do
    case URI.new(url) do
      {:ok, %URI{scheme: scheme, host: host, userinfo: nil}}
      when scheme in ["http", "https"] and is_binary(host) and host != "" ->
        url

      _other ->
        nil
    end
  end

  defp web_url(nil), do: nil
end
