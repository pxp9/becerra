defmodule Becerra.VisibilityTest do
  use Becerra.DataCase, async: false
  use Oban.Testing, repo: Becerra.Repo

  alias Becerra.Dispatch
  alias Becerra.Dispatch.TopicEvent
  alias Becerra.Feeds
  alias Becerra.Feeds.{Entry, Feed, Fetcher, PollFeed}
  alias Becerra.Status
  alias Becerra.Telegram.Delivery, as: TelegramDelivery
  alias Becerra.Webhooks
  alias Becerra.Webhooks.Delivery, as: WebhookDelivery

  setup do
    {:ok, dispatcher} =
      Dispatch.register_dispatcher(%{owner_telegram_id: 42, forum_chat_id: -1001})

    {:ok, feed} = Feeds.create_feed(%{url: "https://example.org/rss"})
    {:ok, source} = Dispatch.enable_feed(dispatcher, feed)

    {:ok, topic} =
      Dispatch.register_topic(dispatcher, %{name: "Releases", telegram_thread_id: 12})

    %{dispatcher: dispatcher, feed: feed, source: source, topic: topic}
  end

  test "a failed poll records the reason and a success clears it", ctx do
    Req.Test.expect(Fetcher, fn conn -> Plug.Conn.send_resp(conn, 404, "gone") end)
    assert {:error, :not_found} = perform_job(PollFeed, %{feed_id: ctx.feed.id})

    failed = Repo.get!(Feed, ctx.feed.id)

    assert %{last_error: "not_found", last_error_at: %DateTime{}, last_fetched_at: nil} =
             failed

    assert Becerra.Dashboard.fetch_error_label(failed.last_error) == "Not found"

    Req.Test.expect(Fetcher, fn conn ->
      Plug.Conn.send_resp(conn, 200, rss("<item><guid>one</guid><title>Hello</title></item>"))
    end)

    assert :ok = perform_job(PollFeed, %{feed_id: ctx.feed.id})

    assert %{last_error: nil, last_error_at: nil, last_fetched_at: %DateTime{}} =
             Repo.get!(Feed, ctx.feed.id)
  end

  test "status summarises failures and pending work", ctx do
    entry =
      Repo.insert!(%Entry{feed_id: ctx.feed.id, fingerprint: "one", title: "Entry one"})

    event = Repo.insert!(%TopicEvent{entry_id: entry.id, topic_id: ctx.topic.id})

    Repo.insert!(%TelegramDelivery{topic_event_id: event.id, state: :uncertain})

    {:ok, subscription, _secret} =
      Webhooks.subscribe(ctx.dispatcher, %{
        "topic_id" => ctx.topic.id,
        "url" => "https://hook.example/x",
        "created_by_telegram_id" => 42
      })

    Repo.insert!(%WebhookDelivery{
      subscription_id: subscription.id,
      topic_event_id: event.id,
      state: :failed,
      attempts: 2
    })

    Feeds.record_poll_failure(ctx.feed.id, :not_found)

    summary = Status.summary()
    assert summary.dispatchers == 1
    assert summary.feeds_enabled == 1
    assert summary.feeds_failing == 1
    assert summary.telegram_uncertain == 1
    assert summary.webhooks_failed == 1

    assert [%{id: id, error: "not_found"}] = Status.failing_feeds()
    assert id == ctx.feed.id
  end

  test "the dashboard shows feed failures and delivery states", ctx do
    Feeds.record_poll_failure(ctx.feed.id, {:http_status, 500})

    {:ok, subscription, _secret} =
      Webhooks.subscribe(ctx.dispatcher, %{
        "topic_id" => ctx.topic.id,
        "url" => "https://hook.example/x",
        "created_by_telegram_id" => 42
      })

    entry = Repo.insert!(%Entry{feed_id: ctx.feed.id, fingerprint: "one", title: "Entry one"})
    event = Repo.insert!(%TopicEvent{entry_id: entry.id, topic_id: ctx.topic.id})
    Repo.insert!(%TelegramDelivery{topic_event_id: event.id, state: :uncertain})
    [job] = Webhooks.enqueue(%{id: event.id}, [subscription], DateTime.utc_now(:microsecond))
    Repo.update_all(WebhookDelivery, set: [state: :failed, attempts: 3, last_status: 503])

    assert job

    view = Becerra.Dashboard.overview(owner_user())
    assert [%{dispatcher: _} = dispatcher_view] = view
    assert [%{feed: %{last_error: "http_status:500"}}] = dispatcher_view.sources

    assert %WebhookDelivery{state: :failed, last_status: 503} =
             Map.get(dispatcher_view.webhook_deliveries, subscription.id)

    assert %{uncertain: 1} = dispatcher_view.telegram
  end

  defp owner_user do
    %Becerra.Accounts.User{id: 1, name: "Owner", username: "owner", telegram_user_id: 42}
  end

  defp rss(items) do
    "<rss version=\"2.0\"><channel><title>t</title>#{items}</channel></rss>"
  end
end
