defmodule Becerra.Dispatch.RefreshForumTitles do
  @moduledoc """
  Periodically syncs each dispatcher's title from its Telegram supergroup name,
  so forum labels in the dashboard reflect renames without manual edits.
  """

  use Oban.Worker, queue: :dispatches, max_attempts: 1

  alias Becerra.Dispatch
  alias Becerra.Telegram.Bot
  alias ExGram.Model.ChatFullInfo

  # Telegram chat titles may exceed the schema limit; keep them consistent with
  # the bounded title stored at registration time.
  @max_title_length 128

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    if Bot.enabled?(), do: refresh_all()
    :ok
  end

  @doc false
  # Accepts an explicit ExGram client so tests can inject the test adapter.
  def refresh_all(client \\ Bot.api_options()) do
    for dispatcher <- Dispatch.all_dispatchers(), do: refresh(dispatcher, client)
  end

  defp refresh(dispatcher, client) do
    case ExGram.get_chat(dispatcher.forum_chat_id, client) do
      {:ok, %ChatFullInfo{title: title}} when is_binary(title) ->
        title = String.slice(title, 0, @max_title_length)

        if title != dispatcher.title do
          Dispatch.update_dispatcher(dispatcher, %{title: title})
        end

        :ok

      _unchanged_or_unavailable ->
        :ok
    end
  end
end
