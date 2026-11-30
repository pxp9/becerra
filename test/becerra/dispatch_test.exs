defmodule Becerra.DispatchTest do
  use Becerra.DataCase, async: true

  alias Becerra.Dispatch
  alias Becerra.Dispatch.Topic
  alias Becerra.Feeds

  setup do
    {:ok, dispatcher} =
      Dispatch.register_dispatcher(%{owner_telegram_id: 42, forum_chat_id: -1001})

    {:ok, feed} = Feeds.create_feed(%{url: "https://example.org/releases.atom"})
    {:ok, source} = Dispatch.enable_feed(dispatcher, feed)

    %{dispatcher: dispatcher, feed: feed, source: source}
  end

  test "a dispatcher registers its General topic without requiring a rule", %{source: source} do
    assert [%Topic{name: "General", telegram_thread_id: nil}] =
             Dispatch.route_topics(source, "A new entry")
  end

  test "a rule can target General explicitly", %{dispatcher: dispatcher, source: source} do
    [general] = Dispatch.route_topics(source, nil)
    assert {:ok, _rule} = Dispatch.create_rule(source, %{topic_id: general.id, match_kind: :all})
    assert [^general] = Dispatch.route_topics(source, nil)
    assert general.dispatcher_id == dispatcher.id
  end

  test "matching rules route to multiple topics without duplicating a topic", ctx do
    releases = topic!(ctx.dispatcher, "Releases", 12)
    updates = topic!(ctx.dispatcher, "Updates", 13)

    assert {:ok, _rule} =
             Dispatch.create_rule(ctx.source, %{
               topic_id: releases.id,
               match_kind: :title_contains,
               match_text: "Release"
             })

    assert {:ok, _rule} =
             Dispatch.create_rule(ctx.source, %{topic_id: releases.id, match_kind: :all})

    assert {:ok, _rule} =
             Dispatch.create_rule(ctx.source, %{topic_id: updates.id, match_kind: :all})

    assert ctx.source
           |> Dispatch.route_topics("RELEASE v2.0")
           |> Enum.map(& &1.id)
           |> Enum.sort() == [releases.id, updates.id]
  end

  test "General receives only entries that match neither routing rule", ctx do
    releases = topic!(ctx.dispatcher, "Releases", 12)
    updates = topic!(ctx.dispatcher, "Updates", 13)

    assert {:ok, _rule} =
             Dispatch.create_rule(ctx.source, %{
               topic_id: releases.id,
               match_kind: :title_contains,
               match_text: "Release"
             })

    assert {:ok, _rule} =
             Dispatch.create_rule(ctx.source, %{
               topic_id: updates.id,
               match_kind: :title_contains,
               match_text: "updated"
             })

    assert [^releases] =
             Dispatch.route_topics(ctx.source, "beam-bots released v0.34.1 at beam-bots/bb")

    assert [^updates] = Dispatch.route_topics(ctx.source, "Issue UPDATED")
    assert [%Topic{name: "General"}] = Dispatch.route_topics(ctx.source, "Issue closed")
    assert [%Topic{name: "General"}] = Dispatch.route_topics(ctx.source, nil)
  end

  test "rules cannot target a missing topic even through a direct context call", %{source: source} do
    assert {:error, changeset} = Dispatch.create_rule(source, %{topic_id: 0, match_kind: :all})
    assert %{topic_id: ["must be an existing topic in this dispatcher"]} = errors_on(changeset)
  end

  test "a shared feed routes independently and cannot target another dispatcher's topic", ctx do
    {:ok, other} = Dispatch.register_dispatcher(%{owner_telegram_id: 43, forum_chat_id: -1002})
    {:ok, other_source} = Dispatch.enable_feed(other, ctx.feed)
    releases = topic!(other, "Releases", 12)

    assert {:error, changeset} =
             Dispatch.create_rule(ctx.source, %{topic_id: releases.id, match_kind: :all})

    assert %{topic_id: ["must be an existing topic in this dispatcher"]} = errors_on(changeset)

    assert {:ok, _rule} =
             Dispatch.create_rule(other_source, %{topic_id: releases.id, match_kind: :all})

    assert [^releases] = Dispatch.route_topics(other_source, "Release")
    assert [%Topic{name: "General"}] = Dispatch.route_topics(ctx.source, "Release")
  end

  test "a second feed on the dispatcher still defaults to General", ctx do
    releases = topic!(ctx.dispatcher, "Releases", 12)

    assert {:ok, _rule} =
             Dispatch.create_rule(ctx.source, %{topic_id: releases.id, match_kind: :all})

    {:ok, second_feed} = Feeds.create_feed(%{url: "https://example.org/posts.rss"})
    {:ok, second_source} = Dispatch.enable_feed(ctx.dispatcher, second_feed)

    assert [%Topic{name: "General"}] = Dispatch.route_topics(second_source, "Post")
  end

  defp topic!(dispatcher, name, thread_id) do
    {:ok, topic} =
      Dispatch.register_topic(dispatcher, %{name: name, telegram_thread_id: thread_id})

    topic
  end
end
