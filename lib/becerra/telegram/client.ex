defmodule Becerra.Telegram.Client do
  @moduledoc "Req client for the single Telegram bot. Errors never return request URLs or raw bodies."

  alias Req.Response

  @derive {Inspect, except: [:token]}
  @enforce_keys [:token]
  defstruct [:token, req_options: []]

  @methods ~w(getMe getUpdates getChat getChatMember createForumTopic sendMessage)

  def configured do
    case Application.get_env(:becerra, __MODULE__, [])[:token] do
      nil -> nil
      token -> %__MODULE__{token: token}
    end
  end

  def call(%__MODULE__{} = client, method, params \\ %{}) when method in @methods do
    options =
      Keyword.merge(client.req_options,
        url: "https://api.telegram.org/bot#{client.token}/#{method}",
        json: params,
        retry: false,
        redirect: false,
        receive_timeout: if(method == "getUpdates", do: 35_000, else: 8_000),
        connect_options: [timeout: 5_000]
      )

    case Req.post(options) do
      {:ok, %Response{} = response} -> result(response)
      {:error, _transport_error} -> {:error, :telegram_transport}
    end
  end

  def message_params(chat_id, thread_id, text, preview_url \\ nil) do
    preview = if preview_url, do: %{url: preview_url}, else: %{is_disabled: true}
    params = %{chat_id: chat_id, text: text, link_preview_options: preview}

    if is_integer(thread_id) and thread_id > 1,
      do: Map.put(params, :message_thread_id, thread_id),
      else: params
  end

  defp result(%Response{status: status, body: %{"ok" => true, "result" => value}})
       when status in 200..299, do: {:ok, value}

  defp result(%Response{status: 429, body: body}) do
    delay =
      case body do
        %{"parameters" => %{"retry_after" => seconds}} when is_integer(seconds) and seconds > 0 ->
          seconds

        _other ->
          30
      end

    {:error, {:telegram_retry_after, delay}}
  end

  defp result(%Response{status: status}) when status in 400..499,
    do: {:error, {:telegram_rejected, status}}

  defp result(%Response{}), do: {:error, :telegram_unknown_response}
end
