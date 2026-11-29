defmodule Becerra.Telegram.Update do
  @moduledoc "Projects supported bot commands and candidate text replies."

  @commands ~w(start help whoami status rules unsubscribe detach register bind new_topic subscribe attach route groups cancel authorize revoke authorized)

  def project(%{"update_id" => id, "message" => message}, bot_username)
      when is_integer(id) and id >= 0 and is_map(message) do
    with %{"id" => actor_id, "is_bot" => false} when is_integer(actor_id) and actor_id > 0 <-
           message["from"],
         nil <- message["sender_chat"],
         {:ok, chat_id, forum?} <- chat(message["chat"], actor_id),
         {:ok, name, argument} <- parse(message["text"], bot_username) do
      %{
        "command" => name,
        "argument" => argument,
        "actor_id" => actor_id,
        "chat_id" => chat_id,
        "forum" => forum?,
        "thread_id" =>
          if(forum? && message["is_topic_message"], do: message["message_thread_id"]),
        "update_id" => id,
        "message_id" => message["message_id"],
        "user" => profile(message["from"]),
        "chat" => chat_profile(message["chat"])
      }
    else
      _ignored -> nil
    end
  end

  def project(_update, _bot_username), do: nil

  defp profile(%{"id" => id} = user) do
    %{
      "id" => id,
      "first_name" => bounded(user["first_name"]),
      "last_name" => bounded(user["last_name"]),
      "username" => bounded(user["username"]),
      "language_code" => bounded(user["language_code"])
    }
  end

  defp chat_profile(%{"id" => id, "type" => "private"}) do
    %{"id" => id, "type" => "private", "title" => nil}
  end

  defp chat_profile(%{"id" => id, "type" => type} = chat) do
    %{"id" => id, "type" => type, "title" => bounded(chat["title"])}
  end

  defp bounded(value) when is_binary(value), do: String.slice(value, 0, 128)
  defp bounded(_value), do: nil

  defp chat(%{"id" => actor_id, "type" => "private"}, actor_id), do: {:ok, actor_id, false}

  defp chat(%{"id" => id, "type" => "supergroup", "is_forum" => true}, _actor)
       when is_integer(id) and id < 0, do: {:ok, id, true}

  defp chat(_chat, _actor), do: :error

  defp parse("/" <> message, bot_username) do
    [header | rest] = String.split(message, ~r/\s+/, parts: 2)
    argument = String.trim(List.first(rest) || "")

    case String.split(header, "@", parts: 2) do
      [name] when name in @commands ->
        {:ok, name, argument}

      [name, recipient] when name in @commands ->
        if String.downcase(recipient) == String.downcase(bot_username),
          do: {:ok, name, argument},
          else: :error

      _unknown ->
        :error
    end
  end

  defp parse(text, _bot_username) when is_binary(text) and byte_size(text) <= 4_096 do
    case String.trim(text) do
      "" -> :error
      text -> {:ok, nil, text}
    end
  end

  defp parse(_text, _bot_username), do: :error
end
