defmodule Becerra.Dispatch.NotificationDispatcher do
  @moduledoc "A Telegram user-owned dispatcher backed by a single forum supergroup."

  use Ecto.Schema
  import Ecto.Changeset

  schema "notification_dispatchers" do
    field :owner_telegram_id, :integer
    field :forum_chat_id, :integer
    field :title, :string
    field :invite_url, :string
    has_many :topics, Becerra.Dispatch.Topic, foreign_key: :dispatcher_id

    timestamps(type: :utc_datetime)
  end

  def changeset(dispatcher, attrs) do
    dispatcher
    |> cast(attrs, [:owner_telegram_id, :forum_chat_id, :title, :invite_url])
    |> update_change(:title, &trim_to_nil/1)
    |> update_change(:invite_url, &trim_to_nil/1)
    |> validate_required([:owner_telegram_id, :forum_chat_id])
    |> validate_number(:owner_telegram_id, greater_than: 0)
    |> validate_number(:forum_chat_id, less_than: 0)
    |> validate_length(:title, max: 128)
    |> validate_change(:invite_url, &validate_invite_url/2)
    |> unique_constraint(:forum_chat_id)
  end

  defp trim_to_nil(text) when is_binary(text) do
    case String.trim(text) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp trim_to_nil(other), do: other

  defp validate_invite_url(:invite_url, url) do
    case URI.new(url) do
      {:ok, %URI{scheme: scheme, host: host, userinfo: nil, fragment: nil}}
      when scheme in ["http", "https"] and is_binary(host) and host != "" ->
        []

      _other ->
        [invite_url: "must be an HTTP(S) URL without credentials or a fragment"]
    end
  end
end
