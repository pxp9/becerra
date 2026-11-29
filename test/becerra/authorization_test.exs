defmodule Becerra.AuthorizationTest do
  use Becerra.DataCase, async: false
  use Oban.Testing, repo: Becerra.Repo

  alias Becerra.Authorization
  alias Becerra.Dispatch
  alias Becerra.Telegram.{AdminCommand, Client, Inbox}

  @owner 999

  test "denies everyone except the configured owner by default" do
    assert Authorization.owner_id() == @owner
    assert Authorization.owner?(@owner)
    assert Authorization.actor_allowed?(@owner)
    refute Authorization.actor_allowed?(42)
    refute Authorization.actor_allowed?(nil)
    refute Authorization.actor_allowed?("42")
  end

  test "only the owner can authorize, revoke, or list users" do
    assert {:error, :owner_only} = Authorization.authorize(42, 43)
    assert {:error, :owner_only} = Authorization.revoke(42, 43)
    assert {:error, :owner_only} = Authorization.list(42)

    assert {:ok, :authorized} = Authorization.authorize(@owner, 43)
    assert {:ok, :already_authorized} = Authorization.authorize(@owner, 43)
    assert Authorization.actor_allowed?(43)
    assert {:ok, [43]} = Authorization.list(@owner)

    assert {:ok, :revoked} = Authorization.revoke(@owner, 43)
    refute Authorization.actor_allowed?(43)
    assert {:ok, :not_authorized} = Authorization.revoke(@owner, 43)
  end

  test "the owner cannot be revoked or re-authorized and invalid ids are rejected" do
    assert {:error, :owner_is_implicit} = Authorization.revoke(@owner, @owner)
    assert {:error, :owner_is_implicit} = Authorization.authorize(@owner, @owner)
    assert {:error, :usage} = Authorization.authorize(@owner, 0)
    assert {:error, :usage} = Authorization.authorize(@owner, "44")
    assert Authorization.actor_allowed?(@owner)
  end

  test "an unauthorized group admin cannot register a forum group" do
    client = %Client{token: "0:fixture", req_options: [plug: {Req.Test, Client}]}
    update = forum_update(500, "/register")

    assert :ok = Inbox.accept_batch([update], "becerra_bot")
    job = Enum.find(all_enqueued(worker: AdminCommand), &(&1.args["update_id"] == 500))

    Req.Test.expect(Client, fn conn ->
      assert String.ends_with?(conn.request_path, "/sendMessage")
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert Jason.decode!(body)["text"] =~ "not authorized"
      Req.Test.json(conn, %{"ok" => true, "result" => %{"message_id" => 1}})
    end)

    assert :ok = AdminCommand.process(client, job.args)
    assert Dispatch.get_dispatcher(-1001) == nil
    refute_enqueued(worker: Becerra.Feeds.PollFeed)
  end

  test "an authorized user can register, and revoking them closes the door" do
    {:ok, :authorized} = Authorization.authorize(@owner, 42)
    client = %Client{token: "0:fixture", req_options: [plug: {Req.Test, Client}]}
    assert :ok = Inbox.accept_batch([forum_update(600, "/register")], "becerra_bot")
    job = Enum.find(all_enqueued(worker: AdminCommand), &(&1.args["update_id"] == 600))

    expect_telegram("/getChat", %{"type" => "supergroup", "is_forum" => true})
    expect_telegram("/getMe", %{"id" => 7})

    expect_telegram(
      "/getChatMember",
      %{"status" => "administrator", "can_manage_topics" => true},
      %{"chat_id" => -1001, "user_id" => 7}
    )

    expect_telegram("/getChatMember", %{"status" => "creator"}, %{
      "chat_id" => -1001,
      "user_id" => 42
    })

    expect_telegram("/sendMessage", %{"message_id" => 3})
    assert :ok = AdminCommand.process(client, job.args)
    assert %{owner_telegram_id: 42} = Dispatch.get_dispatcher(-1001)

    {:ok, :revoked} = Authorization.revoke(@owner, 42)
    assert :ok = Inbox.accept_batch([forum_update(601, "/subscribe")], "becerra_bot")
    denied = Enum.find(all_enqueued(worker: AdminCommand), &(&1.args["update_id"] == 601))

    Req.Test.expect(Client, fn conn ->
      {:ok, body, _read_conn} = Plug.Conn.read_body(conn)
      assert Jason.decode!(body)["text"] =~ "not authorized"
      Req.Test.json(conn, %{"ok" => true, "result" => %{"message_id" => 2}})
    end)

    assert :ok = AdminCommand.process(client, denied.args)
  end

  test "/whoami answers anyone and reveals only their own identity" do
    client = %Client{token: "0:fixture", req_options: [plug: {Req.Test, Client}]}
    assert :ok = Inbox.accept_batch([forum_update(700, "/whoami")], "becerra_bot")
    job = Enum.find(all_enqueued(worker: AdminCommand), &(&1.args["update_id"] == 700))

    assert %{"user" => %{"id" => 42, "first_name" => "Ada"}, "chat" => %{"type" => "supergroup"}} =
             job.args

    Req.Test.expect(Client, fn conn ->
      {:ok, body, _read_conn} = Plug.Conn.read_body(conn)
      text = Jason.decode!(body)["text"]

      assert text =~ "Ada Lovelace"
      assert text =~ "@ada"
      assert text =~ "User ID: 42"
      assert text =~ "Chat ID: -1001"
      assert text =~ "Topic ID: 12"
      assert text =~ "Not authorized yet"
      refute text =~ "999"
      refute text =~ "owner\."

      Req.Test.json(conn, %{"ok" => true, "result" => %{"message_id" => 1}})
    end)

    assert :ok = AdminCommand.process(client, job.args)
  end

  test "/whoami marks the owner and authorized users without exposing other IDs" do
    {:ok, :authorized} = Authorization.authorize(@owner, 42)
    client = %Client{token: "0:fixture", req_options: [plug: {Req.Test, Client}]}
    assert :ok = Inbox.accept_batch([forum_update(701, "/whoami")], "becerra_bot")
    job = Enum.find(all_enqueued(worker: AdminCommand), &(&1.args["update_id"] == 701))

    Req.Test.expect(Client, fn conn ->
      {:ok, body, _read_conn} = Plug.Conn.read_body(conn)
      text = Jason.decode!(body)["text"]
      assert text =~ "You are authorized"
      refute text =~ "Not authorized"
      Req.Test.json(conn, %{"ok" => true, "result" => %{"message_id" => 2}})
    end)

    assert :ok = AdminCommand.process(client, job.args)
  end

  defp forum_update(id, text) do
    %{
      "update_id" => id,
      "message" => %{
        "message_id" => id,
        "message_thread_id" => 12,
        "is_topic_message" => true,
        "from" => %{
          "id" => 42,
          "is_bot" => false,
          "first_name" => "Ada",
          "last_name" => "Lovelace",
          "username" => "ada",
          "language_code" => "en"
        },
        "chat" => %{
          "id" => -1001,
          "type" => "supergroup",
          "is_forum" => true,
          "title" => "Analytical Engines"
        },
        "text" => text
      }
    }
  end

  defp expect_telegram(method, result, expected_params \\ nil) do
    Req.Test.expect(Client, fn conn ->
      assert String.ends_with?(conn.request_path, method)

      if expected_params do
        {:ok, body, _read_conn} = Plug.Conn.read_body(conn)
        assert Jason.decode!(body) == expected_params
      end

      Req.Test.json(conn, %{"ok" => true, "result" => result})
    end)
  end
end
