defmodule Becerra.Telegram.Inbox do
  @moduledoc "Persists recognized bot commands before Telegram updates are acknowledged."

  alias Becerra.Repo
  alias Becerra.Telegram.{AdminCommand, Conversation, Conversations, PollCursor, Update}

  @cursor_id 1

  def offset do
    case Repo.get(PollCursor, @cursor_id) do
      %PollCursor{updated_at: updated_at, last_update_id: id} ->
        # Telegram may choose a new starting ID after a week without any updates.
        if DateTime.diff(DateTime.utc_now(), updated_at, :second) < 6 * 24 * 60 * 60, do: id + 1

      nil ->
        nil
    end
  end

  def accept_batch(updates, bot_username) when is_list(updates) do
    ids = for %{"update_id" => id} <- updates, is_integer(id) and id >= 0, do: id

    case Enum.max(ids, fn -> nil end) do
      nil -> :ok
      newest -> persist_batch(updates, bot_username, newest)
    end
  end

  defp persist_batch(updates, bot_username, newest) do
    result =
      Repo.transact(fn ->
        with :ok <- enqueue_commands(updates, bot_username), do: persist_cursor(newest)
      end)

    case result do
      {:ok, _cursor} -> :ok
      {:error, _reason} -> {:error, :telegram_inbox_persist_failed}
    end
  end

  defp persist_cursor(newest) do
    cursor = %PollCursor{
      id: @cursor_id,
      last_update_id: newest,
      updated_at: DateTime.utc_now(:microsecond)
    }

    Repo.insert(cursor,
      conflict_target: :id,
      on_conflict: {:replace, [:last_update_id, :updated_at]}
    )
  end

  defp enqueue_commands(updates, bot_username) do
    updates
    |> Stream.map(&Update.project(&1, bot_username))
    |> Stream.map(&queueable/1)
    |> Stream.reject(&is_nil/1)
    |> Enum.reduce_while(:ok, fn args, :ok ->
      case Oban.insert(AdminCommand.new(args)) do
        {:ok, _job} -> {:cont, :ok}
        {:error, _reason} -> {:halt, {:error, :telegram_command_enqueue_failed}}
      end
    end)
  end

  # Text is persisted only if a prompt was already active in that actor's chat and topic.
  defp queueable(%{"command" => nil, "update_id" => update_id} = args) do
    case Conversations.active(args) do
      %Conversation{revision: revision} when update_id > revision ->
        Map.put(args, "conversation_revision", revision)

      _expired_or_stale ->
        nil
    end
  end

  defp queueable(args), do: args
end
