defmodule Becerra.Telegram.CommandsTest do
  use Becerra.DataCase, async: false

  alias Becerra.Authorization
  alias Becerra.Dispatch
  alias Becerra.Feeds.Feed
  alias Becerra.Telegram.{Client, Commands}

  setup do
    {:ok, :authorized} = Authorization.authorize(999, 42)
    %{client: %Client{token: "0:fixture", req_options: [plug: {Req.Test, Client}]}}
  end

  test "registers a forum, subscribes via DM and routes in the bound thread", %{client: client} do
    expect_api("getChat", %{"is_forum" => true, "type" => "supergroup"}, %{"chat_id" => -1001})
    expect_api("getMe", %{"id" => 999}, %{})

    expect_api("getChatMember", %{"status" => "administrator", "can_manage_topics" => true}, %{
      "chat_id" => -1001,
      "user_id" => 999
    })

    expect_admin("creator")

    assert Commands.execute(client, forum_command("register")) =~ "Forum registered"
    dispatcher = Dispatch.get_dispatcher(-1001)
    assert dispatcher.owner_telegram_id == 42

    expect_admin("creator")

    assert Commands.execute(client, %{
             "command" => "subscribe",
             "argument" => "-1001 https://example.org/releases.atom",
             "chat_id" => 42,
             "actor_id" => 42,
             "forum" => false
           }) =~ "is enabled"

    feed = Repo.get_by!(Feed, url: "https://example.org/releases.atom")
    source = Dispatch.get_source(dispatcher, feed.id)
    assert [%{name: "General"}] = Dispatch.route_topics(source, "Issue updated")

    expect_admin("creator")

    assert Commands.execute(client, forum_command("bind", "Releases", 12)) =~
             "ready for routing rules"

    expect_admin("creator")

    assert Commands.execute(client, forum_command("route", "#{feed.id} Release", 12)) =~
             "Routing rule added"

    assert [%{name: "Releases", telegram_thread_id: 12}] =
             Dispatch.route_topics(source, "New Release")

    assert [] = Dispatch.route_topics(source, "Issue updated")
  end

  test "an ordinary member cannot subscribe a feed for a registered forum", %{client: client} do
    {:ok, _dispatcher} =
      Dispatch.register_dispatcher(%{owner_telegram_id: 99, forum_chat_id: -1001})

    expect_admin("member")

    assert Commands.execute(
             client,
             forum_command("subscribe", "https://example.org/releases.atom")
           ) =~
             "Only Telegram group administrators"

    assert Repo.aggregate(Feed, :count) == 0
  end

  test "uses the thread ID returned by Telegram when creating a topic", %{client: client} do
    {:ok, dispatcher} =
      Dispatch.register_dispatcher(%{owner_telegram_id: 42, forum_chat_id: -1001})

    expect_admin("administrator")

    expect_api("createForumTopic", %{"message_thread_id" => 13}, %{
      "chat_id" => -1001,
      "name" => "Releases"
    })

    assert Commands.execute(client, forum_command("new_topic", "Releases")) =~ "Topic created"
    assert %{name: "Releases"} = Dispatch.get_topic(dispatcher, 13)
  end

  defp forum_command(name, argument \\ "", thread_id \\ nil) do
    %{
      "command" => name,
      "argument" => argument,
      "chat_id" => -1001,
      "actor_id" => 42,
      "forum" => true,
      "thread_id" => thread_id
    }
  end

  defp expect_admin(status) do
    expect_api("getChatMember", %{"status" => status}, %{"chat_id" => -1001, "user_id" => 42})
  end

  defp expect_api(method, result, expected_params) do
    Req.Test.expect(Client, fn conn ->
      assert String.ends_with?(conn.request_path, "/#{method}")
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert Jason.decode!(body) == expected_params
      Req.Test.json(conn, %{"ok" => true, "result" => result})
    end)
  end
end
