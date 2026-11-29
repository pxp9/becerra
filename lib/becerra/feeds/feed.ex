defmodule Becerra.Feeds.Feed do
  @moduledoc "A shared feed source, independent of its dispatchers and their topics."

  use Ecto.Schema
  import Ecto.Changeset

  schema "feeds" do
    field :url, :string
    field :last_fetched_at, :utc_datetime_usec
    field :etag, :string
    field :last_error, :string
    field :last_error_at, :utc_datetime_usec

    timestamps(type: :utc_datetime)
  end

  def changeset(feed, attrs) do
    feed
    |> cast(attrs, [:url])
    |> update_change(:url, &String.trim/1)
    |> validate_required([:url])
    |> validate_length(:url, max: 2_048, count: :bytes)
    |> validate_change(:url, &validate_url/2)
    |> unique_constraint(:url)
  end

  defp validate_url(:url, url) do
    case URI.new(url) do
      {:ok, %URI{scheme: scheme, host: host, port: port, userinfo: nil, fragment: nil}}
      when scheme in ["http", "https"] and is_binary(host) and host != "" and port in 1..65_535 ->
        []

      _other ->
        [url: "must be an HTTP(S) URL without credentials or a fragment"]
    end
  end
end
