defmodule Becerra.Telegram.ConversationFlowTest do
  use Becerra.DataCase, async: false
  use Oban.Testing, repo: Becerra.Repo

  alias Becerra.Authorization
  alias Becerra.Dispatch
  alias Becerra.Feeds
  alias Becerra.Feeds.Feed
  alias Becerra.Telegram.{AdminCommand, Client, Conversation, Conversations, Inbox}

  setup do
    {:ok, dispatcher} =
      Dispatch.register_dispatcher(%{owner_telegram_id: 42, forum_chat_id: -1001})

    {:ok, topic} =
      Dispatch.register_topic(dispatcher, %{name: "Releases", telegram_thread_id: 12})

    {:ok, :authorized} = Authorization.authorize(999, 42)
    client = %Client{token: "0:fixture", req_options: [plug: {Req.Test, Client}]}
    %{dispatcher: dispatcher, topic: topic, client: client}
  end

  test "subscribe prompts for the URL, retries bad input, then enables the feed", ctx do
    expect_admin()
    expect_message("Send me the URL", &assert_prompt(&1, 100, 12))
    run_update(ctx.client, forum_update(100, "/subscribe"))

    expect_admin()
    expect_message("valid feed URL", &assert_prompt(&1, 101, 12))
    run_update(ctx.client, forum_update(101, "not a URL"))
    assert Repo.aggregate(Feed, :count) == 0

    expect_admin()

    expect_message("✅ Done!", fn params ->
      assert params["text"] =~ "https://example.org/news.atom"
      refute params["text"] =~ "fixture-key"
      assert params["link_preview_options"] == %{"is_disabled" => true}
      refute Map.has_key?(params, "reply_markup")
    end)

    url = "https://example.org/news.atom?key=fixture-key"
    run_update(ctx.client, forum_update(102, url))
    feed = Repo.get_by!(Feed, url: url)
    assert source = Dispatch.get_source(ctx.dispatcher, feed.id)
    assert [%{name: "General"}] = Dispatch.route_topics(source, "Anything")
    assert Repo.aggregate(Conversation, :count) == 0
  end

  test "attach lists enabled feeds, asks for a filter, and routes to the current topic", ctx do
    {:ok, feed} = Feeds.create_feed(%{url: "https://example.net/releases.atom"})
    {:ok, source} = Dispatch.enable_feed(ctx.dispatcher, feed)

    expect_admin()

    expect_message("Which feed should go to Releases?", fn params ->
      assert params["text"] =~ "#{feed.id}. https://example.net/releases.atom"
      assert_prompt(params, 200, 12)
    end)

    run_update(ctx.client, forum_update(200, "/attach"))

    expect_message("What should the entry title contain?", &assert_prompt(&1, 201, 12))
    run_update(ctx.client, forum_update(201, to_string(feed.id)))

    expect_admin()
    expect_message("Routing rule added for Releases", fn _ -> :ok end)
    run_update(ctx.client, forum_update(202, "Release"))

    assert [%{id: id}] = Dispatch.route_topics(source, "New Release")
    assert id == ctx.topic.id
    assert [] == Dispatch.route_topics(source, "A different entry")
  end

  test "bind and new_topic each ask for a name before changing Telegram state", ctx do
    expect_admin()
    expect_message("What should I call this topic?", &assert_prompt(&1, 250, 13))
    run_update(ctx.client, forum_update(250, "/bind", 42, 13))
    assert Dispatch.get_topic(ctx.dispatcher, 13) == nil

    expect_admin()
    expect_message("This topic is ready", fn _ -> :ok end)
    run_update(ctx.client, forum_update(251, "Updates", 42, 13))
    assert %{name: "Updates"} = Dispatch.get_topic(ctx.dispatcher, 13)

    expect_admin()
    expect_message("What should I name the new topic?", &assert_prompt(&1, 252, 12))
    run_update(ctx.client, forum_update(252, "/new_topic"))

    expect_admin()

    Req.Test.expect(Client, fn conn ->
      assert String.ends_with?(conn.request_path, "/createForumTopic")
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert Jason.decode!(body) == %{"chat_id" => -1001, "name" => "News"}
      Req.Test.json(conn, %{"ok" => true, "result" => %{"message_thread_id" => 14}})
    end)

    expect_message("Topic created: News", fn _ -> :ok end)
    run_update(ctx.client, forum_update(253, "News"))
    assert %{name: "News"} = Dispatch.get_topic(ctx.dispatcher, 14)
  end

  test "subscribe in DM uses the only owned group without asking for its ID", ctx do
    expect_admin()

    expect_message("Send me the URL", fn params ->
      assert params["chat_id"] == 42
      refute Map.has_key?(params, "message_thread_id")
    end)

    run_update(ctx.client, private_update(260, "/subscribe"))

    expect_admin()
    expect_message("✅ Done!", fn params -> assert params["chat_id"] == 42 end)
    url = "https://example.org/from-dm.rss"
    run_update(ctx.client, private_update(261, url))

    feed = Repo.get_by!(Feed, url: url)
    assert Dispatch.get_source(ctx.dispatcher, feed.id)
  end

  test "text from a different actor or thread never enters the conversation queue", ctx do
    expect_admin()
    expect_message("Send me the URL", fn _ -> :ok end)
    run_update(ctx.client, forum_update(300, "/subscribe"))

    assert :ok =
             Inbox.accept_batch(
               [forum_update(301, "private", 43), forum_update(302, "other thread", 42, 13)],
               "becerra_bot"
             )

    refute find_job(301)
    refute find_job(302)

    expect_message("Cancelled", fn _ -> :ok end)
    run_update(ctx.client, forum_update(303, "/cancel"))

    assert :ok =
             Inbox.accept_batch([forum_update(304, "https://example.org/ignored")], "becerra_bot")

    refute find_job(304)
  end

  test "queued text is not used as the answer to a replacement or expired prompt", ctx do
    expect_admin()
    expect_message("Send me the URL", fn _ -> :ok end)
    run_update(ctx.client, forum_update(400, "/subscribe"))
    assert :ok = Inbox.accept_batch([forum_update(401, "https://example.org/old")], "becerra_bot")
    assert old_job = find_job(401)

    expect_admin()
    expect_message("What should I name the new topic?", fn _ -> :ok end)
    run_update(ctx.client, forum_update(402, "/new_topic"))
    assert :ok = AdminCommand.process(ctx.client, old_job.args)
    assert %Conversation{step: :new_topic_name} = Conversations.active(old_job.args)

    Repo.update_all(Conversation,
      set: [expires_at: DateTime.add(DateTime.utc_now(:microsecond), -1, :second)]
    )

    assert :ok = Inbox.accept_batch([forum_update(403, "Expired")], "becerra_bot")
    refute find_job(403)
  end

  defp run_update(client, update) do
    assert :ok = Inbox.accept_batch([update], "becerra_bot")
    assert job = find_job(update["update_id"])
    assert :ok = AdminCommand.process(client, job.args)
  end

  defp find_job(id) do
    Enum.find(all_enqueued(worker: AdminCommand), &(&1.args["update_id"] == id))
  end

  defp forum_update(id, text, actor \\ 42, thread \\ 12) do
    %{
      "update_id" => id,
      "message" => %{
        "message_id" => id,
        "message_thread_id" => thread,
        "is_topic_message" => true,
        "from" => %{"id" => actor, "is_bot" => false},
        "chat" => %{"id" => -1001, "type" => "supergroup", "is_forum" => true},
        "text" => text
      }
    }
  end

  defp private_update(id, text) do
    %{
      "update_id" => id,
      "message" => %{
        "message_id" => id,
        "from" => %{"id" => 42, "is_bot" => false},
        "chat" => %{"id" => 42, "type" => "private"},
        "text" => text
      }
    }
  end

  defp assert_prompt(params, id, thread) do
    assert params["reply_markup"] == %{"force_reply" => true, "selective" => true}
    assert params["reply_parameters"]["message_id"] == id
    assert params["message_thread_id"] == thread
  end

  defp expect_admin do
    Req.Test.expect(Client, fn conn ->
      assert String.ends_with?(conn.request_path, "/getChatMember")
      Req.Test.json(conn, %{"ok" => true, "result" => %{"status" => "administrator"}})
    end)
  end

  defp expect_message(expected, check) do
    Req.Test.expect(Client, fn conn ->
      assert String.ends_with?(conn.request_path, "/sendMessage")
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      params = Jason.decode!(body)
      assert params["text"] =~ expected
      check.(params)
      Req.Test.json(conn, %{"ok" => true, "result" => %{"message_id" => 999}})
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

    expect_admin()

    expect_message("Routing rules:", fn params ->
      refute Map.has_key?(params, "reply_markup")
      assert params["text"] =~ "Release"
    end)

    run_update(ctx.client, forum_update(500, "/rules"))

    expect_admin()
    expect_message("Which routing rule should I delete?", &assert_prompt(&1, 501, 12))
    run_update(ctx.client, forum_update(501, "/detach"))

    expect_message("Deleted routing rule", fn _ -> :ok end)
    run_update(ctx.client, forum_update(502, to_string(rule.id)))

    assert Dispatch.list_rules(ctx.dispatcher) == []
  end

  test "unsubscribe stops following a feed and removes its rules", ctx do
    {:ok, feed} = Feeds.create_feed(%{url: "https://example.org/gone.rss"})
    {:ok, source} = Dispatch.enable_feed(ctx.dispatcher, feed)
    {:ok, _rule} = Dispatch.create_rule(source, %{topic_id: ctx.topic.id, match_kind: :all})

    expect_admin()
    expect_message("Which feed should I stop following?", &assert_prompt(&1, 510, 12))
    run_update(ctx.client, forum_update(510, "/unsubscribe"))

    expect_message("Stopped following feed", fn _ -> :ok end)
    run_update(ctx.client, forum_update(511, to_string(feed.id)))

    refute Dispatch.get_source(ctx.dispatcher, feed.id)
    assert Dispatch.list_rules(ctx.dispatcher) == []
    refute feed.id in Feeds.pollable_feed_ids()
  end

  test "unsubscribe waits for a valid number", ctx do
    {:ok, feed} = Feeds.create_feed(%{url: "https://example.org/keep.rss"})
    {:ok, _source} = Dispatch.enable_feed(ctx.dispatcher, feed)

    expect_admin()
    expect_message("Which feed should I stop following?", &assert_prompt(&1, 520, 12))
    run_update(ctx.client, forum_update(520, "/unsubscribe"))

    expect_message("couldn't find that feed", &assert_prompt(&1, 521, 12))
    run_update(ctx.client, forum_update(521, "not-a-number"))

    assert Dispatch.get_source(ctx.dispatcher, feed.id)
  end
end
