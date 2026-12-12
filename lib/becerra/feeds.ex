defmodule Becerra.Feeds do
  @moduledoc "Manages shared feed sources and persists successful poll results."

  import Ecto.Query

  alias Becerra.Dispatch
  alias Becerra.Dispatch.DispatcherFeed
  alias Becerra.Feeds.{Entry, Feed}
  alias Becerra.Repo
  alias Ecto.Changeset
  alias FeedReader.RemoteResult

  @poll_interval 5 * 60
  @schedule_lookahead 60
  @initial_entry_limit 10

  def create_feed(attrs), do: %Feed{} |> Feed.changeset(attrs) |> Repo.insert()

  def get_or_create_feed(url, attrs \\ %{}) do
    attrs =
      attrs
      |> Map.take(["source_type", "link_selector", "link_template"])
      |> Map.put("url", url)

    %Feed{}
    |> Feed.changeset(attrs)
    |> Repo.insert(on_conflict: :nothing, conflict_target: :url)
    |> case do
      {:ok, %Feed{id: nil, url: url}} -> {:ok, Repo.get_by!(Feed, url: url)}
      other -> other
    end
  end

  def get_enabled_feed(id) do
    enabled_feeds()
    |> where([feed], feed.id == ^id)
    |> Repo.one()
  end

  def pollable_feed_ids do
    enabled_feeds()
    |> select([feed], feed.id)
    |> Repo.all()
  end

  @doc """
  Records why the last poll failed, without touching `last_fetched_at`.

  Recording never raises: a failure while recording must not mask the fetch error.
  """
  def record_poll_failure(feed_id, reason) do
    now = DateTime.utc_now(:microsecond)

    Feed
    |> where([feed], feed.id == ^feed_id)
    |> Repo.update_all(
      set: [last_error: encode_reason(reason), last_error_at: now, updated_at: now]
    )

    Becerra.Stats.notify_changed()
    :ok
  rescue
    _error -> :ok
  end

  @doc false
  def encode_reason({:http_status, status}) when is_integer(status), do: "http_status:#{status}"
  def encode_reason(:feed_fetch_failed), do: "feed_fetch_failed"
  def encode_reason(reason) when is_atom(reason), do: Atom.to_string(reason)
  def encode_reason(_reason), do: "fetch_failed"

  @doc "Active feeds to poll now or schedule within the next minute."
  def poll_schedule(now \\ DateTime.utc_now(:microsecond)) do
    cutoff = DateTime.add(now, @schedule_lookahead - @poll_interval, :second)

    pending =
      DispatcherFeed
      |> where([source], not is_nil(source.initial_pending_at))
      |> distinct(true)
      |> select([source], %{feed_id: source.feed_id})

    enabled_feeds()
    |> join(:left, [feed], source in subquery(pending), on: source.feed_id == feed.id)
    |> where(
      [feed, source],
      is_nil(feed.last_fetched_at) or feed.last_fetched_at <= ^cutoff or
        not is_nil(source.feed_id)
    )
    |> select([feed, source], {feed.id, feed.last_fetched_at, not is_nil(source.feed_id)})
    |> Repo.all()
    |> Enum.map(&schedule_job(&1, now))
  end

  defp schedule_job({id, nil, _pending?}, now), do: {id, now}
  defp schedule_job({id, _last_fetch, true}, now), do: {id, now}

  defp schedule_job({id, last_fetch, false}, now) do
    due_at = DateTime.add(last_fetch, @poll_interval, :second)
    {id, if(DateTime.after?(due_at, now), do: due_at, else: now)}
  end

  @doc """
  Persists entries and topic events together. New subscriptions get up to ten
  recent entries from the current feed; existing subscriptions get only unseen
  entries. Both are queued from oldest to newest.
  """
  def record_poll(%Feed{id: id, last_fetched_at: previous_poll}, response) do
    result =
      Repo.transact(fn ->
        case locked_feed(id) do
          %Feed{last_fetched_at: ^previous_poll} = feed ->
            persist_response(feed, response, DateTime.utc_now(:microsecond))

          _deleted_or_polled_again ->
            {:ok, :skipped}
        end
      end)

    if result != {:ok, :skipped}, do: Becerra.Stats.notify_changed()
    result
  end

  defp enabled_feeds do
    source_feed_ids = DispatcherFeed |> distinct(true) |> select([source], source.feed_id)
    Feed |> where([feed], feed.id in subquery(source_feed_ids))
  end

  defp locked_feed(id) do
    Feed
    |> where(id: ^id)
    |> lock("FOR UPDATE")
    |> Repo.one()
  end

  defp persist_response(feed, :not_modified, now) do
    update_fetch_state(feed, %{last_fetched_at: now})
  end

  defp persist_response(feed, %RemoteResult{items: items, fetch: fetch}, now) do
    rows = chronological_rows(items, feed.id, now)
    fingerprints = Enum.map(rows, & &1.fingerprint)

    {_count, inserted} =
      Repo.insert_all(Entry, rows,
        on_conflict: :nothing,
        conflict_target: [:feed_id, :fingerprint],
        returning: [:id, :fingerprint, :title]
      )

    sources = Dispatch.ingestion_sources(feed.id)
    new_entries = if feed.last_fetched_at, do: in_feed_order(inserted, fingerprints), else: []
    current = initial_entries(sources, feed.id, fingerprints)
    :ok = Dispatch.record_topic_events(sources, new_entries, current, now)

    update_fetch_state(feed, %{last_fetched_at: now, etag: fetch.etag})
  end

  defp chronological_rows(items, feed_id, now) do
    items
    |> Enum.map(&Entry.attributes(&1, feed_id, now))
    |> Enum.uniq_by(& &1.fingerprint)
    # For equal or missing dates, assume the feed lists newest first.
    |> Enum.reverse()
    |> Enum.sort_by(&publication_order/1)
  end

  defp publication_order(%{published_at: nil}), do: {0, 0}
  defp publication_order(%{published_at: time}), do: {1, DateTime.to_unix(time, :microsecond)}

  defp initial_entries(sources, feed_id, fingerprints) do
    if Enum.any?(sources, & &1.initial_pending_at) do
      recent = Enum.take(fingerprints, -@initial_entry_limit)

      Entry
      |> where([entry], entry.feed_id == ^feed_id and entry.fingerprint in ^recent)
      |> select([entry], map(entry, [:id, :fingerprint, :title]))
      |> Repo.all()
      |> in_feed_order(recent)
    else
      []
    end
  end

  defp in_feed_order(entries, fingerprints) do
    by_fingerprint = Map.new(entries, &{&1.fingerprint, &1})
    for fingerprint <- fingerprints, entry = Map.get(by_fingerprint, fingerprint), do: entry
  end

  defp update_fetch_state(feed, attrs) do
    feed
    |> Changeset.change(Map.merge(%{last_error: nil, last_error_at: nil}, attrs))
    |> Repo.update()
  end
end
