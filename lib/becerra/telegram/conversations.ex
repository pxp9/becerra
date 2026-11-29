defmodule Becerra.Telegram.Conversations do
  @moduledoc "Stores short-lived Telegram prompts, scoped by actor, chat, and forum topic."

  import Ecto.Query

  alias Becerra.Repo
  alias Becerra.Telegram.Conversation

  @ttl_seconds 10 * 60

  def active(args) do
    args
    |> matching()
    |> where([c], c.expires_at > ^DateTime.utc_now(:microsecond))
    |> Repo.one()
  end

  def save(args, step, data \\ %{}) do
    {actor_id, chat_id, thread_id} = scope(args)
    now = DateTime.utc_now(:microsecond)

    Repo.delete_all(from c in Conversation, where: c.expires_at <= ^now)

    row = %Conversation{
      actor_id: actor_id,
      chat_id: chat_id,
      thread_id: thread_id,
      step: step,
      revision: args["update_id"],
      data: data,
      expires_at: DateTime.add(now, @ttl_seconds, :second)
    }

    Repo.insert!(row,
      conflict_target: [:actor_id, :chat_id, :thread_id],
      on_conflict: {:replace, [:step, :revision, :data, :expires_at]}
    )

    :ok
  end

  def clear(args) do
    {_count, _} = args |> matching() |> Repo.delete_all()
    :ok
  end

  defp matching(args) do
    {actor_id, chat_id, thread_id} = scope(args)

    from c in Conversation,
      where: c.actor_id == ^actor_id and c.chat_id == ^chat_id and c.thread_id == ^thread_id
  end

  defp scope(args) do
    thread_id = args["thread_id"]
    thread_id = if is_integer(thread_id) and thread_id > 1, do: thread_id, else: 0
    {args["actor_id"], args["chat_id"], thread_id}
  end
end
