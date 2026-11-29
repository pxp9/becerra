defmodule Becerra.Telegram.Delivery do
  @moduledoc "The Telegram delivery state for one topic event."

  use Ecto.Schema

  alias Becerra.Dispatch.TopicEvent

  schema "telegram_deliveries" do
    belongs_to :topic_event, TopicEvent
    field :state, Ecto.Enum, values: [:pending, :sending, :delivered, :failed, :uncertain]
    field :message_id, :integer
    field :error_reason, :string
    field :delivered_at, :utc_datetime_usec
    timestamps(type: :utc_datetime_usec)
  end
end
