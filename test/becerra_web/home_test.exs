defmodule BecerraWeb.HomeTest do
  use BecerraWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Becerra.Accounts
  alias Becerra.Authorization
  alias Becerra.Dispatch
  alias Becerra.DispatcherTokens
  alias Becerra.Feeds
  alias Becerra.Webhooks

  setup do
    {:ok, :authorized} = Authorization.authorize(999, 42)

    {:ok, dispatcher} =
      Dispatch.register_dispatcher(%{owner_telegram_id: 42, forum_chat_id: -1001})

    {:ok, topic} =
      Dispatch.register_topic(dispatcher, %{name: "Releases", telegram_thread_id: 12})

    {:ok, feed} = Feeds.create_feed(%{url: "https://example.org/releases.rss"})
    {:ok, source} = Dispatch.enable_feed(dispatcher, feed)
    {:ok, _rule} = Dispatch.create_rule(source, %{topic_id: topic.id, match_kind: :all})
    {:ok, _token} = DispatcherTokens.issue(dispatcher, "agent", 42)

    {:ok, _hook, _secret} =
      Webhooks.subscribe(dispatcher, %{
        "topic_id" => topic.id,
        "url" => "https://agent.example/hooks",
        "created_by_telegram_id" => 42
      })

    {:ok, user} = Accounts.register(%{name: "Pepe", username: "pepe", password: "twelve chars!"})
    {:ok, _} = Accounts.link_telegram(user, 42)

    %{dispatcher: dispatcher, topic: topic, user: user}
  end

  test "anonymous visitors are redirected to the login page", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/login"}}} = live(conn, ~p"/")
  end

  test "an unverified account is sent to settings instead of the menu" do
    {:ok, pending} =
      Accounts.register(%{name: "New", username: "pending", password: "twelve chars!"})

    conn = build_conn() |> Plug.Test.init_test_session(%{"user_id" => pending.id})

    assert {:error, {:redirect, %{to: "/settings"}}} = live(conn, ~p"/")
  end

  test "the menu summarises what can be configured", %{user: user, topic: topic} do
    conn = build_conn() |> Plug.Test.init_test_session(%{"user_id" => user.id})
    {:ok, view, html} = live(conn, ~p"/")

    assert html =~ "Hi Pepe"
    assert html =~ "1 groups"
    assert html =~ "2 topics"
    assert html =~ "1 feeds followed"
    assert html =~ "1 routing rules"
    assert html =~ "1 webhooks"
    assert html =~ "1 API tokens"
    assert html =~ topic.name
    assert has_element?(view, "a[href='/dashboard']")
    assert has_element?(view, "a[href='/settings']")
    assert has_element?(view, "a[href='/logout']")
  end
end
