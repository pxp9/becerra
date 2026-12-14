defmodule Becerra.Telegram.ConversationFlowTest do
  use Becerra.DataCase, async: false
  use Oban.Testing, repo: Becerra.Repo

  alias Becerra.Authorization
  alias Becerra.Dispatch
  alias Becerra.Feeds
  alias Becerra.Feeds.Feed
  alias Becerra.Telegram.{AdminCommand, Bot, Conversation, Conversations}
  alias ExGram.Adapter.Test, as: Telegram
  alias ExGram.Cnt
  alias ExGram.Model.{Chat, ForumTopicCreated, Message, Update, User}

  setup do
    start_supervised!(Telegram)
    Telegram.stub(:get_chat_member, %{status: "administrator"})

    {:ok, dispatcher} =
      Dispatch.register_dispatcher(%{owner_telegram_id: 42, forum_chat_id: -1001})

    {:ok, topic} =
      Dispatch.register_topic(dispatcher, %{name: "Releases", telegram_thread_id: 12})

    {:ok, :authorized} = Authorization.authorize(999, 42)
    client = [token: "0:fixture", adapter: Telegram]
    %{dispatcher: dispatcher, topic: topic, client: client}
  end

  test "subscribe retries bad input and routes all entries into the current topic", ctx do
    expect_reply("Send me the URL")
    run_update(ctx.client, forum_update(100, :subscribe))

    expect_reply("valid feed URL")
    run_update(ctx.client, forum_update(101, "not a URL"))
    assert Repo.aggregate(Feed, :count) == 0

    expect_reply("✅ Done!", fn text ->
      assert text =~ "https://example.org/news.atom"
      assert text =~ "Releases"
      refute text =~ "fixture-key"
    end)

    url = "https://example.org/news.atom?key=fixture-key"
    run_update(ctx.client, forum_update(102, url))
    feed = Repo.get_by!(Feed, url: url)
    assert source = Dispatch.get_source(ctx.dispatcher, feed.id)

    assert [%{name: "Releases", telegram_thread_id: 12}] =
             Dispatch.route_topics(source, "Anything")

    assert Repo.aggregate(Conversation, :count) == 0
  end

  test "a Telegram topic creation registers the topic only in a connected forum", ctx do
    message = %Message{
      chat: %Chat{id: -1001, type: "supergroup", is_forum: true},
      message_id: 31,
      forum_topic_created: %ForumTopicCreated{name: "Fly.io"}
    }

    unknown_forum = %{message | chat: %{message.chat | id: -1002}}
    Bot.handle({:message, unknown_forum}, %Cnt{})
    assert Dispatch.get_dispatcher(-1002) == nil

    Bot.handle({:message, message}, %Cnt{})
    assert %{id: topic_id, name: "Fly.io"} = Dispatch.get_topic(ctx.dispatcher, 31)

    Bot.handle({:message, message}, %Cnt{})
    assert %{id: ^topic_id} = Dispatch.get_topic(ctx.dispatcher, 31)
  end

  test "attach lists enabled feeds, asks for a filter, and routes to the current topic", ctx do
    {:ok, feed} = Feeds.create_feed(%{url: "https://example.net/releases.atom"})
    {:ok, source} = Dispatch.enable_feed(ctx.dispatcher, feed)

    expect_reply("Which feed should go to Releases?", fn text ->
      assert text =~ "#{feed.id}. https://example.net/releases.atom"
    end)

    run_update(ctx.client, forum_update(200, :attach))

    expect_reply("What should the entry title contain?")
    run_update(ctx.client, forum_update(201, to_string(feed.id)))

    expect_reply("Routing rule added for Releases")
    run_update(ctx.client, forum_update(202, "Release"))

    assert [%{id: id}] = Dispatch.route_topics(source, "New Release")
    assert id == ctx.topic.id
    assert [%{name: "General"}] = Dispatch.route_topics(source, "A different entry")
  end

  test "link_template guides feed selection, retries invalid input and saves or clears", ctx do
    {:ok, feed} = Feeds.create_feed(%{url: "https://example.org/news.rss?key=fixture-key"})
    {:ok, _source} = Dispatch.enable_feed(ctx.dispatcher, feed)
    template = "https://unwall.app/%{url}"

    expect_reply("Which feed", fn text ->
      assert text =~ "#{feed.id}. https://example.org/news.rss"
      refute text =~ "fixture-key"
    end)

    run_update(ctx.client, forum_update(220, :link_template))
    expect_reply("couldn't find that feed")
    run_update(ctx.client, forum_update(221, "0"))
    expect_reply(template)
    run_update(ctx.client, forum_update(222, to_string(feed.id)))
    expect_reply("exactly once")
    run_update(ctx.client, forum_update(223, "https://unwall.app/"))
    assert is_nil(Dispatch.get_source(ctx.dispatcher, feed.id).link_template)

    expect_reply("Link template saved")
    run_update(ctx.client, forum_update(224, template))
    assert Dispatch.get_source(ctx.dispatcher, feed.id).link_template == template
    assert Repo.aggregate(Conversation, :count) == 0

    expect_reply("Which feed")
    run_update(ctx.client, forum_update(225, :link_template))
    expect_reply("Send clear")
    run_update(ctx.client, forum_update(226, to_string(feed.id)))
    expect_reply("original links")
    run_update(ctx.client, forum_update(227, "clear"))
    assert is_nil(Dispatch.get_source(ctx.dispatcher, feed.id).link_template)
    assert Repo.aggregate(Conversation, :count) == 0
  end

  test "link_template needs a forum with feeds and checks admin rights again before saving",
       ctx do
    expect_reply("inside the forum")
    run_update(ctx.client, private_update(230, :link_template))
    expect_reply("No feeds")
    run_update(ctx.client, forum_update(231, :link_template))
    assert Repo.aggregate(Conversation, :count) == 0

    {:ok, feed} = Feeds.create_feed(%{url: "https://example.org/news.rss"})
    {:ok, _source} = Dispatch.enable_feed(ctx.dispatcher, feed)
    expect_reply("Which feed")
    run_update(ctx.client, forum_update(232, :link_template))
    expect_reply("What link template")
    run_update(ctx.client, forum_update(233, to_string(feed.id)))

    Telegram.stub(:get_chat_member, %{status: "member"})
    expect_reply("Only Telegram group administrators")
    run_update(ctx.client, forum_update(234, "https://unwall.app/%{url}"))
    assert is_nil(Dispatch.get_source(ctx.dispatcher, feed.id).link_template)
    assert Repo.aggregate(Conversation, :count) == 0
  end

  test "bind and new_topic each ask for a name before changing Telegram state", ctx do
    expect_reply("What should I call this topic?")
    run_update(ctx.client, forum_update(250, :bind, 42, 13))
    assert Dispatch.get_topic(ctx.dispatcher, 13) == nil

    expect_reply("This topic is ready")
    run_update(ctx.client, forum_update(251, "Updates", 42, 13))
    assert %{name: "Updates"} = Dispatch.get_topic(ctx.dispatcher, 13)

    expect_reply("What should I name the new topic?")
    run_update(ctx.client, forum_update(252, :new_topic))

    Telegram.stub(:create_forum_topic, %{message_thread_id: 14})

    expect_reply("Topic created: News")
    run_update(ctx.client, forum_update(253, "News"))
    assert %{name: "News"} = Dispatch.get_topic(ctx.dispatcher, 14)
  end

  test "subscribe in DM uses the only owned group without asking for its ID", ctx do
    expect_reply("Send me the URL")

    run_update(ctx.client, private_update(260, :subscribe))

    expect_reply("✅ Done!")
    url = "https://example.org/from-dm.rss"
    run_update(ctx.client, private_update(261, url))

    feed = Repo.get_by!(Feed, url: url)
    assert Dispatch.get_source(ctx.dispatcher, feed.id)
  end

  test "text from a different actor or thread never enters the conversation queue", ctx do
    expect_reply("Send me the URL")
    run_update(ctx.client, forum_update(300, :subscribe))

    submit_update(forum_update(301, "private", 43))
    submit_update(forum_update(302, "other thread", 42, 13))

    refute find_job(301)
    refute find_job(302)

    expect_reply("Cancelled")
    run_update(ctx.client, forum_update(303, :cancel))

    submit_update(forum_update(304, "https://example.org/ignored"))

    refute find_job(304)
  end

  test "queued text is not used as the answer to a replacement or expired prompt", ctx do
    expect_reply("Send me the URL")
    run_update(ctx.client, forum_update(400, :subscribe))
    submit_update(forum_update(401, "https://example.org/old"))
    assert old_job = find_job(401)

    expect_reply("What should I name the new topic?")
    run_update(ctx.client, forum_update(402, :new_topic))
    assert :ok = AdminCommand.process(ctx.client, old_job.args)
    assert %Conversation{step: :new_topic_name} = Conversations.active(old_job.args)

    Repo.update_all(Conversation,
      set: [expires_at: DateTime.add(DateTime.utc_now(:microsecond), -1, :second)]
    )

    submit_update(forum_update(403, "Expired"))
    refute find_job(403)
  end

  defp run_update(client, {_input, update} = event) do
    submit_update(event)
    assert job = find_job(update.update_id)
    assert :ok = AdminCommand.process(client, job.args)
  end

  defp submit_update({input, %Update{message: message} = update}) do
    event =
      if is_atom(input),
        do: {:command, input, %{message | text: ""}},
        else: {:text, input, message}

    Bot.handle(event, %Cnt{update: update})
  end

  defp find_job(id) do
    Enum.find(all_enqueued(worker: AdminCommand), &(&1.args["update_id"] == id))
  end

  defp forum_update(id, input, actor \\ 42, thread \\ 12) do
    {input,
     %Update{
       update_id: id,
       message: %Message{
         message_id: id,
         message_thread_id: thread,
         is_topic_message: true,
         from: %User{id: actor, is_bot: false},
         chat: %Chat{id: -1001, type: "supergroup", is_forum: true},
         text: input_text(input)
       }
     }}
  end

  defp private_update(id, input) do
    {input,
     %Update{
       update_id: id,
       message: %Message{
         message_id: id,
         from: %User{id: 42, is_bot: false},
         chat: %Chat{id: 42, type: "private"},
         text: input_text(input)
       }
     }}
  end

  defp input_text(command) when is_atom(command), do: "/" <> Atom.to_string(command)
  defp input_text(text), do: text

  defp expect_reply(expected, check \\ fn _ -> :ok end) do
    Telegram.expect(:send_message, fn %{text: text} ->
      assert text =~ expected
      check.(text)
      %{message_id: 999}
    end)
  end

  test "rules lists routing rules, and detach removes one by number", ctx do
    {:ok, feed} = Feeds.create_feed(%{url: "https://example.org/rules.rss"})
    {:ok, source} = Dispatch.enable_feed(ctx.dispatcher, feed)

    {:ok, rule} =
      Dispatch.create_rule(source, %{
        topic_id: ctx.topic.id,
        match_kind: :title_contains,
        match_text: "Release"
      })

    expect_reply("Routing rules:", fn text -> assert text =~ "Release" end)

    run_update(ctx.client, forum_update(500, :rules))

    expect_reply("Which routing rule should I delete?")
    run_update(ctx.client, forum_update(501, :detach))

    expect_reply("Deleted routing rule")
    run_update(ctx.client, forum_update(502, to_string(rule.id)))

    assert Dispatch.list_rules(ctx.dispatcher) == []
  end

  test "list_feeds shows only the current forum's feeds and hides URL query strings", ctx do
    expect_reply("No feeds followed")
    run_update(ctx.client, forum_update(505, :list_feeds))

    {:ok, feed} = Feeds.create_feed(%{url: "https://example.org/news.rss?key=fixture-key"})
    {:ok, _source} = Dispatch.enable_feed(ctx.dispatcher, feed)

    {:ok, other_dispatcher} =
      Dispatch.register_dispatcher(%{owner_telegram_id: 42, forum_chat_id: -1002})

    {:ok, other_feed} = Feeds.create_feed(%{url: "https://example.org/other-forum.rss"})
    {:ok, _source} = Dispatch.enable_feed(other_dispatcher, other_feed)

    expect_reply("Feeds followed in this forum:", fn text ->
      assert text =~ "##{feed.id} — https://example.org/news.rss"
      refute text =~ "fixture-key"
      refute text =~ "other-forum.rss"
    end)

    run_update(ctx.client, forum_update(506, :list_feeds))
  end

  test "unsubscribe stops following a feed and removes its rules", ctx do
    {:ok, feed} = Feeds.create_feed(%{url: "https://example.org/gone.rss"})
    {:ok, source} = Dispatch.enable_feed(ctx.dispatcher, feed)
    {:ok, _rule} = Dispatch.create_rule(source, %{topic_id: ctx.topic.id, match_kind: :all})

    expect_reply("Which feed should I stop following?")
    run_update(ctx.client, forum_update(510, :unsubscribe))

    expect_reply("Stopped following feed")
    run_update(ctx.client, forum_update(511, to_string(feed.id)))

    refute Dispatch.get_source(ctx.dispatcher, feed.id)
    assert Dispatch.list_rules(ctx.dispatcher) == []
    refute feed.id in Feeds.pollable_feed_ids()
  end

  test "unsubscribe waits for a valid number", ctx do
    {:ok, feed} = Feeds.create_feed(%{url: "https://example.org/keep.rss"})
    {:ok, _source} = Dispatch.enable_feed(ctx.dispatcher, feed)

    expect_reply("Which feed should I stop following?")
    run_update(ctx.client, forum_update(520, :unsubscribe))

    expect_reply("couldn't find that feed")
    run_update(ctx.client, forum_update(521, "not-a-number"))

    assert Dispatch.get_source(ctx.dispatcher, feed.id)
  end
end
