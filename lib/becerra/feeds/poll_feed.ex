defmodule Becerra.Feeds.PollFeed do
  @moduledoc "Fetches one shared feed and persists its new entries and topic events."

  use Oban.Worker,
    queue: :feed_fetches,
    max_attempts: 4,
    unique: [period: :infinity, states: :incomplete, fields: [:worker, :args], keys: [:feed_id]]

  alias Becerra.Dispatch
  alias Becerra.Feeds
  alias Becerra.Feeds.{Feed, Fetcher}

  def enqueue_now(feed_id) do
    %{feed_id: feed_id}
    |> new(
      scheduled_at: DateTime.utc_now(:microsecond),
      replace: [scheduled: [:scheduled_at], retryable: [:scheduled_at]]
    )
    |> Oban.insert()
  end

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"feed_id" => feed_id}}) do
    with %Feed{} = feed <- Feeds.get_enabled_feed(feed_id),
         {:ok, response} <- Fetcher.fetch(unconditional_if_pending(feed)),
         {:ok, _status} <- Feeds.record_poll(feed, response) do
      # A subscription may have arrived during a conditional request that returned 304.
      if Dispatch.initial_poll_pending?(feed_id), do: {:snooze, 1}, else: :ok
    else
      failure -> handle_poll_failure(feed_id, failure)
    end
  end

  defp handle_poll_failure(_feed_id, nil), do: :ok

  defp handle_poll_failure(feed_id, {:error, reason}) do
    :ok = Feeds.record_poll_failure(feed_id, reason)
    {:error, reason}
  end

  defp unconditional_if_pending(%Feed{} = feed) do
    if Dispatch.initial_poll_pending?(feed.id), do: %{feed | etag: nil}, else: feed
  end

  @impl Oban.Worker
  def timeout(_job), do: :timer.seconds(30)
end
