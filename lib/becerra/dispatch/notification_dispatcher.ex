defmodule Becerra.Dispatch.NotificationDispatcher do
  @moduledoc "A Telegram user-owned dispatcher backed by a single forum supergroup."

  use Ecto.Schema
  import Ecto.Changeset

  schema "notification_dispatchers" do
    field :owner_telegram_id, :integer
    field :forum_chat_id, :integer
    has_many :topics, Becerra.Dispatch.Topic, foreign_key: :dispatcher_id

    timestamps(type: :utc_datetime)
  end

  def changeset(dispatcher, attrs) do
    dispatcher
    |> cast(attrs, [:owner_telegram_id, :forum_chat_id])
    |> validate_required([:owner_telegram_id, :forum_chat_id])
    |> validate_number(:owner_telegram_id, greater_than: 0)
    |> validate_number(:forum_chat_id, less_than: 0)
    |> unique_constraint(:forum_chat_id)
  end
end
