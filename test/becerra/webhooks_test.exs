defmodule Becerra.WebhooksTest do
  use BecerraWeb.ConnCase, async: false
  use Oban.Testing, repo: Becerra.Repo

  alias Becerra.Dispatch
  alias Becerra.Dispatch.TopicEvent
  alias Becerra.DispatcherTokens
  alias Becerra.Feeds
  alias Becerra.Feeds.Entry
  alias Becerra.Repo
  alias Becerra.Webhooks
  alias Becerra.Webhooks.{Deliver, Delivery, Payload}

  setup do
    {:ok, dispatcher} =
      Dispatch.register_dispatcher(%{owner_telegram_id: 42, forum_chat_id: -1001})

    {:ok, topic} =
      Dispatch.register_topic(dispatcher, %{name: "Releases", telegram_thread_id: 12})

    {:ok, feed} =
      Feeds.create_feed(%{url: "https://example.org/private-token-feed.rss?key=internal-secret"})

    entry =
      Repo.insert!(%Entry{
        feed_id: feed.id,
        fingerprint: "release-1",
        title: "Release 1",
        url: "https://example.org/releases/1"
      })

    event = Repo.insert!(%TopicEvent{entry_id: entry.id, topic_id: topic.id})
    {:ok, token} = DispatcherTokens.issue(dispatcher, "agent", 42)
    %{dispatcher: dispatcher, topic: topic, entry: entry, event: event, token: token}
  end

  defp deliver(changeset) do
    Deliver.perform(%Oban.Job{
      args: %{"delivery_id" => delivery_id(changeset)},
      attempt: 1,
      max_attempts: 6
    })
  end

  defp delivery_id(changeset), do: changeset.changes.args.delivery_id

  test "subscribing requires a bearer token and an existing topic in that dispatcher", ctx do
    other =
      Becerra.Dispatch.get_topic(ctx.dispatcher, nil)

    conn =
      build_conn()
      |> post("/api/subscriptions", %{"topic_id" => other.id, "url" => "https://hook.example/a"})

    assert json_response(conn, 401) == %{"error" => "unauthorized"}

    conn =
      build_conn()
      |> put_req_header("authorization", "Bearer " <> ctx.token)
      |> post("/api/subscriptions", %{"topic_id" => other.id, "url" => "http://hook.example/a"})

    assert %{"error" => message} = json_response(conn, 422)
    assert message =~ "url"

    {:ok, other_dispatcher} =
      Dispatch.register_dispatcher(%{owner_telegram_id: 43, forum_chat_id: -1002})

    {:ok, foreign_topic} =
      Dispatch.register_topic(other_dispatcher, %{name: "Nope", telegram_thread_id: 20})

    conn =
      build_conn()
      |> put_req_header("authorization", "Bearer " <> ctx.token)
      |> post("/api/subscriptions", %{
        "topic_id" => foreign_topic.id,
        "url" => "https://hook.example/a"
      })

    assert json_response(conn, 422)["error"] =~ "topic_id"
  end

  test "a subscription is created once, returns its secret once, and lists without secrets",
       ctx do
    params = %{"topic_id" => ctx.topic.id, "url" => "https://hook.example/releases"}

    conn =
      build_conn()
      |> put_req_header("authorization", "Bearer " <> ctx.token)
      |> post("/api/subscriptions", params)

    body = json_response(conn, 201)
    assert body["state"] == "active"
    assert is_binary(body["secret"])

    duplicate =
      build_conn()
      |> put_req_header("authorization", "Bearer " <> ctx.token)
      |> post("/api/subscriptions", params)

    assert json_response(duplicate, 422)["error"] =~ "url"

    listed =
      build_conn()
      |> put_req_header("authorization", "Bearer " <> ctx.token)
      |> get("/api/subscriptions")

    assert %{"subscriptions" => [subscription]} = json_response(listed, 200)
    assert subscription["id"] == body["id"]
    refute Map.has_key?(subscription, "secret")
  end

  test "deleting only removes subscriptions from the token's dispatcher", ctx do
    {:ok, subscription, _secret} =
      Webhooks.subscribe(ctx.dispatcher, %{
        "topic_id" => ctx.topic.id,
        "url" => "https://hook.example/releases",
        "created_by_telegram_id" => 42
      })

    {:ok, other_dispatcher} =
      Dispatch.register_dispatcher(%{owner_telegram_id: 43, forum_chat_id: -1002})

    other_topic =
      Dispatch.get_topic(other_dispatcher, nil)

    {:ok, foreign, _secret} =
      Webhooks.subscribe(other_dispatcher, %{
        "topic_id" => other_topic.id,
        "url" => "https://hook.example/other",
        "created_by_telegram_id" => 43
      })

    conn =
      build_conn()
      |> put_req_header("authorization", "Bearer " <> ctx.token)
      |> delete("/api/subscriptions/#{subscription.id}")

    assert response(conn, 204) == ""
    assert Webhooks.list(ctx.dispatcher) == []

    foreign_conn =
      build_conn()
      |> put_req_header("authorization", "Bearer " <> ctx.token)
      |> delete("/api/subscriptions/#{foreign.id}")

    assert json_response(foreign_conn, 404) == %{"error" => "subscription not found"}
    assert length(Webhooks.list(other_dispatcher)) == 1
  end

  test "routed entries create one pending webhook delivery per subscription", ctx do
    {:ok, _subscription, _secret} =
      Webhooks.subscribe(ctx.dispatcher, %{
        "topic_id" => ctx.topic.id,
        "url" => "https://hook.example/releases",
        "created_by_telegram_id" => 42
      })

    subscriptions = Webhooks.active_for_topics([ctx.topic.id])

    jobs =
      Webhooks.enqueue(
        %{id: ctx.event.id},
        subscriptions[ctx.topic.id],
        DateTime.utc_now(:microsecond)
      )

    assert [job] = jobs
    delivery_id = delivery_id(job)
    assert %Delivery{state: :pending, topic_event_id: event_id} = Repo.get!(Delivery, delivery_id)
    assert event_id == ctx.event.id

    assert [^delivery_id] = Webhooks.pending_ids(10)
  end

  test "delivers a signed body without exposing the feed URL", ctx do
    {:ok, subscription, _secret} =
      Webhooks.subscribe(ctx.dispatcher, %{
        "topic_id" => ctx.topic.id,
        "url" => "https://hook.example/releases",
        "created_by_telegram_id" => 42
      })

    [job] =
      Webhooks.enqueue(%{id: ctx.event.id}, [subscription], DateTime.utc_now(:microsecond))

    Req.Test.expect(Becerra.Webhooks.Deliver, fn conn ->
      assert conn.method == "POST"
      assert conn.request_path == "/releases"
      assert Plug.Conn.get_req_header(conn, "x-becerra-event") == ["evt_#{ctx.event.id}"]

      {:ok, body, conn} = Plug.Conn.read_body(conn)
      payload = Jason.decode!(body)
      assert payload["id"] == "evt_#{ctx.event.id}"
      assert payload["topic"]["name"] == "Releases"
      assert payload["entry"]["title"] == "Release 1"
      assert payload["entry"]["url"] == "https://example.org/releases/1"
      refute body =~ "internal-secret"
      refute body =~ "private-token-feed"

      [signature] = Plug.Conn.get_req_header(conn, "x-becerra-signature")
      timestamp = signature |> String.split(",") |> hd() |> String.trim_leading("t=")

      expected =
        Payload.signature(
          Repo.get!(Becerra.Webhooks.Subscription, subscription.id).secret,
          timestamp,
          body
        )

      assert signature == expected

      Plug.Conn.send_resp(conn, 204, "")
    end)

    assert :ok = deliver(job)
    delivery = Repo.get!(Delivery, delivery_id(job))

    assert %Delivery{state: :delivered, attempts: 1, last_status: 204, delivered_at: %DateTime{}} =
             delivery
  end

  test "server errors retry, client errors stop, and paused subscriptions are skipped", ctx do
    {:ok, subscription, _secret} =
      Webhooks.subscribe(ctx.dispatcher, %{
        "topic_id" => ctx.topic.id,
        "url" => "https://hook.example/releases",
        "created_by_telegram_id" => 42
      })

    [job] = Webhooks.enqueue(%{id: ctx.event.id}, [subscription], DateTime.utc_now(:microsecond))

    Req.Test.expect(Becerra.Webhooks.Deliver, fn conn ->
      Plug.Conn.send_resp(conn, 503, "down")
    end)

    assert {:error, {:http_status, 503}} = deliver(job)
    delivery = Repo.get!(Delivery, delivery_id(job))

    assert %Delivery{state: :pending, attempts: 1, last_status: 503, last_error: "http_503"} =
             delivery

    Req.Test.expect(Becerra.Webhooks.Deliver, fn conn ->
      Plug.Conn.send_resp(conn, 410, "gone")
    end)

    assert {:cancel, {:http_status, 410}} = deliver(job)

    assert %Delivery{state: :failed, last_status: 410} =
             Repo.get!(Delivery, delivery_id(job))
  end

  test "a paused subscription is skipped without claiming its delivery", ctx do
    {:ok, subscription, _secret} =
      Webhooks.subscribe(ctx.dispatcher, %{
        "topic_id" => ctx.topic.id,
        "url" => "https://hook.example/paused",
        "created_by_telegram_id" => 42
      })

    Repo.update_all(Becerra.Webhooks.Subscription, set: [state: :paused])
    [job] = Webhooks.enqueue(%{id: ctx.event.id}, [subscription], DateTime.utc_now(:microsecond))

    assert {:cancel, :subscription_paused} = deliver(job)
    assert %Delivery{state: :pending, attempts: 0} = Repo.get!(Delivery, delivery_id(job))
  end

  test "the same event is never queued twice for one subscription", ctx do
    {:ok, subscription, _secret} =
      Webhooks.subscribe(ctx.dispatcher, %{
        "topic_id" => ctx.topic.id,
        "url" => "https://hook.example/once",
        "created_by_telegram_id" => 42
      })

    now = DateTime.utc_now(:microsecond)
    [_job] = Webhooks.enqueue(%{id: ctx.event.id}, [subscription], now)
    assert [] = Webhooks.enqueue(%{id: ctx.event.id}, [subscription], now)
    assert Repo.aggregate(Delivery, :count) == 1
  end
end
