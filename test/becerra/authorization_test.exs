defmodule Becerra.AuthorizationTest do
  use Becerra.DataCase, async: false
  use Oban.Testing, repo: Becerra.Repo

  alias Becerra.Authorization
  alias Becerra.Dispatch
  alias Becerra.Telegram.{AdminCommand, Bot}
  alias ExGram.Adapter.Test, as: Telegram
  alias ExGram.Cnt
  alias ExGram.Model.{Chat, Message, Update, User}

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
    opts = telegram_options()
    handle_command(500, :register)
    job = Enum.find(all_enqueued(worker: AdminCommand), &(&1.args["update_id"] == 500))

    Telegram.expect(:send_message, fn params ->
      assert params.text =~ "not authorized"
      %{message_id: 1}
    end)

    assert :ok = AdminCommand.process(opts, job.args)
    assert Dispatch.get_dispatcher(-1001) == nil
    refute_enqueued(worker: Becerra.Feeds.PollFeed)
  end

  test "an authorized user can register, and revoking them closes the door" do
    {:ok, :authorized} = Authorization.authorize(@owner, 42)
    opts = telegram_options()
    handle_command(600, :register)
    job = Enum.find(all_enqueued(worker: AdminCommand), &(&1.args["update_id"] == 600))

    Telegram.stub(:get_chat, %{type: "supergroup", is_forum: true})
    Telegram.stub(:get_me, %{id: 7})

    Telegram.stub(:get_chat_member, fn
      %{user_id: 7} -> %{status: "administrator", can_manage_topics: true}
      %{user_id: 42} -> %{status: "creator"}
    end)

    Telegram.expect(:send_message, %{message_id: 3})
    assert :ok = AdminCommand.process(opts, job.args)
    assert %{owner_telegram_id: 42} = Dispatch.get_dispatcher(-1001)

    {:ok, :revoked} = Authorization.revoke(@owner, 42)
    handle_command(601, :subscribe)
    denied = Enum.find(all_enqueued(worker: AdminCommand), &(&1.args["update_id"] == 601))

    Telegram.expect(:send_message, fn params ->
      assert params.text =~ "not authorized"
      %{message_id: 2}
    end)

    assert :ok = AdminCommand.process(opts, denied.args)
  end

  test "/whoami answers anyone and reveals only their own identity" do
    opts = telegram_options()
    handle_command(700, :whoami)
    job = Enum.find(all_enqueued(worker: AdminCommand), &(&1.args["update_id"] == 700))

    Telegram.expect(:send_message, fn %{text: text} ->
      assert text =~ "Ada Lovelace"
      assert text =~ "@ada"
      assert text =~ "User ID: 42"
      assert text =~ "Chat ID: -1001"
      assert text =~ "Topic ID: 12"
      assert text =~ "Not authorized yet"
      refute text =~ "999"
      refute text =~ "owner\."

      %{message_id: 1}
    end)

    assert :ok = AdminCommand.process(opts, job.args)
  end

  test "/whoami tells an authorized user they have access" do
    {:ok, :authorized} = Authorization.authorize(@owner, 42)
    opts = telegram_options()
    handle_command(701, :whoami)
    job = Enum.find(all_enqueued(worker: AdminCommand), &(&1.args["update_id"] == 701))

    Telegram.expect(:send_message, fn %{text: text} ->
      assert text =~ "You are authorized"
      refute text =~ "Not authorized"
      %{message_id: 2}
    end)

    assert :ok = AdminCommand.process(opts, job.args)
  end

  defp telegram_options do
    start_supervised!(Telegram)
    [token: "0:fixture", adapter: Telegram]
  end

  defp handle_command(id, command) do
    message = %Message{
      message_id: id,
      message_thread_id: 12,
      is_topic_message: true,
      from: %User{
        id: 42,
        is_bot: false,
        first_name: "Ada",
        last_name: "Lovelace",
        username: "ada",
        language_code: "en"
      },
      chat: %Chat{id: -1001, type: "supergroup", is_forum: true, title: "Analytical Engines"},
      text: "/" <> Atom.to_string(command)
    }

    context = %Cnt{update: %Update{update_id: id, message: message}}
    Bot.handle({:command, command, %{message | text: ""}}, context)
  end
end
