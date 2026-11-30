defmodule Becerra.Telegram.AdminCommand do
  @moduledoc "Processes one queued Telegram administration command."

  use Oban.Worker,
    queue: :telegram_admin,
    max_attempts: 1,
    unique: [period: :infinity, states: :all, fields: [:worker, :args], keys: [:update_id]]

  alias Becerra.Telegram.{Bot, ConversationFlow}
  alias ExGram.Model.{ForceReply, ReplyParameters}

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    if Bot.enabled?(), do: process(Bot.api_options(), args), else: :ok
  end

  @impl Oban.Worker
  def timeout(_job), do: :timer.seconds(55)

  @doc false
  def process(client, args) do
    case ConversationFlow.handle(client, args) do
      :ignore -> :ok
      {kind, text} -> respond(client, args, kind, text)
    end
  end

  defp respond(client, args, kind, text) do
    opts = client ++ Bot.message_options(args["thread_id"])
    opts = if kind == :prompt, do: force_reply(opts, args), else: opts

    case ExGram.send_message(args["chat_id"], text, opts) do
      {:ok, _message} -> :ok
      {:error, %ExGram.Error{}} -> {:error, :telegram_send_failed}
    end
  end

  defp force_reply(opts, %{"message_id" => id}) when is_integer(id) do
    opts ++
      [
        reply_markup: %ForceReply{force_reply: true, selective: true},
        reply_parameters: %ReplyParameters{message_id: id, allow_sending_without_reply: true}
      ]
  end

  defp force_reply(opts, _args), do: opts
end
