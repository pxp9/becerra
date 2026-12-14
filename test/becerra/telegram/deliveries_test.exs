defmodule Becerra.Telegram.DeliveriesTest do
  use Becerra.DataCase, async: false

  alias Becerra.Dispatch
  alias Becerra.Dispatch.TopicEvent
  alias Becerra.Feeds
  alias Becerra.Feeds.Entry
  alias Becerra.Telegram.{Deliveries, Delivery}
  alias ExGram.Adapter.Test, as: Telegram

  setup do
    start_supervised!(Telegram)

    {:ok, dispatcher} =
      Dispatch.register_dispatcher(%{owner_telegram_id: 42, forum_chat_id: -1001})

    {:ok, feed} = Feeds.create_feed(%{url: "https://example.org/releases.atom"})
    {:ok, source} = Dispatch.enable_feed(dispatcher, feed)

    entry =
      Repo.insert!(%Entry{
        feed_id: feed.id,
        fingerprint: "release-1",
        title: "Release 1",
        url: "https://example.org/releases/1",
        published_at: ~U[2026-01-03 12:00:00.000000Z]
      })

    client = [token: "0:fixture", adapter: Telegram]
    %{source: source, dispatcher: dispatcher, entry: entry, client: client}
  end

  test "sends a forum message at most once and records confirmed delivery time", ctx do
    {:ok, topic} =
      Dispatch.register_topic(ctx.dispatcher, %{name: "Releases", telegram_thread_id: 12})

    event = event!(ctx.entry, topic)
    assert event.id in Deliveries.pending_ids(100)
    assert Deliveries.last_delivered_at(ctx.source) == nil

    Telegram.expect(:send_message, fn %{chat_id: -1001, message_thread_id: 12, text: text} ->
      assert text == "Release 1\n\nhttps://example.org/releases/1\n\n03-01-2026"
      %{message_id: 99}
    end)

    assert :ok = Deliveries.deliver(event.id, ctx.client)
    assert :ok = Deliveries.deliver(event.id, ctx.client)
    delivery = Repo.get_by!(Delivery, topic_event_id: event.id)

    assert %Delivery{state: :delivered, message_id: 99, delivered_at: %DateTime{} = delivered_at} =
             delivery

    assert Deliveries.last_delivered_at(ctx.source) == delivered_at
    refute event.id in Deliveries.pending_ids(100)
    assert :ok = Telegram.verify!()
  end

  test "an edit applies at delivery time only in the forum that made it", ctx do
    {:ok, other} = Dispatch.register_dispatcher(%{owner_telegram_id: 43, forum_chat_id: -1002})
    {:ok, _source} = Dispatch.follow_feed(other, ctx.entry.feed_id)
    first = event!(ctx.entry, Dispatch.get_topic(ctx.dispatcher, nil))
    second = event!(ctx.entry, Dispatch.get_topic(other, nil))

    assert {:ok, _source} =
             Dispatch.update_link_template(
               ctx.dispatcher,
               ctx.entry.feed_id,
               "https://unwall.app/%{url}"
             )

    Telegram.expect(:send_message, fn %{chat_id: -1001, text: text} ->
      assert text =~ "https://unwall.app/https://example.org/releases/1"
      %{message_id: 101}
    end)

    Telegram.expect(:send_message, fn %{chat_id: -1002, text: text} ->
      assert text == "Release 1\n\nhttps://example.org/releases/1\n\n03-01-2026"
      %{message_id: 102}
    end)

    assert :ok = Deliveries.deliver(first.id, ctx.client)
    assert :ok = Deliveries.deliver(second.id, ctx.client)
    assert :ok = Telegram.verify!()
  end

  test "a feed link template rewrites the delivered URL but never the stored entry", ctx do
    {:ok, feed} =
      Feeds.create_feed(%{
        url: "https://nytimes.example/releases.rss",
        link_template: "https://unwall.app/%{url}"
      })

    {:ok, _source} = Dispatch.enable_feed(ctx.dispatcher, feed)

    entry =
      Repo.insert!(%Entry{
        feed_id: feed.id,
        fingerprint: "paywalled-1",
        title: "Paywalled story",
        url: "https://nytimes.example/releases/1"
      })

    event = event!(entry, Dispatch.get_topic(ctx.dispatcher, nil))

    Telegram.expect(:send_message, fn %{text: text} ->
      assert text ==
               "Paywalled story\n\nhttps://unwall.app/https://nytimes.example/releases/1"

      %{message_id: 101}
    end)

    assert :ok = Deliveries.deliver(event.id, ctx.client)

    # The database keeps the canonical URL; only delivery is rewritten.
    assert %Entry{url: "https://nytimes.example/releases/1"} = Repo.get!(Entry, entry.id)
    assert :ok = Telegram.verify!()
  end

  test "a feed without a link template delivers the original URL unchanged", ctx do
    event = event!(ctx.entry, Dispatch.get_topic(ctx.dispatcher, nil))

    Telegram.expect(:send_message, fn %{text: text} ->
      assert text == "Release 1\n\nhttps://example.org/releases/1\n\n03-01-2026"
      %{message_id: 100}
    end)

    assert :ok = Deliveries.deliver(event.id, ctx.client)
    assert :ok = Telegram.verify!()
  end

  test "does not resend an uncertain delivery", ctx do
    event = event!(ctx.entry, Dispatch.get_topic(ctx.dispatcher, nil))
    Telegram.expect(:send_message, {:error, %ExGram.Error{code: :response_status_not_match}})

    assert :ok = Deliveries.deliver(event.id, ctx.client)
    assert :ok = Deliveries.deliver(event.id, ctx.client)

    assert %Delivery{state: :uncertain, delivered_at: nil} =
             Repo.get_by!(Delivery, topic_event_id: event.id)

    assert Deliveries.last_delivered_at(ctx.source) == nil
    refute event.id in Deliveries.pending_ids(100)
    assert :ok = Telegram.verify!()
  end

  test "a rate-limited response can be retried, but a definite rejection cannot", ctx do
    event = event!(ctx.entry, Dispatch.get_topic(ctx.dispatcher, nil))
    error = %ExGram.Error{code: 429, metadata: %{parameters: %{retry_after: 3}}}
    Telegram.expect(:send_message, {:error, error})
    assert {:snooze, 3} = Deliveries.deliver(event.id, ctx.client)
    assert event.id in Deliveries.pending_ids(100)

    Telegram.expect(:send_message, {:error, %ExGram.Error{code: 403}})
    assert :ok = Deliveries.deliver(event.id, ctx.client)
    assert :ok = Deliveries.deliver(event.id, ctx.client)

    assert %Delivery{state: :failed, delivered_at: nil} =
             Repo.get_by!(Delivery, topic_event_id: event.id)

    assert Deliveries.last_delivered_at(ctx.source) == nil
    assert :ok = Telegram.verify!()
  end

  test "a worker interrupted during send becomes uncertain", ctx do
    event = event!(ctx.entry, Dispatch.get_topic(ctx.dispatcher, nil))
    past = DateTime.add(DateTime.utc_now(:microsecond), -180, :second)
    Repo.insert!(%Delivery{topic_event_id: event.id, state: :sending, updated_at: past})

    assert {1, nil} = Deliveries.expire_sends()

    assert %Delivery{state: :uncertain, error_reason: "interrupted_send"} =
             Repo.get_by!(Delivery, topic_event_id: event.id)

    refute event.id in Deliveries.pending_ids(100)
  end

  test "notifies dashboard stats subscribers when a delivery completes", ctx do
    Becerra.Stats.subscribe()
    event = event!(ctx.entry, Dispatch.get_topic(ctx.dispatcher, nil))
    Telegram.expect(:send_message, fn %{text: _text} -> %{message_id: 100} end)

    assert :ok = Deliveries.deliver(event.id, ctx.client)
    assert_receive :stats_changed, 1_000
  end

  defp event!(entry, topic) do
    Repo.insert!(%TopicEvent{entry_id: entry.id, topic_id: topic.id})
  end
end
