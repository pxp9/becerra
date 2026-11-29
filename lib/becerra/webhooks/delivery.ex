defmodule Becerra.Webhooks.Delivery do
  @moduledoc "One webhook attempt record, keyed by subscription and topic event."

  use Ecto.Schema

  alias Becerra.Dispatch.TopicEvent
  alias Becerra.Webhooks.Subscription

  schema "webhook_deliveries" do
    belongs_to :subscription, Subscription
    belongs_to :topic_event, TopicEvent
    field :state, Ecto.Enum, values: [:pending, :sending, :delivered, :failed]
    field :attempts, :integer, default: 0
    field :last_status, :integer
    field :last_error, :string
    field :delivered_at, :utc_datetime_usec

    timestamps(type: :utc_datetime_usec)
  end
end
