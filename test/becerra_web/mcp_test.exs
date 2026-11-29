defmodule BecerraWeb.McpTest do
  use BecerraWeb.ConnCase, async: false

  alias Becerra.Dispatch
  alias Becerra.DispatcherTokens
  alias Becerra.Feeds
  alias Becerra.Repo
  alias Becerra.Webhooks

  setup do
    {:ok, dispatcher} =
      Dispatch.register_dispatcher(%{owner_telegram_id: 42, forum_chat_id: -1001})

    {:ok, topic} =
      Dispatch.register_topic(dispatcher, %{name: "Releases", telegram_thread_id: 12})

    {:ok, feed} = Feeds.create_feed(%{url: "https://example.org/rss?token=secret"})
    {:ok, source} = Dispatch.enable_feed(dispatcher, feed)
    {:ok, token} = DispatcherTokens.issue(dispatcher, "agent", 42)

    %{dispatcher: dispatcher, topic: topic, feed: feed, source: source, token: token}
  end

  defp rpc(conn, token, body) do
    conn
    |> put_req_header("authorization", "Bearer " <> token)
    |> post("/mcp", body)
  end

  test "requires a bearer token" do
    conn = post(build_conn(), "/mcp", %{"jsonrpc" => "2.0", "id" => 1, "method" => "ping"})
    assert json_response(conn, 401) == %{"error" => "unauthorized"}
  end

  test "initialize negotiates the protocol and advertises tools", %{token: token} do
    conn =
      rpc(build_conn(), token, %{
        "jsonrpc" => "2.0",
        "id" => 1,
        "method" => "initialize",
        "params" => %{"protocolVersion" => "2025-06-18"}
      })

    body = json_response(conn, 200)
    assert body["result"]["protocolVersion"] == "2025-06-18"
    assert body["result"]["capabilities"] == %{"tools" => %{"listChanged" => false}}
    assert body["result"]["serverInfo"]["name"] == "becerra"
  end

  test "notifications are accepted without a body", %{token: token} do
    conn =
      rpc(build_conn(), token, %{
        "jsonrpc" => "2.0",
        "method" => "notifications/initialized"
      })

    assert response(conn, 202) == ""
  end

  test "tools/list exposes the management surface", %{token: token} do
    conn = rpc(build_conn(), token, %{"jsonrpc" => "2.0", "id" => 2, "method" => "tools/list"})

    names =
      conn
      |> json_response(200)
      |> get_in(["result", "tools"])
      |> Enum.map(& &1["name"])
      |> Enum.sort()

    assert names ==
             ~w(add_feed create_api_token create_routing_rule create_webhook_subscription delete_routing_rule delete_webhook_subscription list_api_tokens list_feeds list_routing_rules list_topics list_webhook_subscriptions remove_feed revoke_api_token update_routing_rule)

    tool = Enum.find(json_response(conn, 200)["result"]["tools"], &(&1["name"] == "add_feed"))
    assert tool["inputSchema"]["required"] == ["url"]
  end

  test "feed URLs are listed without query strings", %{token: token} do
    conn =
      rpc(build_conn(), token, %{
        "jsonrpc" => "2.0",
        "id" => 3,
        "method" => "tools/call",
        "params" => %{"name" => "list_feeds", "arguments" => %{}}
      })

    result = json_response(conn, 200)["result"]
    refute result["isError"]

    [text] = result["content"]
    assert text["text"] =~ "https://example.org/rss"
    refute text["text"] =~ "secret"
  end

  test "a dispatcher can manage its own feeds and rules", ctx do
    added =
      ctx
      |> call_tool("add_feed", %{"url" => "https://other.example/feed"})
      |> Map.fetch!("feed_id")

    assert Dispatch.get_source(ctx.dispatcher, added)

    rule_id =
      ctx
      |> call_tool(
        "create_routing_rule",
        %{
          "feed_id" => ctx.feed.id,
          "topic_id" => ctx.topic.id,
          "match_kind" => "title_contains",
          "match_text" => "Release"
        }
      )
      |> Map.fetch!("rule_id")

    assert [%{name: "Releases"}] = Dispatch.route_topics(ctx.source, "New Release")

    assert %{"rule_id" => ^rule_id} =
             call_tool(ctx, "update_routing_rule", %{
               "rule_id" => rule_id,
               "topic_id" => ctx.topic.id,
               "match_kind" => "all"
             })

    assert %{"deleted" => ^rule_id} =
             call_tool(ctx, "delete_routing_rule", %{"rule_id" => rule_id})

    assert %{"removed" => removed} = call_tool(ctx, "remove_feed", %{"feed_id" => ctx.feed.id})
    assert removed == ctx.feed.id
    refute Dispatch.get_source(ctx.dispatcher, ctx.feed.id)
  end

  test "webhook creation returns the secret exactly once", ctx do
    created =
      call_tool(ctx, "create_webhook_subscription", %{
        "topic_id" => ctx.topic.id,
        "url" => "https://agent.example/hook"
      })

    assert created["subscription_id"]
    assert is_binary(created["secret"])

    listed = call_tool(ctx, "list_webhook_subscriptions", %{})
    assert [%{"subscription_id" => id, "url" => "https://agent.example/hook"}] = listed
    assert id == created["subscription_id"]

    assert %{"deleted" => ^id} =
             call_tool(ctx, "delete_webhook_subscription", %{"subscription_id" => id})

    assert Webhooks.list(ctx.dispatcher) == []
  end

  test "API tokens can be created and revoked", ctx do
    created = call_tool(ctx, "create_api_token", %{"name" => "from mcp"})
    assert is_binary(created["token"])

    tokens = call_tool(ctx, "list_api_tokens", %{})
    assert Enum.any?(tokens, &(&1["name"] == "from mcp"))

    token_id = Enum.find(tokens, &(&1["name"] == "from mcp"))["token_id"]

    assert %{"revoked" => ^token_id} =
             call_tool(ctx, "revoke_api_token", %{"token_id" => token_id})

    assert Repo.get!(Becerra.DispatcherToken, token_id).revoked_at
  end

  test "a token cannot touch another dispatcher", ctx do
    {:ok, other} = Dispatch.register_dispatcher(%{owner_telegram_id: 43, forum_chat_id: -1002})
    {:ok, other_feed} = Feeds.create_feed(%{url: "https://other.example/rss"})
    {:ok, _source} = Dispatch.enable_feed(other, other_feed)

    result = call_tool(ctx, "remove_feed", %{"feed_id" => other_feed.id}, raw: true)

    assert result["isError"]
    assert Dispatch.get_source(other, other_feed.id)
  end

  test "unknown tools report an error result, unknown methods a JSON-RPC error", ctx do
    denied = call_tool(ctx, "nope", %{}, raw: true)
    assert denied["isError"]

    conn =
      rpc(build_conn(), ctx.token, %{"jsonrpc" => "2.0", "id" => 9, "method" => "prompts/list"})

    assert json_response(conn, 200)["error"]["code"] == -32_601
  end

  defp call_tool(ctx, name, args, opts \\ []) do
    conn =
      rpc(build_conn(), ctx.token, %{
        "jsonrpc" => "2.0",
        "id" => 1,
        "method" => "tools/call",
        "params" => %{"name" => name, "arguments" => args}
      })

    result = json_response(conn, 200)["result"]

    if opts[:raw] do
      result
    else
      [%{"text" => text}] = result["content"]
      Jason.decode!(text)
    end
  end
end
