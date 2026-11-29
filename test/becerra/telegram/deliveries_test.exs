defmodule Becerra.Telegram.DeliveriesTest do
  use Becerra.DataCase, async: false

  alias Becerra.Dispatch
  alias Becerra.Dispatch.TopicEvent
  alias Becerra.Feeds
  alias Becerra.Feeds.Entry
  alias Becerra.Telegram.{Client, Deliveries, Delivery}

  setup do
    {:ok, dispatcher} =
      Dispatch.register_dispatcher(%{owner_telegram_id: 42, forum_chat_id: -1001})

    {:ok, feed} = Feeds.create_feed(%{url: "https://example.org/releases.atom"})
    {:ok, source} = Dispatch.enable_feed(dispatcher, feed)

    entry =
      Repo.insert!(%Entry{
        feed_id: feed.id,
        fingerprint: "release-1",
        title: "Release 1",
        url: "https://example.org/releases/1"
      })

    client = %Client{token: "0:fixture", req_options: [plug: {Req.Test, Client}]}
    %{source: source, dispatcher: dispatcher, entry: entry, client: client}
  end

  test "sends a forum message at most once and records confirmed delivery time", ctx do
    {:ok, topic} =
      Dispatch.register_topic(ctx.dispatcher, %{name: "Releases", telegram_thread_id: 12})

    event = event!(ctx.entry, topic)
    assert event.id in Deliveries.pending_ids(100)
    assert Deliveries.last_delivered_at(ctx.source) == nil

    expect_send(200, %{"ok" => true, "result" => %{"message_id" => 99}}, fn params ->
      assert params["chat_id"] == -1001
      assert params["message_thread_id"] == 12
      assert params["text"] == "Release 1\n\nhttps://example.org/releases/1"
      assert params["link_preview_options"] == %{"url" => "https://example.org/releases/1"}
      refute Map.has_key?(params, "parse_mode")
    end)

    assert :ok = Deliveries.deliver(event.id, ctx.client)
    assert :ok = Deliveries.deliver(event.id, ctx.client)
    delivery = Repo.get_by!(Delivery, topic_event_id: event.id)

    assert %Delivery{state: :delivered, message_id: 99, delivered_at: %DateTime{} = delivered_at} =
             delivery

    assert Deliveries.last_delivered_at(ctx.source) == delivered_at
    refute event.id in Deliveries.pending_ids(100)
  end

  test "does not preview links in titles when the entry has no item URL", ctx do
    entry = ctx.entry |> change(title: "See https://other.example", url: nil) |> Repo.update!()
    event = event!(entry, Dispatch.get_topic(ctx.dispatcher, nil))

    expect_send(200, %{"ok" => true, "result" => %{"message_id" => 99}}, fn params ->
      assert params["text"] == "See https://other.example"
      assert params["link_preview_options"] == %{"is_disabled" => true}
    end)

    assert :ok = Deliveries.deliver(event.id, ctx.client)
  end

  test "omits the thread ID for General and does not resend an uncertain delivery", ctx do
    event = event!(ctx.entry, Dispatch.get_topic(ctx.dispatcher, nil))

    expect_send(502, %{"ok" => false}, fn params ->
      assert params["chat_id"] == -1001
      refute Map.has_key?(params, "message_thread_id")
    end)

    assert :ok = Deliveries.deliver(event.id, ctx.client)
    assert :ok = Deliveries.deliver(event.id, ctx.client)

    assert %Delivery{state: :uncertain, delivered_at: nil} =
             Repo.get_by!(Delivery, topic_event_id: event.id)

    assert Deliveries.last_delivered_at(ctx.source) == nil
    refute event.id in Deliveries.pending_ids(100)
  end

  test "a rate-limited response can be retried, but a definite rejection cannot", ctx do
    event = event!(ctx.entry, Dispatch.get_topic(ctx.dispatcher, nil))
    expect_send(429, %{"ok" => false, "parameters" => %{"retry_after" => 3}}, fn _ -> :ok end)
    assert {:snooze, 3} = Deliveries.deliver(event.id, ctx.client)
    assert event.id in Deliveries.pending_ids(100)

    expect_send(403, %{"ok" => false}, fn _ -> :ok end)
    assert :ok = Deliveries.deliver(event.id, ctx.client)
    assert :ok = Deliveries.deliver(event.id, ctx.client)

    assert %Delivery{state: :failed, delivered_at: nil} =
             Repo.get_by!(Delivery, topic_event_id: event.id)

    assert Deliveries.last_delivered_at(ctx.source) == nil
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

  defp event!(entry, topic) do
    Repo.insert!(%TopicEvent{entry_id: entry.id, topic_id: topic.id})
  end

  defp expect_send(status, response, check) do
    Req.Test.expect(Client, fn conn ->
      assert String.ends_with?(conn.request_path, "/sendMessage")
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      check.(Jason.decode!(body))
      conn |> Plug.Conn.put_status(status) |> Req.Test.json(response)
    end)
  end
end
