defmodule Becerra.Feeds.SchedulePolls do
  @moduledoc "Periodically enqueues one fetch job for each enabled shared feed."

  use Oban.Worker, queue: :feed_schedules, max_attempts: 3

  alias Becerra.Feeds
  alias Becerra.Feeds.PollFeed

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    Enum.reduce_while(Feeds.poll_schedule(), :ok, &enqueue/2)
  end

  defp enqueue({id, scheduled_at}, :ok) do
    case Oban.insert(PollFeed.new(%{feed_id: id}, scheduled_at: scheduled_at)) do
      {:ok, _job} -> {:cont, :ok}
      {:error, reason} -> {:halt, {:error, reason}}
    end
  end
end
