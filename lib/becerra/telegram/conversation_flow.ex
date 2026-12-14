defmodule Becerra.Telegram.ConversationFlow do
  @moduledoc "Guides users through bot commands one reply at a time."

  use Gettext, backend: BecerraWeb.Gettext

  alias Becerra.Authorization
  alias Becerra.Dispatch
  alias Becerra.Telegram.{Commands, Conversation, Conversations}
  alias Ecto.Changeset

  @guided ~w(subscribe unsubscribe link_template attach detach route bind new_topic)
  @max_id 9_223_372_036_854_775_807

  @doc """
  /whoami is available to everyone so an unregistered user can learn the ID the
  owner needs; it never changes state.

  Every other command is denied for senders who are neither the configured owner
  nor explicitly authorized.
  State is cleared on denial so revoking someone interrupts their active prompt.
  """
  def handle(client, %{"command" => "whoami"} = args),
    do: {:reply, Commands.execute(client, args)}

  def handle(client, %{"actor_id" => actor} = args) do
    if Authorization.actor_allowed?(actor) do
      handle_authorized(client, args)
    else
      :ok = Conversations.clear(args)
      {:reply, Commands.error_message(:not_authorized)}
    end
  end

  def handle(_client, _args), do: :ignore

  defp handle_authorized(_client, %{"command" => "cancel"} = args) do
    :ok = Conversations.clear(args)
    {:reply, gettext("🛑 Cancelled. Send /help when you'd like to start again.")}
  end

  defp handle_authorized(client, %{"command" => nil, "conversation_revision" => revision} = args) do
    case Conversations.active(args) do
      %Conversation{revision: ^revision} = conversation -> advance(client, args, conversation)
      _stale -> :ignore
    end
  end

  defp handle_authorized(_client, %{"command" => nil}), do: :ignore

  defp handle_authorized(client, %{"command" => command, "argument" => ""} = args)
       when command in @guided do
    :ok = Conversations.clear(args)
    start(client, args, command)
  end

  defp handle_authorized(client, %{"command" => "attach"} = args) do
    handle_authorized(client, Map.put(args, "command", "route"))
  end

  defp handle_authorized(client, args), do: {:reply, Commands.execute(client, args)}

  defp start(client, %{"forum" => false, "actor_id" => actor} = args, "subscribe") do
    case Dispatch.list_owned_dispatchers(actor) do
      [%{forum_chat_id: chat_id}] ->
        start_subscription(client, args, chat_id)

      groups ->
        prompt(args, :subscribe_group, %{}, group_prompt(groups))
    end
  end

  defp start(client, %{"forum" => true, "chat_id" => chat_id} = args, "subscribe") do
    start_subscription(client, args, chat_id)
  end

  defp start(client, %{"forum" => true} = args, "unsubscribe") do
    case authorize(client, args) do
      {:ok, dispatcher} -> unsubscribe_prompt(args, dispatcher)
      {:error, reason} -> {:error, reason}
    end
  end

  defp start(client, %{"forum" => true} = args, "link_template") do
    case authorize(client, args) do
      {:ok, dispatcher} ->
        text = gettext("🔗 Which feed's links should I change? Reply with its number:")
        source_prompt(args, dispatcher, :link_template_feed, text)

      {:error, reason} ->
        error_reply(reason)
    end
  end

  defp start(_client, %{"forum" => false}, command)
       when command in ["unsubscribe", "detach", "link_template"],
       do: {:reply, Commands.error_message(:forum_only)}

  defp start(client, %{"forum" => true} = args, "detach") do
    case authorize(client, args) do
      {:ok, dispatcher} -> detach_prompt(args, dispatcher)
      {:error, reason} -> {:error, reason}
    end
  end

  defp start(client, %{"forum" => true} = args, command) when command in ["attach", "route"] do
    with {:ok, dispatcher} <- authorize(client, args),
         {:ok, topic} <- bound_topic(dispatcher, args["thread_id"]) do
      text =
        gettext("📌 Which feed should go to %{topic}? Reply with its number:", topic: topic.name)

      source_prompt(args, dispatcher, :attach_feed, text)
    else
      {:error, reason} -> error_reply(reason)
    end
  end

  defp start(client, %{"forum" => true, "thread_id" => thread} = args, "bind")
       when is_integer(thread) and thread > 1 do
    start_name(client, args, :bind_name, gettext("🔗 What should I call this topic?"))
  end

  defp start(client, %{"forum" => true} = args, "new_topic") do
    start_name(client, args, :new_topic_name, gettext("🧵 What should I name the new topic?"))
  end

  defp start(_client, _args, "bind"),
    do:
      {:reply,
       gettext("🔗 Open an existing forum topic other than General, then send /bind there.")}

  defp start(_client, _args, _command), do: error_reply(:usage)

  defp start_subscription(client, args, chat_id) do
    case Commands.authorized_dispatcher(client, chat_id, args["actor_id"]) do
      {:ok, _dispatcher} -> prompt(args, :subscribe_url, %{"chat_id" => chat_id}, url_prompt())
      {:error, reason} -> error_reply(reason)
    end
  end

  defp start_name(client, args, step, text) do
    case authorize(client, args) do
      {:ok, _dispatcher} -> prompt(args, step, %{}, text)
      {:error, reason} -> error_reply(reason)
    end
  end

  defp source_prompt(args, dispatcher, step, text) do
    case Dispatch.list_sources(dispatcher, 20) do
      [] ->
        {:reply, gettext("📭 No feeds yet. Send /subscribe to add one first.")}

      sources ->
        feeds =
          Enum.map_join(sources, "\n", &"#{&1.feed_id}. #{Commands.feed_label(&1.feed.url)}")

        prompt(args, step, %{}, text <> "\n\n" <> feeds)
    end
  end

  defp advance(_client, args, %Conversation{step: :unsubscribe_feed}) do
    with {:ok, feed_id} <- parse_number(args["argument"]),
         %{} = dispatcher <- Dispatch.get_dispatcher(args["chat_id"]),
         %{} = _source <- Dispatch.get_source(dispatcher, feed_id),
         {:ok, :removed} <- Dispatch.disable_feed(dispatcher, feed_id) do
      :ok = Conversations.clear(args)

      {:reply,
       gettext("🗑️ Stopped following feed #%{id}. Its routing rules are gone.", id: feed_id)}
    else
      _missing ->
        {:prompt, gettext("📭 I couldn't find that feed here. Reply with a number from the list.")}
    end
  end

  defp advance(_client, args, %Conversation{step: :detach_rule}) do
    with {:ok, rule_id} <- parse_number(args["argument"]),
         %{} = dispatcher <- Dispatch.get_dispatcher(args["chat_id"]),
         {:ok, :deleted} <- Dispatch.delete_rule(dispatcher, rule_id) do
      :ok = Conversations.clear(args)
      {:reply, gettext("🧹 Deleted routing rule #%{id}.", id: rule_id)}
    else
      _missing ->
        {:prompt, gettext("📋 I couldn't find that rule here. Reply with a number from the list.")}
    end
  end

  defp advance(client, args, %Conversation{step: :subscribe_group}) do
    case Integer.parse(args["argument"]) do
      {chat_id, ""} when chat_id < 0 and chat_id >= -@max_id ->
        start_subscription(client, args, chat_id)

      _invalid ->
        {:prompt,
         gettext("👥 That doesn't look like a group ID. Send the negative ID, or /cancel.")}
    end
  end

  defp advance(client, args, %Conversation{step: :subscribe_url, data: %{"chat_id" => chat_id}}) do
    url = args["argument"]
    argument = if args["forum"], do: url, else: "#{chat_id} #{url}"
    retry = gettext("🔗 That doesn't look like a valid feed URL. Try a full HTTP or HTTPS URL.")
    apply_command(client, args, "subscribe", argument, retry)
  end

  defp advance(client, args, %Conversation{step: step})
       when step in [:bind_name, :new_topic_name] do
    command = if step == :bind_name, do: "bind", else: "new_topic"
    retry = gettext("🧵 Try a name between 1 and 128 characters.")
    apply_command(client, args, command, args["argument"], retry)
  end

  defp advance(_client, args, %Conversation{step: step})
       when step in [:attach_feed, :link_template_feed] do
    with {id, ""} when id > 0 and id <= @max_id <- Integer.parse(args["argument"]),
         dispatcher when not is_nil(dispatcher) <- Dispatch.get_dispatcher(args["chat_id"]),
         source when not is_nil(source) <- Dispatch.get_source(dispatcher, id) do
      selected_feed(args, step, id)
    else
      _invalid ->
        {:prompt,
         gettext("📰 I couldn't find that feed in this group. Try a number from the list.")}
    end
  end

  defp advance(client, args, %Conversation{step: :attach_filter, data: %{"feed_id" => id}}) do
    retry = gettext("🔎 Try a word or phrase up to 255 characters, or send * for every entry.")
    apply_command(client, args, "route", "#{id} #{args["argument"]}", retry)
  end

  defp advance(client, args, %Conversation{step: :link_template_value, data: %{"feed_id" => id}}) do
    template = if String.downcase(args["argument"]) == "clear", do: nil, else: args["argument"]

    with {:ok, dispatcher} <- authorize(client, args),
         {:ok, source} <- Dispatch.update_link_template(dispatcher, id, template) do
      :ok = Conversations.clear(args)

      if source.link_template do
        {:reply, gettext("✅ Link template saved for feed #%{id} in this forum.", id: id)}
      else
        {:reply, gettext("✅ Feed #%{id} will send original links in this forum.", id: id)}
      end
    else
      {:error, %Changeset{}} ->
        {:prompt,
         gettext("Try an HTTP(S) URL with %{placeholder} exactly once, or send clear or /cancel.",
           placeholder: "%{url}"
         )}

      {:error, :not_found} ->
        :ok = Conversations.clear(args)

        {:reply,
         gettext("This forum no longer follows that feed. Send /link_template to pick another.")}

      {:error, reason} ->
        :ok = Conversations.clear(args)
        error_reply(reason)
    end
  end

  defp selected_feed(args, :link_template_feed, id) do
    text =
      gettext(
        """
        🔗 What link template should I use for feed #%{id} in this forum?
        Put %{placeholder} where the article URL goes. For example:
        https://unwall.app/%{placeholder}

        Send clear for original links, or /cancel to keep the current setting.
        """,
        id: id,
        placeholder: "%{url}"
      )

    prompt(args, :link_template_value, %{"feed_id" => id}, text)
  end

  defp selected_feed(args, :attach_feed, id) do
    text =
      gettext(
        "🔎 What should the entry title contain? Send a word or phrase, or * for every entry."
      )

    prompt(args, :attach_filter, %{"feed_id" => id}, text)
  end

  defp apply_command(client, args, command, argument, retry) do
    case Commands.result(client, %{args | "command" => command, "argument" => argument}) do
      {:ok, text} ->
        :ok = Conversations.clear(args)
        {:reply, text}

      {:error, %Changeset{}} ->
        {:prompt, retry}

      {:error, :usage} ->
        {:prompt, retry}

      {:error, reason} ->
        :ok = Conversations.clear(args)
        error_reply(reason)
    end
  end

  defp authorize(client, args) do
    Commands.authorized_dispatcher(client, args["chat_id"], args["actor_id"])
  end

  defp bound_topic(dispatcher, thread_id) do
    case Dispatch.get_topic(dispatcher, thread_id) do
      nil -> {:error, :unregistered_source_or_topic}
      topic -> {:ok, topic}
    end
  end

  defp group_prompt(groups) do
    message =
      gettext(
        "👥 Which forum group should get this feed? Send its group ID. Run /register in the group first if needed."
      )

    ids = Enum.map_join(Enum.take(groups, 20), "\n", &to_string(&1.forum_chat_id))
    if ids == "", do: message, else: message <> "\n\n" <> ids
  end

  defp url_prompt, do: gettext("🔗 Send me the URL of the feed you want me to follow.")
  defp error_reply(reason), do: {:reply, Commands.error_message(reason)}

  defp unsubscribe_prompt(args, dispatcher) do
    case Dispatch.list_sources(dispatcher, 20) do
      [] ->
        {:reply, gettext("📭 This group follows no feeds yet.")}

      sources ->
        lines =
          Enum.map(
            sources,
            &"• ##{&1.feed_id} — #{Commands.feed_label(&1.feed.url)}"
          )

        prompt(
          args,
          :unsubscribe_feed,
          %{},
          gettext("🗑️ Which feed should I stop following? Reply with its number:") <>
            "\n\n" <> Enum.join(lines, "\n")
        )
    end
  end

  defp detach_prompt(args, dispatcher) do
    case rules_for_location(dispatcher, args["thread_id"]) do
      [] ->
        {:reply, gettext("📋 No routing rules here. Entries go to General.")}

      rules ->
        topics = Map.new(Dispatch.list_topics(dispatcher), &{&1.id, &1.name})
        lines = Enum.map(rules, &rule_line(&1, topics))

        prompt(
          args,
          :detach_rule,
          %{},
          gettext("🧹 Which routing rule should I delete? Reply with its number:") <>
            "\n\n" <> Enum.join(lines, "\n")
        )
    end
  end

  defp rule_line(rule, topics) do
    filter =
      case rule.match_kind do
        :all -> gettext("all entries")
        :title_contains -> gettext("“%{text}”", text: rule.match_text)
      end

    "• ##{rule.id} — feed #{rule.dispatcher_feed_id} → " <>
      "#{Map.get(topics, rule.topic_id, gettext("topic"))} · #{filter}"
  end

  defp rules_for_location(dispatcher, thread_id) when is_integer(thread_id) and thread_id > 1 do
    case Dispatch.get_topic(dispatcher, thread_id) do
      nil -> Dispatch.list_rules(dispatcher)
      topic -> Enum.filter(Dispatch.list_rules(dispatcher), &(&1.topic_id == topic.id))
    end
  end

  defp rules_for_location(dispatcher, _thread_id), do: Dispatch.list_rules(dispatcher)

  defp parse_number(value) do
    case Integer.parse(to_string(value)) do
      {id, ""} when id > 0 -> {:ok, id}
      _invalid -> {:error, :invalid_number}
    end
  end

  defp prompt(args, step, data, text) do
    :ok = Conversations.save(args, step, data)
    {:prompt, text}
  end
end
