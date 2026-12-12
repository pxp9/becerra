defmodule Becerra.Dispatch.RefreshForumTitlesTest do
  use Becerra.DataCase, async: false

  alias Becerra.Dispatch
  alias Becerra.Dispatch.NotificationDispatcher
  alias Becerra.Dispatch.RefreshForumTitles
  alias ExGram.Adapter.Test, as: Telegram

  setup do
    start_supervised!(Telegram)

    {:ok, dispatcher} =
      Dispatch.register_dispatcher(%{owner_telegram_id: 42, forum_chat_id: -1001})

    %{dispatcher: dispatcher, client: [token: "0:fixture", adapter: Telegram]}
  end

  test "backfills a missing title from the Telegram chat name", ctx do
    Telegram.stub(:get_chat, %{title: "Renamed forum"})

    RefreshForumTitles.refresh_all(ctx.client)

    assert Repo.get!(NotificationDispatcher, ctx.dispatcher.id).title == "Renamed forum"
  end

  test "propagates a Telegram rename to the dispatcher", ctx do
    {:ok, _} = Dispatch.update_dispatcher(ctx.dispatcher, %{title: "Old name"})
    Telegram.stub(:get_chat, %{title: "New name"})

    RefreshForumTitles.refresh_all(ctx.client)

    assert Repo.get!(NotificationDispatcher, ctx.dispatcher.id).title == "New name"
  end

  test "leaves the dispatcher untouched when the Telegram name is unchanged", ctx do
    {:ok, _} = Dispatch.update_dispatcher(ctx.dispatcher, %{title: "Stable name"})
    before = Repo.get!(NotificationDispatcher, ctx.dispatcher.id)
    Telegram.stub(:get_chat, %{title: "Stable name"})

    RefreshForumTitles.refresh_all(ctx.client)

    after_run = Repo.get!(NotificationDispatcher, ctx.dispatcher.id)
    assert after_run.title == "Stable name"
    assert after_run.updated_at == before.updated_at
  end
end
