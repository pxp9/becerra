defmodule Becerra.Telegram.DeliverTopicEvent do
  @moduledoc "Sends one topic event to Telegram."

  use Oban.Worker,
    queue: :telegram_deliveries,
    max_attempts: 3,
    unique: [
      period: :infinity,
      states: :incomplete,
      fields: [:worker, :args],
      keys: [:topic_event_id]
    ]

  alias Becerra.Telegram.{Client, Deliveries}

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"topic_event_id" => id}}) do
    case Client.configured() do
      nil -> :ok
      client -> Deliveries.deliver(id, client)
    end
  end

  @impl Oban.Worker
  def timeout(_job), do: :timer.seconds(25)
end
