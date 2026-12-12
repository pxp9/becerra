defmodule Becerra.Feeds.Fetcher do
  @moduledoc """
  Fetches enabled feeds with a bounded Req transport.

  Feeds are either classic `feed` sources parsed by FeedReader, or `index`
  sources: plain HTML pages whose entry links are extracted with LazyHTML
  and returned as the same `FeedReader.Item` structs.
  """

  alias Becerra.Feeds.Feed
  alias FeedReader.{Fetch, Item, RemoteResult}

  @max_compressed_bytes 2 * 1_024 * 1_024
  @max_decoded_bytes 8 * 1_024 * 1_024
  @max_items 1_000
  @default_link_selector "a[href]"

  # FeedReader 0.5.0's inferred success type omits RemoteResult, though the Req transport returns it.
  def fetch(%Feed{source_type: "index"} = feed), do: fetch_index(feed)
  def fetch(%Feed{} = feed), do: fetch_feed(feed)

  @dialyzer {:no_match, fetch_feed: 1}
  defp fetch_feed(%Feed{} = feed) do
    result =
      FeedReader.fetch_and_parse(feed.url,
        http_options: http_options(),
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

  defp fetch_index(%Feed{} = feed) do
    opts =
      Keyword.merge(
        [into: &collect_index_body/2, headers: conditional_headers(feed.etag)],
        http_options()
      )

    case Req.run(feed.url, opts) do
      {_request, %Req.Response{status: 304}} ->
        if is_nil(feed.etag), do: {:error, :unexpected_not_modified}, else: {:ok, :not_modified}

      {request, %Req.Response{status: status} = response} when status in 200..299 ->
        index_success(request, response, status, feed)

      {_request, %Req.Response{status: status}} ->
        {:error, index_status_error(status)}

      {_request, %Req.TransportError{reason: :timeout}} ->
        {:error, :timeout}

      {_request, _exception} ->
        {:error, :feed_fetch_failed}
    end
  end

  defp index_success(request, response, status, feed) do
    case index_body(request) do
      {:ok, body} ->
        {:ok,
         %RemoteResult{
           items: index_items(body, request.url, feed),
           fetch: %Fetch{
             etag: first_header(response, "etag"),
             final_url: to_string(request.url),
             status: status
           }
         }}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp index_status_error(403), do: :forbidden
  defp index_status_error(404), do: :not_found
  defp index_status_error(429), do: :too_many_requests
  defp index_status_error(status), do: {:http_status, status}

  # Streams the decoded body into request private memory, halting once the
  # decoded size cap is exceeded, mirroring FeedReader's download limits.
  defp collect_index_body({:data, chunk}, {request, response}) do
    {chunks, size} = Map.get(request.private, :index_body, {[], 0})
    size = size + byte_size(chunk)

    if size > @max_decoded_bytes do
      {:halt, {%{request | private: Map.put(request.private, :index_body, :exceeded)}, response}}
    else
      {:cont,
       {
         %{request | private: Map.put(request.private, :index_body, {[chunk | chunks], size})},
         response
       }}
    end
  end

  defp conditional_headers(nil), do: []

  defp conditional_headers(etag) when is_binary(etag), do: [{"if-none-match", etag}]

  defp first_header(response, name) do
    case Req.Response.get_header(response, name) do
      [value | _rest] when is_binary(value) -> value
      _other -> nil
    end
  end

  defp index_body(request) do
    case Map.get(request.private, :index_body) do
      :exceeded -> {:error, :index_page_too_large}
      {chunks, _size} -> {:ok, chunks |> Enum.reverse() |> IO.iodata_to_binary()}
      nil -> {:error, :feed_fetch_failed}
    end
  end

  defp index_items(body, base_url, %Feed{} = feed) do
    selector = feed.link_selector || @default_link_selector

    case safe_query(body, selector) do
      {:ok, nodes} ->
        nodes
        |> Enum.map(fn link ->
          href = fetch_attr(link, "href")

          %Item{
            title: blank_to_nil(LazyHTML.text(link)) || href,
            canonical_url: resolve_url(base_url, href)
          }
        end)
        |> Enum.reject(&is_nil(&1.canonical_url))
        |> Enum.uniq_by(& &1.canonical_url)
        |> Enum.take(@max_items)
    end
  end

  defp safe_query(body, selector) do
    {:ok, body |> LazyHTML.from_document() |> LazyHTML.query(selector) |> Enum.to_list()}
  rescue
    _invalid_selector -> {:ok, []}
  end

  defp fetch_attr(link, name) do
    case LazyHTML.attribute(link, name) do
      [value | _] when is_binary(value) -> value
      _other -> nil
    end
  end

  defp resolve_url(base_url, href) when is_binary(href) do
    href = String.trim(href)

    case URI.merge(base_url, href) do
      %URI{scheme: scheme, host: host} = uri when scheme in ["http", "https"] ->
        if is_binary(host) and host != "", do: URI.to_string(uri), else: nil

      _other ->
        nil
    end
  rescue
    _invalid_uri -> nil
  end

  defp resolve_url(_base_url, _href), do: nil

  defp blank_to_nil(text) do
    case String.trim(text) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp http_options do
    Keyword.merge(config()[:http_options] || [],
      redirect: false,
      connect_options: [timeout: 5_000],
      receive_timeout: 5_000
    )
  end

  defp config, do: Application.get_env(:becerra, __MODULE__, [])
end
