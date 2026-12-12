defmodule Becerra.Telegram.CommandsTest do
  use Becerra.DataCase, async: false

  alias Becerra.Authorization
  alias Becerra.Dispatch
  alias Becerra.Feeds.Feed
  alias Becerra.Telegram.Commands
  alias ExGram.Adapter.Test, as: Telegram

  setup do
    start_supervised!(Telegram)
    {:ok, :authorized} = Authorization.authorize(999, 42)
    %{client: [token: "0:fixture", adapter: Telegram]}
  end

  test "registers a forum, subscribes via DM and routes in the bound thread", %{client: client} do
    Telegram.stub(:get_chat, %{is_forum: true, type: "supergroup"})
    Telegram.stub(:get_me, %{id: 999})

    Telegram.stub(:get_chat_member, fn
      %{user_id: 999} -> %{status: "administrator", can_manage_topics: true}
      %{user_id: 42} -> %{status: "creator"}
    end)

    assert Commands.execute(client, forum_command("register")) =~ "Forum registered"
    dispatcher = Dispatch.get_dispatcher(-1001)
    assert dispatcher.owner_telegram_id == 42
    assert dispatcher.title == "Release team"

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

    assert Commands.execute(client, forum_command("bind", "Releases", 12)) =~
             "ready for routing rules"

    assert Commands.execute(client, forum_command("route", "#{feed.id} Release", 12)) =~
             "Routing rule added"

    assert [%{name: "Releases", telegram_thread_id: 12}] =
             Dispatch.route_topics(source, "New Release")

    assert [%{name: "General"}] = Dispatch.route_topics(source, "Issue updated")
  end

  test "an ordinary member cannot subscribe a feed for a registered forum", %{client: client} do
    {:ok, _dispatcher} =
      Dispatch.register_dispatcher(%{owner_telegram_id: 99, forum_chat_id: -1001})

    Telegram.stub(:get_chat_member, %{status: "member"})

    assert Commands.execute(
             client,
             forum_command("subscribe", "https://example.org/releases.atom")
           ) =~
             "Only Telegram group administrators"

    assert Repo.aggregate(Feed, :count) == 0
  end

  test "subscribing from an older topic registers its thread without duplicating rules", %{
    client: client
  } do
    Telegram.stub(:get_chat_member, %{status: "administrator"})

    {:ok, dispatcher} =
      Dispatch.register_dispatcher(%{owner_telegram_id: 42, forum_chat_id: -1001})

    url = "https://example.org/fly.atom"
    command = forum_command("subscribe", url, 31)

    assert Commands.execute(client, command) =~ "Topic 31"
    assert Commands.execute(client, command) =~ "Topic 31"

    feed = Repo.get_by!(Feed, url: url)
    source = Dispatch.get_source(dispatcher, feed.id)
    assert [%{id: topic_id, telegram_thread_id: 31}] = Dispatch.route_topics(source, "Any title")
    assert [%{topic_id: ^topic_id, match_kind: :all}] = Dispatch.list_rules(dispatcher)

    assert Commands.execute(client, forum_command("bind", "Fly.io", 31)) =~ "topic is ready"
    assert %{id: ^topic_id, name: "Fly.io"} = Dispatch.get_topic(dispatcher, 31)
  end

  defp forum_command(name, argument \\ "", thread_id \\ nil) do
    %{
      "command" => name,
      "argument" => argument,
      "chat_id" => -1001,
      "actor_id" => 42,
      "forum" => true,
      "thread_id" => thread_id,
      "chat" => %{"id" => -1001, "type" => "supergroup", "title" => "Release team"}
    }
  end
end
