defmodule Becerra.Webhooks.Deliver do
  @moduledoc "POSTs one signed event to one webhook subscriber."

  use Oban.Worker,
    queue: :webhooks,
    max_attempts: 6,
    unique: [
      period: :infinity,
      states: :incomplete,
      fields: [:worker, :args],
      keys: [:delivery_id]
    ]

  alias Becerra.Webhooks
  alias Becerra.Webhooks.{Delivery, Payload, Subscription}

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"delivery_id" => id}}) do
    with %Delivery{state: :pending} = delivery <- Webhooks.get_delivery(id),
         %Subscription{state: :active} <- delivery.subscription,
         true <- Webhooks.claim(delivery) do
      deliver(delivery)
    else
      failure -> delivery_skip(failure)
    end
  end

  defp delivery_skip(%Subscription{}), do: {:cancel, :subscription_paused}
  defp delivery_skip(_), do: :ok

  @impl Oban.Worker
  def timeout(_job), do: :timer.seconds(20)

  defp config, do: Application.get_env(:becerra, __MODULE__, [])

  defp deliver(%Delivery{subscription: subscription} = delivery) do
    body = Payload.encode(delivery)
    timestamp = Payload.timestamp()

    request =
      Keyword.merge(config()[:http_options] || [],
        url: subscription.url,
        headers: [
          {"content-type", "application/json"},
          {"user-agent", "Becerra/0.1"},
          {"x-becerra-event", "evt_#{delivery.topic_event_id}"},
          {"x-becerra-signature", Payload.signature(subscription.secret, timestamp, body)}
        ],
        body: body,
        retry: false,
        redirect: false,
        receive_timeout: 10_000,
        connect_options: [timeout: 5_000]
      )

    case Req.post(request) do
      {:ok, %{status: status}} when status in 200..299 ->
        Webhooks.finish(delivery,
          state: :delivered,
          last_status: status,
          last_error: nil,
          delivered_at: DateTime.utc_now(:microsecond)
        )

      {:ok, %{status: status}} when status in [408, 425, 429] or status >= 500 ->
        Webhooks.mark_retry(delivery, status, "http_#{status}")
        {:error, {:http_status, status}}

      {:ok, %{status: status}} ->
        Webhooks.finish(delivery,
          state: :failed,
          last_status: status,
          last_error: "http_#{status}"
        )

        {:cancel, {:http_status, status}}

      {:error, _transport} ->
        Webhooks.mark_retry(delivery, nil, "transport")
        {:error, :webhook_transport}
    end
  end
end
