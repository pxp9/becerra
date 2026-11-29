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

  def create_feed(attrs), do: %Feed{} |> Feed.changeset(attrs) |> Repo.insert()

  def get_or_create_feed(url) do
    %Feed{}
    |> Feed.changeset(%{url: url})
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

    Repo.update_all(
      from(feed in Feed, where: feed.id == ^feed_id),
      set: [last_error: encode_reason(reason), last_error_at: now, updated_at: now]
    )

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
      from source in DispatcherFeed,
        where: not is_nil(source.initial_pending_at),
        distinct: true,
        select: %{feed_id: source.feed_id}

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
  Persists normalized entries and topic events together. A new subscription gets
  the current feed snapshot; existing subscriptions get only newly seen entries.
  """
  def record_poll(%Feed{id: id, last_fetched_at: previous_poll}, response) do
    Repo.transact(fn ->
      case locked_feed(id) do
        %Feed{last_fetched_at: ^previous_poll} = feed ->
          persist_response(feed, response, DateTime.utc_now(:microsecond))

        _deleted_or_polled_again ->
          {:ok, :skipped}
      end
    end)
  end

  defp enabled_feeds do
    from feed in Feed,
      as: :feed,
      where: exists(from source in DispatcherFeed, where: source.feed_id == parent_as(:feed).id)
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
    rows = Enum.map(items, &Entry.attributes(&1, feed.id, now))

    {_count, inserted} =
      Repo.insert_all(Entry, rows,
        on_conflict: :nothing,
        conflict_target: [:feed_id, :fingerprint],
        returning: [:id, :title]
      )

    sources = Dispatch.ingestion_sources(feed.id)
    new_entries = if feed.last_fetched_at, do: inserted, else: []
    current = current_entries_for_initial_polls(sources, feed.id, rows)
    :ok = Dispatch.record_topic_events(sources, new_entries, current, now)

    update_fetch_state(feed, %{last_fetched_at: now, etag: fetch.etag})
  end

  defp current_entries_for_initial_polls(sources, feed_id, rows) do
    if Enum.any?(sources, & &1.initial_pending_at) do
      fingerprints = Enum.map(rows, & &1.fingerprint)

      Repo.all(
        from entry in Entry,
          where: entry.feed_id == ^feed_id and entry.fingerprint in ^fingerprints,
          order_by: [asc_nulls_last: entry.published_at, asc: entry.id]
      )
    else
      []
    end
  end

  defp update_fetch_state(feed, attrs) do
    feed
    |> Changeset.change(Map.merge(%{last_error: nil, last_error_at: nil}, attrs))
    |> Repo.update()
  end
end
