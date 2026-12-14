defmodule Becerra.Feeds.Feed do
  @moduledoc "A shared feed source, independent of its dispatchers and their topics."

  use Ecto.Schema
  import Ecto.Changeset

  schema "feeds" do
    field :url, :string
    field :source_type, :string, default: "feed"
    field :link_selector, :string
    field :link_template, :string
    field :last_fetched_at, :utc_datetime_usec
    field :etag, :string
    field :last_error, :string
    field :last_error_at, :utc_datetime_usec

    timestamps(type: :utc_datetime)
  end

  def changeset(feed, attrs) do
    feed
    |> cast(attrs, [:url, :source_type, :link_selector, :link_template])
    |> update_change(:url, &String.trim/1)
    |> update_change(:link_selector, &blank_to_nil/1)
    |> validate_required([:url])
    |> validate_length(:url, max: 2_048, count: :bytes)
    |> validate_change(:url, &validate_url/2)
    |> validate_inclusion(:source_type, ~w(feed index))
    |> validate_length(:link_selector, max: 500)
    |> validate_link_template()
    |> unique_constraint(:url)
  end

  def validate_link_template(changeset) do
    changeset
    |> update_change(:link_template, &blank_to_nil/1)
    |> validate_length(:link_template, max: 2_048, count: :bytes)
    |> validate_change(:link_template, &validate_link_template/2)
  end

  defp blank_to_nil(text) when is_binary(text) do
    case String.trim(text) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_to_nil(other), do: other

  defp validate_url(:url, url) do
    case URI.new(url) do
      {:ok, %URI{scheme: scheme, host: host, port: port, userinfo: nil, fragment: nil}}
      when scheme in ["http", "https"] and is_binary(host) and host != "" and port in 1..65_535 ->
        []

      _other ->
        [url: "must be an HTTP(S) URL without credentials or a fragment"]
    end
  end

  @placeholder "%{url}"

  defp validate_link_template(:link_template, template) do
    with true <- occurrences(template) == 1,
         true <-
           valid_substitution?(String.replace(template, @placeholder, "https://example.org")) do
      []
    else
      _invalid ->
        [
          link_template:
            {"must contain %{url} exactly once and be a valid HTTP(S) URL", [url: @placeholder]}
        ]
    end
  end

  defp occurrences(template),
    do: template |> String.split(@placeholder) |> length() |> Kernel.-(1)

  defp valid_substitution?(url) do
    match?(
      {:ok, %URI{scheme: scheme, host: host, userinfo: nil, fragment: nil}}
      when scheme in ["http", "https"] and is_binary(host) and host != "",
      URI.new(url)
    )
  end
end
