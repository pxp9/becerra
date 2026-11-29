defmodule Becerra.Feeds.Fetcher do
  @moduledoc "Fetches enabled feeds with FeedReader's bounded Req transport."

  alias Becerra.Feeds.Feed
  alias FeedReader.RemoteResult

  @max_compressed_bytes 2 * 1_024 * 1_024
  @max_decoded_bytes 8 * 1_024 * 1_024
  @max_items 1_000

  # FeedReader 0.5.0's inferred success type omits RemoteResult, though the Req transport returns it.
  @dialyzer {:no_match, fetch: 1}
  def fetch(%Feed{} = feed) do
    http_options =
      Keyword.merge(config()[:http_options] || [],
        redirect: false,
        connect_options: [timeout: 5_000],
        receive_timeout: 5_000
      )

    result =
      FeedReader.fetch_and_parse(feed.url,
        http_options: http_options,
        http_retry_attempts: 0,
        previous_etag: feed.etag,
        max_compressed_bytes: @max_compressed_bytes,
        max_decoded_bytes: @max_decoded_bytes,
        max_temp_bytes: @max_decoded_bytes,
        max_items: @max_items + 1
      )

    case result do
      {:ok, %RemoteResult{item_limit_reached?: true}} ->
        {:error, :too_many_feed_entries}

      {:ok, :not_modified} when is_nil(feed.etag) ->
        {:error, :unexpected_not_modified}

      {:ok, result} ->
        {:ok, result}

      {:error, {:http_status, status}} when is_integer(status) ->
        {:error, {:http_status, status}}

      {:error, reason} when reason in [:not_found, :forbidden, :too_many_requests, :timeout] ->
        {:error, reason}

      {:error, _reason} ->
        {:error, :feed_fetch_failed}
    end
  end

  defp config, do: Application.get_env(:becerra, __MODULE__, [])
end
