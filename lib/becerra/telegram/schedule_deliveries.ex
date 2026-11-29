defmodule Becerra.Telegram.ScheduleDeliveries do
  @moduledoc "Queues persisted topic events when Telegram is configured."

  use Oban.Worker, queue: :telegram_schedules, max_attempts: 3

  alias Becerra.Telegram.{Client, Deliveries, DeliverTopicEvent}

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    if Client.configured() do
      Deliveries.expire_sends()
      Enum.reduce_while(Deliveries.pending_ids(100), :ok, &enqueue/2)
    else
      :ok
    end
  end

  defp enqueue(id, :ok) do
    case Oban.insert(DeliverTopicEvent.new(%{topic_event_id: id})) do
      {:ok, _job} -> {:cont, :ok}
      {:error, error} -> {:halt, {:error, error}}
    end
  end
end
