defmodule Becerra.Telegram.InboxTest do
  use Becerra.DataCase, async: true
  use Oban.Testing, repo: Becerra.Repo

  alias Becerra.Telegram.{AdminCommand, Client, Inbox, Poller}

  test "tests do not use shell credentials or start the live poller" do
    assert Client.configured() == nil
    assert Process.whereis(Poller) == nil
    assert System.get_env("TELEGRAM_BOT_TOKEN") == nil
    assert System.get_env("DATABASE_URL") == nil
    assert System.get_env("SECRET_KEY_BASE") == nil
  end

  test "acknowledges updates only after queuing commands and does not retain chat text" do
    client = %Client{token: "0:fixture", req_options: [plug: {Req.Test, Client}]}

    updates = [
      %{"update_id" => 100, "message" => private_message("/help@Becerra_bot")},
      %{"update_id" => 101, "message" => private_message("ordinary private text")},
      %{"update_id" => 102, "message" => private_message("/help@some_other_bot")}
    ]

    Req.Test.expect(Client, fn conn ->
      assert String.ends_with?(conn.request_path, "/getUpdates")
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert Jason.decode!(body) == %{"allowed_updates" => ["message"], "timeout" => 25}
      Req.Test.json(conn, %{"ok" => true, "result" => updates})
    end)

    assert :ok = Poller.poll(client, "becerra_bot")
    assert Inbox.offset() == 103
    assert :ok = Inbox.accept_batch(updates, "becerra_bot")

    assert [%{args: args}] = all_enqueued(worker: AdminCommand)

    assert %{
             "command" => "help",
             "argument" => "",
             "chat_id" => 42,
             "forum" => false,
             "update_id" => 100
           } = args

    Req.Test.expect(Client, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert Jason.decode!(body)["offset"] == 103
      Req.Test.json(conn, %{"ok" => true, "result" => []})
    end)

    assert :ok = Poller.poll(client, "becerra_bot")
  end

  test "ignores anonymous send-as messages, but acknowledges them" do
    message = Map.put(private_message("/start"), "sender_chat", %{"id" => -1001})
    assert :ok = Inbox.accept_batch([%{"update_id" => 201, "message" => message}], "becerra_bot")
    assert Inbox.offset() == 202
    refute_enqueued(worker: AdminCommand)
  end

  defp private_message(text) do
    %{
      "from" => %{"id" => 42, "is_bot" => false},
      "chat" => %{"id" => 42, "type" => "private"},
      "text" => text
    }
  end
end
