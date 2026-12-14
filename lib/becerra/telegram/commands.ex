defmodule Becerra.Telegram.Commands do
  @moduledoc "Authorizes and applies Telegram administration commands."

  use Gettext, backend: BecerraWeb.Gettext

  alias Becerra.Authorization
  alias Becerra.Dispatch
  alias Becerra.Dispatch.NotificationDispatcher
  alias Becerra.Feeds

  alias ExGram.Model.{
    BotFullInfo,
    ChatFullInfo,
    ChatMemberAdministrator,
    ChatMemberOwner,
    ForumTopic
  }

  @max_id 9_223_372_036_854_775_807
  @feed_list_limit 25

  def execute(client, command) do
    case result(client, command) do
      {:ok, text} -> text
      {:error, reason} -> error_message(reason)
    end
  end

  def result(client, command), do: run(client, command)

  def feed_label(url) do
    %{URI.parse(url) | query: nil, fragment: nil}
    |> URI.to_string()
    |> String.byte_slice(0, 120)
  end

  defp run(client, %{"command" => "rules", "forum" => true} = command) do
    case authorized_dispatcher(client, command["chat_id"], command["actor_id"]) do
      {:ok, dispatcher} -> {:ok, rules_text(dispatcher)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp run(client, %{"command" => "list_feeds", "forum" => true} = command) do
    case authorized_dispatcher(client, command["chat_id"], command["actor_id"]) do
      {:ok, dispatcher} -> {:ok, feeds_text(dispatcher)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp run(_client, %{"command" => name}) when name in ["rules", "list_feeds"],
    do: {:error, :forum_only}

  defp run(_client, %{"command" => "status", "actor_id" => actor}) do
    case require_owner(actor) do
      :ok -> {:ok, status_text(Becerra.Status.summary(), Becerra.Status.failing_feeds(3))}
      {:error, reason} -> {:error, reason}
    end
  end

  defp run(_client, %{"command" => "whoami"} = command) do
    {:ok, whoami_text(command)}
  end

  defp run(_client, %{"command" => name, "actor_id" => actor}) when name in ["start", "help"] do
    {:ok, help_text(Authorization.owner?(actor))}
  end

  defp run(_client, %{"command" => "groups", "forum" => false, "actor_id" => id}) do
    case Dispatch.list_managed_dispatchers(id) do
      [] ->
        {:ok, gettext("👥 No groups yet. Run /register in a forum group to get started.")}

      dispatchers ->
        ids = Enum.map_join(Enum.take(dispatchers, 100), "\n", &to_string(&1.forum_chat_id))
        {:ok, gettext("👥 Forum group IDs:") <> "\n" <> ids}
    end
  end

  defp run(client, %{
         "command" => "register",
         "forum" => true,
         "chat_id" => id,
         "actor_id" => actor,
         "chat" => chat
       }) do
    with :ok <- check_forum(client, id),
         :ok <- check_bot_permissions(client, id),
         :ok <- check_admin(client, id, actor),
         {:ok, _dispatcher} <- ensure_dispatcher(id, actor, chat["title"]) do
      {:ok,
       gettext(
         "✅ Forum registered! Send /subscribe in the topic where you want the feed to post."
       )}
    end
  end

  defp run(client, %{"command" => "bind", "forum" => true, "thread_id" => thread_id} = command)
       when is_integer(thread_id) and thread_id > 1 do
    with {:ok, name} <- topic_name(command["argument"]),
         {:ok, dispatcher} <-
           authorized_dispatcher(client, command["chat_id"], command["actor_id"]),
         {:ok, _topic} <- Dispatch.ensure_topic(dispatcher, thread_id, name, rename: true) do
      {:ok, gettext("🔗 This topic is ready for routing rules. Try /attach here to add a feed.")}
    end
  end

  defp run(client, %{"command" => "new_topic", "forum" => true} = command) do
    with {:ok, name} <- topic_name(command["argument"]),
         {:ok, dispatcher} <-
           authorized_dispatcher(client, command["chat_id"], command["actor_id"]),
         {:ok, thread_id} <- create_forum_topic(client, dispatcher.forum_chat_id, name),
         {:ok, _topic} <- Dispatch.ensure_topic(dispatcher, thread_id, name, rename: true) do
      {:ok,
       gettext("🧵 Topic created: %{name}. Open it and send /subscribe to follow a feed there.",
         name: name
       )}
    end
  end

  defp run(client, %{"command" => "subscribe"} = command) do
    with {:ok, chat_id, url} <- subscription_args(command),
         {:ok, dispatcher} <- authorized_dispatcher(client, chat_id, command["actor_id"]),
         {:ok, feed} <- Feeds.get_or_create_feed(url),
         {:ok, topic} <- subscription_topic(dispatcher, command),
         {:ok, _source} <- Dispatch.subscribe(dispatcher, feed, topic) do
      message =
        gettext(
          "✅ Done! Feed %{id} is enabled. I'll fetch %{feed} now and check it every five minutes.",
          id: feed.id,
          feed: feed_label(feed.url)
        )

      {:ok, message <> "\n\n" <> subscription_destination(topic)}
    end
  end

  defp run(client, %{"command" => "route", "forum" => true} = command) do
    with {:ok, feed_id, filter} <- route_args(command["argument"]),
         {:ok, dispatcher} <-
           authorized_dispatcher(client, command["chat_id"], command["actor_id"]),
         {:ok, source, topic} <- route_target(dispatcher, feed_id, command["thread_id"]),
         {:ok, _rule} <- Dispatch.create_rule(source, rule_attrs(topic.id, filter)) do
      {:ok,
       gettext("📌 Routing rule added for %{topic}. New matching entries will land here.",
         topic: topic.name
       )}
    end
  end

  defp run(_client, %{"command" => "authorize"} = command) do
    with :ok <- require_owner(command["actor_id"]),
         {:ok, target} <- parse_user_id(command["argument"]),
         {:ok, status} <- Authorization.authorize(command["actor_id"], target) do
      {:ok, authorization_message(status, target)}
    end
  end

  defp run(_client, %{"command" => "revoke"} = command) do
    with :ok <- require_owner(command["actor_id"]),
         {:ok, target} <- parse_user_id(command["argument"]),
         {:ok, status} <- Authorization.revoke(command["actor_id"], target) do
      {:ok, revocation_message(status, target)}
    end
  end

  defp run(_client, %{"command" => "authorized", "actor_id" => actor}) do
    with :ok <- require_owner(actor),
         {:ok, user_ids} <- Authorization.list(actor) do
      {:ok, authorized_list(user_ids)}
    end
  end

  defp run(_client, _command), do: {:error, :usage}

  defp help_text(owner?) do
    help =
      gettext("""
      👋 Hi! I'm Becerra. I'll help you follow feeds in your Telegram topics.

      📡 /subscribe — Follow a feed in the current topic
      📰 /list_feeds — List feeds followed in this forum
      🔗 /link_template — Edit link template for a feed
      📌 /attach — Route a feed into this topic
      🧵 /new_topic — Create a topic
      🔗 /bind — Connect an existing topic
      🛠️ /register — Connect this forum group
      👥 /groups — See your groups in DM
      📋 /rules — List routing rules
      🗑️ /unsubscribe — Stop following a feed
      🧹 /detach — Delete a routing rule
      🪪 /whoami — Show your Telegram ID and profile
      ❌ /cancel — Exit the current prompt
      """)

    owner_help =
      gettext("""
      👑 Owner commands
      ✅ /authorize USER_ID — Let a Telegram user administer their own groups
      🚫 /revoke USER_ID — Remove that permission
      📋 /authorized — List authorized users
      📊 /status — Delivery and feed health
      """)

    if owner?, do: help <> "\n" <> owner_help, else: help
  end

  defp feeds_text(dispatcher) do
    case Dispatch.list_sources(dispatcher, @feed_list_limit + 1) do
      [] ->
        gettext("📭 No feeds followed in this forum. Use /subscribe to add one.")

      sources ->
        {shown, remaining} = Enum.split(sources, @feed_list_limit)
        lines = Enum.map(shown, &"• ##{&1.feed_id} — #{feed_label(&1.feed.url)}")
        text = Enum.join([gettext("📰 Feeds followed in this forum:") | lines], "\n")

        if remaining == [] do
          text
        else
          text <>
            "\n\n" <>
            gettext("Showing the first %{limit} feeds. See the dashboard for more.",
              limit: @feed_list_limit
            )
        end
    end
  end

  defp rules_text(dispatcher) do
    rules = Dispatch.list_rules(dispatcher)

    if rules == [] do
      gettext("📋 No routing rules yet — every feed posts to General.")
    else
      topics = Map.new(Dispatch.list_topics(dispatcher), &{&1.id, &1.name})
      lines = Enum.map(rules, &rules_line(&1, topics))

      Enum.join([gettext("📋 Routing rules:") | lines], "\n")
    end
  end

  defp rules_line(rule, topics) do
    filter =
      case rule.match_kind do
        :all -> gettext("all entries")
        :title_contains -> gettext("title contains “%{text}”", text: rule.match_text)
      end

    "• ##{rule.id} — feed #{rule.dispatcher_feed_id} → " <>
      "#{Map.get(topics, rule.topic_id, gettext("unknown topic"))} · #{filter}"
  end

  defp status_text(summary, failing) do
    lines = [
      gettext("📊 Becerra status"),
      gettext("👥 %{n} groups · %{t} topics", n: summary.dispatchers, t: summary.topics),
      gettext("📡 %{n} feeds polled · %{f} failing",
        n: summary.feeds_enabled,
        f: summary.feeds_failing
      ),
      gettext("📬 Telegram — %{p} pending · %{f} failed · %{u} uncertain",
        p: summary.telegram_pending,
        f: summary.telegram_failed,
        u: summary.telegram_uncertain
      ),
      gettext("🔗 Webhooks — %{s} subscriptions · %{p} pending · %{f} failed",
        s: summary.webhook_subscriptions,
        p: summary.webhooks_pending,
        f: summary.webhooks_failed
      )
    ]

    failing_lines =
      Enum.map(failing, fn feed ->
        gettext("⚠️ Feed #%{id}: %{error}",
          id: feed.id,
          error: Becerra.Dashboard.fetch_error_label(feed.error)
        )
      end)

    Enum.join(lines ++ failing_lines, "\n")
  end

  defp whoami_text(command) do
    (identity_lines(command) ++ access_lines(command["actor_id"]))
    |> Enum.reject(&(&1 in [nil, false]))
    |> Enum.join("\n")
  end

  defp identity_lines(command) do
    user = command["user"] || %{}
    chat = command["chat"] || %{}

    [
      gettext("🪪 Your Telegram account"),
      present(gettext("👤 Name: %{name}", name: full_name(user))),
      present(
        user["username"] && gettext("🔗 Username: @%{username}", username: user["username"])
      ),
      gettext("🆔 User ID: %{id}", id: command["actor_id"]),
      gettext("💬 Chat ID: %{id}", id: command["chat_id"]),
      present(chat["type"] && gettext("🏷️ Chat type: %{type}", type: chat["type"])),
      present(chat["title"] && gettext("🧭 Chat title: %{title}", title: chat["title"])),
      present(
        is_integer(command["thread_id"]) &&
          gettext("🧵 Topic ID: %{id}", id: command["thread_id"])
      ),
      present(
        user["language_code"] &&
          gettext("🌐 Language: %{code}", code: user["language_code"])
      )
    ]
  end

  defp access_lines(actor) do
    cond do
      Authorization.owner?(actor) ->
        [gettext("👑 You are the bot owner.")]

      Authorization.actor_allowed?(actor) ->
        [gettext("✅ You are authorized.")]

      true ->
        [gettext("🔒 Not authorized yet. Send this ID to the bot owner to request access.")]
    end
  end

  defp full_name(user) do
    case [user["first_name"], user["last_name"]] |> Enum.reject(&is_nil/1) do
      [] -> nil
      parts -> Enum.join(parts, " ")
    end
  end

  defp present(nil), do: nil
  defp present(false), do: nil
  defp present(line), do: line

  defp require_owner(actor_id) do
    if Authorization.owner?(actor_id), do: :ok, else: {:error, :owner_only}
  end

  defp parse_user_id(argument) do
    with {id, ""} <- Integer.parse(argument),
         true <- id > 0 and id <= @max_id do
      {:ok, id}
    else
      _invalid -> {:error, :usage}
    end
  end

  defp authorization_message(:authorized, id) do
    gettext(
      "✅ Authorized Telegram user %{id}. They can now /register and manage their own groups.",
      id: id
    )
  end

  defp authorization_message(:already_authorized, id) do
    gettext("ℹ️ Telegram user %{id} was already authorized.", id: id)
  end

  defp revocation_message(:revoked, id) do
    gettext("✅ Revoked Telegram user %{id}. Their commands are now denied.", id: id)
  end

  defp revocation_message(:not_authorized, id) do
    gettext("ℹ️ Telegram user %{id} was not authorized.", id: id)
  end

  defp authorized_list([]) do
    gettext("👥 No other authorized users yet. Only you, the bot owner, can administer this bot.")
  end

  defp authorized_list(ids) do
    gettext("👥 Authorized Telegram users:") <> "\n" <> Enum.map_join(ids, "\n", &to_string/1)
  end

  def authorized_dispatcher(client, chat_id, actor) do
    with %NotificationDispatcher{} = dispatcher <- Dispatch.get_dispatcher(chat_id),
         :ok <- check_admin(client, chat_id, actor) do
      {:ok, dispatcher}
    else
      failure -> dispatcher_failure(failure)
    end
  end

  defp check_forum(client, chat_id) do
    case ExGram.get_chat(chat_id, client) do
      {:ok, %ChatFullInfo{type: "supergroup", is_forum: true}} -> :ok
      {:ok, _chat} -> {:error, :not_a_forum}
      error -> error
    end
  end

  defp check_bot_permissions(client, chat_id) do
    with {:ok, %BotFullInfo{id: bot_id}} when is_integer(bot_id) <- ExGram.get_me(client),
         {:ok, %ChatMemberAdministrator{can_manage_topics: true}} <-
           ExGram.get_chat_member(chat_id, bot_id, client) do
      :ok
    else
      failure -> bot_permission_failure(failure)
    end
  end

  defp dispatcher_failure(nil), do: {:error, :unregistered_group}
  defp dispatcher_failure({:error, reason}), do: {:error, reason}

  defp bot_permission_failure({:ok, _member}), do: {:error, :bot_permissions}
  defp bot_permission_failure(error), do: error

  defp check_admin(client, chat_id, actor) do
    case ExGram.get_chat_member(chat_id, actor, client) do
      {:ok, %ChatMemberOwner{}} -> :ok
      {:ok, %ChatMemberAdministrator{}} -> :ok
      {:ok, _member} -> {:error, :not_admin}
      error -> error
    end
  end

  defp create_forum_topic(client, chat_id, name) do
    case ExGram.create_forum_topic(chat_id, name, client) do
      {:ok, %ForumTopic{message_thread_id: id}} when is_integer(id) and id > 1 -> {:ok, id}
      {:ok, _topic} -> {:error, :telegram_unknown_response}
      error -> error
    end
  end

  defp ensure_dispatcher(chat_id, actor, title) do
    case Dispatch.get_dispatcher(chat_id) do
      nil ->
        Dispatch.register_dispatcher(%{
          forum_chat_id: chat_id,
          owner_telegram_id: actor,
          title: title
        })

      dispatcher ->
        sync_dispatcher_title(dispatcher, title)
    end
  end

  # Fills an empty title from Telegram; a dashboard-set name always wins.
  defp sync_dispatcher_title(%{title: title} = dispatcher, _title) when is_binary(title),
    do: {:ok, dispatcher}

  defp sync_dispatcher_title(dispatcher, nil), do: {:ok, dispatcher}

  defp sync_dispatcher_title(dispatcher, title) do
    Dispatch.update_dispatcher(dispatcher, %{title: title})
  end

  defp subscription_topic(dispatcher, %{"forum" => true, "thread_id" => thread_id})
       when is_integer(thread_id) and thread_id > 1 do
    case Dispatch.get_topic(dispatcher, thread_id) do
      nil -> Dispatch.ensure_topic(dispatcher, thread_id, gettext("Topic %{id}", id: thread_id))
      topic -> {:ok, topic}
    end
  end

  defp subscription_topic(_dispatcher, _command), do: {:ok, nil}

  defp subscription_destination(nil),
    do: gettext("📬 Without a routing rule, entries go to General.")

  defp subscription_destination(topic),
    do: gettext("📬 All entries from this feed will go to %{topic}.", topic: topic.name)

  defp route_target(%NotificationDispatcher{} = dispatcher, feed_id, thread_id) do
    with source when not is_nil(source) <- Dispatch.get_source(dispatcher, feed_id),
         topic when not is_nil(topic) <- Dispatch.get_topic(dispatcher, thread_id) do
      {:ok, source, topic}
    else
      nil -> {:error, :unregistered_source_or_topic}
    end
  end

  defp topic_name(name) do
    if String.length(name) in 1..128, do: {:ok, name}, else: {:error, :usage}
  end

  defp subscription_args(%{"forum" => true, "chat_id" => chat_id, "argument" => url})
       when url != "",
       do: {:ok, chat_id, url}

  defp subscription_args(%{"forum" => false, "argument" => argument}) do
    with [chat, url] <- split(argument),
         {chat_id, ""} when chat_id < 0 and chat_id >= -@max_id <- Integer.parse(chat) do
      {:ok, chat_id, url}
    else
      _invalid -> {:error, :usage}
    end
  end

  defp subscription_args(_command), do: {:error, :usage}

  defp route_args(argument) do
    with [raw_id, filter] <- split(argument),
         {id, ""} when id > 0 and id <= @max_id <- Integer.parse(raw_id) do
      {:ok, id, filter}
    else
      _invalid -> {:error, :usage}
    end
  end

  defp split(argument), do: String.split(argument, ~r/\s+/, parts: 2, trim: true)

  defp rule_attrs(topic_id, "*"), do: %{topic_id: topic_id, match_kind: :all}

  defp rule_attrs(topic_id, text),
    do: %{topic_id: topic_id, match_kind: :title_contains, match_text: text}

  def error_message(:usage),
    do: gettext("💡 Try that in a forum group, or send /help to see what works here.")

  def error_message(:not_admin), do: gettext("🔒 Only Telegram group administrators can do that.")

  def error_message(:not_a_forum),
    do: gettext("💬 This chat isn't a forum group. Open a group with topics enabled.")

  def error_message(:bot_permissions) do
    gettext(
      "🛠️ Make me a group administrator and turn on Manage Topics, then try /register again."
    )
  end

  def error_message(:not_authorized) do
    gettext(
      "🔒 You're not authorized to use this bot yet. Send /whoami and share your Telegram user ID with the bot owner."
    )
  end

  def error_message(:owner_only), do: gettext("🔒 Only the bot owner can do that.")

  def error_message(:forum_only),
    do: gettext("💬 Run that inside the forum group, not in a private chat.")

  def error_message(:invalid_webhook_url),
    do: gettext("🔗 That webhook URL must be a full HTTPS URL.")

  def error_message(:owner_is_implicit),
    do: gettext("ℹ️ The bot owner is always authorized; authorization is not needed.")

  def error_message(:unregistered_group),
    do: gettext("🛠️ Run /register in the forum group first, then try again.")

  def error_message(:unregistered_source_or_topic) do
    gettext("📌 Enable the feed first and run /attach inside a bound topic.")
  end

  def error_message(_reason),
    do: gettext("⚠️ I couldn't complete that. Please try the command again.")
end
