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

  alias Becerra.Telegram.{Bot, Deliveries}

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"topic_event_id" => id}}) do
    if Bot.enabled?(), do: Deliveries.deliver(id, Bot.api_options()), else: :ok
  end

  @impl Oban.Worker
  def timeout(_job), do: :timer.seconds(25)
end
