defmodule Becerra.Dispatch.TopicEvent do
  @moduledoc "A persisted notification routed to a topic, independent of delivery attempts."

  use Ecto.Schema

  alias Becerra.Dispatch.Topic
  alias Becerra.Feeds.Entry

  schema "topic_events" do
    belongs_to :entry, Entry
    belongs_to :topic, Topic
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
