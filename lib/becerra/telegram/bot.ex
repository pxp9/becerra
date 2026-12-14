defmodule Becerra.Telegram.Bot do
  @moduledoc "Routes ExGram commands and replies to the Telegram administration queue."

  use ExGram.Bot, name: :becerra_bot, setup_commands: true

  require Logger

  alias Becerra.Dispatch
  alias Becerra.Telegram.{AdminCommand, Conversation, Conversations}
  alias ExGram.Cnt
  alias ExGram.Model.{Chat, ForumTopicCreated, LinkPreviewOptions, Message, Update, User}

  command("start", description: "Start the bot")
  command("help", description: "Show available commands")
  command("whoami", description: "Show your Telegram identity and access")
  command("status", description: "Show service status (owner only)")
  command("rules", description: "List routing rules in this forum")
  command("unsubscribe", description: "Stop following a feed")
  command("detach", description: "Remove a routing rule")
  command("register", description: "Register this forum")
  command("bind", description: "Bind the current topic")
  command("new_topic", description: "Create a forum topic")
  command("subscribe", description: "Follow a feed")
  command("list_feeds", description: "List feeds followed in this forum")
  command("link_template", description: "Edit link template for a feed in this forum")
  command("attach", description: "Route a feed to the current topic")
  command("route", description: "Add a routing rule")
  command("groups", description: "List your registered forums")
  command("cancel", description: "Cancel the current prompt")
  command("authorize", description: "Grant bot access (owner only)")
  command("revoke", description: "Revoke bot access (owner only)")
  command("authorized", description: "List authorized users (owner only)")

  middleware(ExGram.Middleware.IgnoreUsername)

  @impl ExGram.Handler
  def handle({:command, command, %Message{text: argument}}, context) when is_atom(command) do
    enqueue(context, Atom.to_string(command), argument)
    context
  end

  def handle({:text, text, %Message{}}, context) do
    enqueue(context, nil, text)
    context
  end

  def handle(
        {:message,
         %Message{
           chat: %Chat{id: chat_id, type: "supergroup", is_forum: true},
           forum_topic_created: %ForumTopicCreated{name: name}
         } = message},
        context
      ) do
    # The creation service message is the root of the new thread.
    thread_id = message.message_thread_id || message.message_id

    with true <- is_integer(thread_id) and thread_id > 1,
         %{} = dispatcher <- Dispatch.get_dispatcher(chat_id) do
      Dispatch.ensure_topic(dispatcher, thread_id, name, rename: true)
    end

    context
  end

  def handle(_update, context), do: context

  def enabled?, do: is_binary(ExGram.Token.fetch())

  def api_options, do: [adapter_opts: [connect_timeout: 5_000, receive_timeout: 8_000]]

  def message_options(thread_id, preview_url \\ nil) do
    preview =
      if preview_url,
        do: %LinkPreviewOptions{url: preview_url},
        else: %LinkPreviewOptions{is_disabled: true}

    if is_integer(thread_id) and thread_id > 1,
      do: [message_thread_id: thread_id, link_preview_options: preview],
      else: [link_preview_options: preview]
  end

  def attach_debug_logger do
    if Application.get_env(:becerra, __MODULE__, [])[:debug] do
      :telemetry.attach_many(
        {__MODULE__, :debug},
        [
          [:ex_gram, :request, :start],
          [:ex_gram, :request, :stop],
          [:ex_gram, :request, :exception]
        ],
        &__MODULE__.log_request/4,
        nil
      )
    end
  end

  # ExGram's raw request debug output includes the token in the URL.
  @doc false
  def log_request([:ex_gram, :request, :start], _, %{method: method}, _) do
    Logger.debug("[ExGram] #{method} started")
  end

  def log_request(
        [:ex_gram, :request, :stop],
        %{duration: duration},
        %{method: method, result: result},
        _
      ) do
    ms = System.convert_time_unit(duration, :native, :millisecond)

    case result do
      {:ok, updates} when method == "getUpdates" and is_list(updates) ->
        Logger.debug("[ExGram] #{method} succeeded in #{ms}ms (#{length(updates)} updates)")

      {:ok, _response} ->
        Logger.debug("[ExGram] #{method} succeeded in #{ms}ms")

      {:error, %ExGram.Error{code: code}} ->
        Logger.warning("[ExGram] #{method} failed in #{ms}ms (#{error_label(code)})")
    end
  end

  def log_request([:ex_gram, :request, :exception], _, %{method: method}, _) do
    Logger.warning("[ExGram] #{method} raised an exception")
  end

  defp error_label(%{reason: reason}) when is_atom(reason), do: reason
  defp error_label(code) when is_integer(code) or is_atom(code), do: code
  defp error_label(_code), do: :transport_error

  defp enqueue(%Cnt{update: %Update{update_id: id, message: %Message{} = message}}, command, text)
       when is_integer(id) and is_binary(text) do
    with %User{id: actor_id, is_bot: false} = user when is_integer(actor_id) and actor_id > 0 <-
           message.from,
         nil <- message.sender_chat,
         true <- is_binary(message.text),
         {:ok, forum?} <- accepted_chat(message.chat, actor_id),
         args <- command_args(message, user, forum?, id, command, String.trim(text)),
         {:ok, args} <- queueable(args) do
      # In sync mode the poller waits for the handler before moving its offset.
      Oban.insert!(AdminCommand.new(args))
      :ok
    else
      _ignored -> :ok
    end
  end

  defp enqueue(_context, _command, _text), do: :ok

  defp accepted_chat(%Chat{id: id, type: "private"}, id), do: {:ok, false}

  defp accepted_chat(%Chat{id: id, type: "supergroup", is_forum: true}, _actor)
       when is_integer(id) and id < 0, do: {:ok, true}

  defp accepted_chat(_chat, _actor), do: :ignore

  defp command_args(message, user, forum?, id, command, argument) do
    %{
      "command" => command,
      "argument" => argument,
      "actor_id" => user.id,
      "chat_id" => message.chat.id,
      "forum" => forum?,
      "thread_id" => if(forum? && message.is_topic_message, do: message.message_thread_id),
      "update_id" => id,
      "message_id" => message.message_id,
      "user" => %{
        "id" => user.id,
        "first_name" => bounded(user.first_name),
        "last_name" => bounded(user.last_name),
        "username" => bounded(user.username),
        "language_code" => bounded(user.language_code)
      },
      "chat" => %{
        "id" => message.chat.id,
        "type" => message.chat.type,
        "title" => if(forum?, do: bounded(message.chat.title))
      }
    }
  end

  defp queueable(%{"command" => nil, "argument" => text, "update_id" => id} = args) do
    with true <- text != "" and byte_size(text) <= 4_096,
         %Conversation{revision: revision} when id > revision <- Conversations.active(args) do
      {:ok, Map.put(args, "conversation_revision", revision)}
    end
  end

  defp queueable(args), do: {:ok, args}

  defp bounded(text) when is_binary(text), do: String.slice(text, 0, 128)
  defp bounded(_text), do: nil
end
