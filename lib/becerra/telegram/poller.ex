defmodule Becerra.Telegram.Poller do
  @moduledoc "One supervised long poller, active only on the Oban leader."

  use GenServer

  require Logger

  alias Becerra.Telegram.{Client, Inbox}

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @impl GenServer
  def init(nil) do
    send(self(), :poll)
    {:ok, nil}
  end

  @impl GenServer
  def handle_info(:poll, username) do
    if Oban.Peer.leader?() do
      username |> poll_as_leader() |> schedule()
    else
      schedule({:ok, nil, :timer.seconds(5)})
    end
  end

  defp poll_as_leader(nil) do
    case Client.call(Client.configured(), "getMe") do
      {:ok, %{"username" => username}} when is_binary(username) -> {:ok, username, 0}
      result -> {:error, result, nil}
    end
  end

  defp poll_as_leader(username) do
    case poll(Client.configured(), username) do
      :ok -> {:ok, username, 250}
      error -> {:error, error, username}
    end
  end

  def poll(%Client{} = client, username) do
    params = %{timeout: 25, allowed_updates: ["message"]}
    params = if offset = Inbox.offset(), do: Map.put(params, :offset, offset), else: params

    case Client.call(client, "getUpdates", params) do
      {:ok, updates} when is_list(updates) -> Inbox.accept_batch(updates, username)
      {:ok, _unexpected} -> {:error, :telegram_unknown_response}
      error -> error
    end
  end

  defp schedule({:ok, username, delay}) do
    Process.send_after(self(), :poll, delay)
    {:noreply, username}
  end

  defp schedule({:error, {:error, {:telegram_retry_after, seconds}}, username}) do
    schedule({:ok, username, :timer.seconds(min(seconds, 86_400))})
  end

  defp schedule({:error, _reason, username}) do
    Logger.warning("Telegram polling failed; retrying shortly")
    schedule({:ok, username, :timer.seconds(10)})
  end
end
