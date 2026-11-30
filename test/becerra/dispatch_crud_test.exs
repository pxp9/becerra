defmodule Becerra.DispatchCrudTest do
  use Becerra.DataCase, async: false

  alias Becerra.Dispatch
  alias Becerra.Dispatch.{DispatcherFeed, RoutingRule}
  alias Becerra.Feeds
  alias Becerra.Repo

  setup do
    {:ok, dispatcher} =
      Dispatch.register_dispatcher(%{owner_telegram_id: 42, forum_chat_id: -1001})

    {:ok, topic} =
      Dispatch.register_topic(dispatcher, %{name: "Releases", telegram_thread_id: 12})

    {:ok, feed} = Feeds.create_feed(%{url: "https://example.org/rss"})
    {:ok, source} = Dispatch.enable_feed(dispatcher, feed)
    %{dispatcher: dispatcher, topic: topic, feed: feed, source: source}
  end

  test "removing a feed stops polling it and drops its rules", ctx do
    assert {:ok, _rule} =
             Dispatch.create_rule(ctx.source, %{topic_id: ctx.topic.id, match_kind: :all})

    assert Repo.aggregate(RoutingRule, :count) == 1
    assert ctx.feed.id in Feeds.pollable_feed_ids()

    assert {:ok, :removed} = Dispatch.disable_feed(ctx.dispatcher, ctx.feed.id)
    refute ctx.feed.id in Feeds.pollable_feed_ids()
    assert Repo.aggregate(RoutingRule, :count) == 0
    assert Repo.aggregate(DispatcherFeed, :count) == 0
    assert {:error, :not_found} = Dispatch.disable_feed(ctx.dispatcher, ctx.feed.id)
  end

  test "removing a feed from one dispatcher keeps another dispatcher polling it", ctx do
    {:ok, other} = Dispatch.register_dispatcher(%{owner_telegram_id: 43, forum_chat_id: -1002})
    {:ok, _source} = Dispatch.enable_feed(other, ctx.feed)

    assert {:ok, :removed} = Dispatch.disable_feed(ctx.dispatcher, ctx.feed.id)
    assert ctx.feed.id in Feeds.pollable_feed_ids()
    assert Dispatch.get_source(other, ctx.feed.id)
  end

  test "rules can be updated and deleted, scoped to the dispatcher", ctx do
    {:ok, rule} = Dispatch.create_rule(ctx.source, %{topic_id: ctx.topic.id, match_kind: :all})

    assert {:ok, updated} =
             Dispatch.update_rule(rule, %{
               topic_id: ctx.topic.id,
               match_kind: :title_contains,
               match_text: " Release "
             })

    assert %RoutingRule{match_kind: :title_contains, match_text: "Release"} = updated
    assert [%{id: id}] = Dispatch.route_topics(ctx.source, "New Release")
    assert id == ctx.topic.id
    assert [%{name: "General"}] = Dispatch.route_topics(ctx.source, "Issue closed")

    {:ok, foreign} = Dispatch.register_dispatcher(%{owner_telegram_id: 43, forum_chat_id: -1002})
    assert Dispatch.get_rule(foreign, rule.id) == nil
    assert {:error, :not_found} = Dispatch.delete_rule(foreign, rule.id)

    assert {:ok, :deleted} = Dispatch.delete_rule(ctx.dispatcher, rule.id)
    assert Dispatch.get_rule(ctx.dispatcher, rule.id) == nil
  end

  test "an invalid rule update is rejected", ctx do
    {:ok, rule} = Dispatch.create_rule(ctx.source, %{topic_id: ctx.topic.id, match_kind: :all})

    assert {:error, changeset} =
             Dispatch.update_rule(rule, %{
               topic_id: ctx.topic.id,
               match_kind: :title_contains,
               match_text: "  "
             })

    assert %{match_text: [_]} = errors_on(changeset)
  end

  test "follow_feed rejects unknown feeds", ctx do
    assert {:error, :feed_not_found} = Dispatch.follow_feed(ctx.dispatcher, 0)
  end
end
