defmodule Becerra.Telegram.AdminCommand do
  @moduledoc "Processes one queued Telegram administration command."

  use Oban.Worker,
    queue: :telegram_admin,
    max_attempts: 1,
    unique: [period: :infinity, states: :all, fields: [:worker, :args], keys: [:update_id]]

  alias Becerra.Telegram.{Client, ConversationFlow}

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    case Client.configured() do
      nil -> :ok
      client -> process(client, args)
    end
  end

  @impl Oban.Worker
  def timeout(_job), do: :timer.seconds(55)

  @doc false
  def process(%Client{} = client, args) do
    case ConversationFlow.handle(client, args) do
      :ignore -> :ok
      {kind, text} -> respond(client, args, kind, text)
    end
  end

  defp respond(client, args, kind, text) do
    params = Client.message_params(args["chat_id"], args["thread_id"], text)
    params = if kind == :prompt, do: force_reply(params, args), else: params

    case Client.call(client, "sendMessage", params) do
      {:ok, _result} -> :ok
      error -> error
    end
  end

  defp force_reply(params, %{"message_id" => id}) when is_integer(id) do
    params
    |> Map.put(:reply_markup, %{force_reply: true, selective: true})
    |> Map.put(:reply_parameters, %{message_id: id, allow_sending_without_reply: true})
  end

  defp force_reply(params, _args), do: params
end
