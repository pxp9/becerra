defmodule BecerraWeb.Api.SubscriptionController do
  @moduledoc "Topic-scoped HTTPS webhook subscriptions for external systems."

  use BecerraWeb, :controller

  alias Becerra.Webhooks

  def create(conn, params) do
    dispatcher = conn.assigns.api_dispatcher

    case Webhooks.subscribe(
           dispatcher,
           Map.put(params, "created_by_telegram_id", created_by(conn))
         ) do
      {:ok, subscription, secret} ->
        conn
        |> put_status(:created)
        |> json(%{
          id: subscription.id,
          topic_id: subscription.topic_id,
          url: subscription.url,
          state: subscription.state,
          secret: Base.url_encode64(secret, padding: false)
        })

      {:error, :topic_not_found} ->
        error(
          conn,
          :unprocessable_entity,
          "topic_id must be an existing topic in this dispatcher"
        )

      {:error, :too_many_subscriptions} ->
        error(
          conn,
          :unprocessable_entity,
          "this topic already has the maximum number of webhooks"
        )

      {:error, %Ecto.Changeset{} = changeset} ->
        error(conn, :unprocessable_entity, describe(changeset))

      {:error, _reason} ->
        error(conn, :unprocessable_entity, "subscription could not be created")
    end
  end

  def index(conn, _params) do
    subscriptions =
      conn.assigns.api_dispatcher
      |> Webhooks.list()
      |> Enum.map(&%{id: &1.id, topic_id: &1.topic_id, url: &1.url, state: &1.state})

    json(conn, %{subscriptions: subscriptions})
  end

  def delete(conn, %{"id" => id}) do
    case Webhooks.revoke(conn.assigns.api_dispatcher, id) do
      {:ok, :revoked} -> send_resp(conn, :no_content, "")
      {:error, :not_found} -> error(conn, :not_found, "subscription not found")
    end
  end

  defp created_by(conn), do: conn.assigns.api_created_by

  defp describe(%Ecto.Changeset{errors: errors}) do
    Enum.map_join(errors, "; ", fn {field, {message, _opts}} -> "#{field} #{message}" end)
  end

  defp error(conn, status, message) do
    conn
    |> put_status(status)
    |> json(%{error: message})
  end
end
