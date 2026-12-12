defmodule BecerraWeb.UsersLive do
  @moduledoc "Dashboard page for managing which Telegram users may administer the bot."

  use BecerraWeb, :live_view

  alias Becerra.Authorization

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Becerra.Stats.subscribe()
    actor_id = socket.assigns.current_user.telegram_user_id

    if Authorization.owner?(actor_id) do
      {:ok,
       assign(socket,
         actor_id: actor_id,
         owner?: true,
         owner_id: Authorization.owner_id(),
         users: authorized_users(actor_id),
         user_form: to_form(%{})
       )}
    else
      {:ok, assign(socket, actor_id: actor_id, owner?: false, users: [], user_form: to_form(%{}))}
    end
  end

  @impl true
  def handle_info(:stats_changed, socket) do
    {:noreply, assign(socket, users: authorized_users(socket.assigns.actor_id))}
  end

  @impl true
  def handle_event("authorize", %{"telegram_user_id" => raw}, socket) do
    with_owner(socket, fn actor_id ->
      with {:ok, id} <- parse_id(raw),
           {:ok, :authorized} <- Authorization.authorize(actor_id, id) do
        {:noreply, socket |> put_flash(:info, "User authorized.") |> reload()}
      else
        reason -> {:noreply, put_flash(socket, :error, authorize_error(reason))}
      end
    end)
  end

  def handle_event("revoke", %{"telegram_user_id" => raw}, socket) do
    with_owner(socket, fn actor_id ->
      with {:ok, id} <- parse_id(raw),
           {:ok, :revoked} <- Authorization.revoke(actor_id, id) do
        {:noreply, socket |> put_flash(:info, "User revoked.") |> reload()}
      else
        reason -> {:noreply, put_flash(socket, :error, revoke_error(reason))}
      end
    end)
  end

  defp with_owner(socket, fun) do
    if socket.assigns.owner? do
      fun.(socket.assigns.actor_id)
    else
      {:noreply,
       put_flash(socket, :error, "Only the instance owner can manage authorized users.")}
    end
  end

  defp authorized_users(actor_id) do
    case Authorization.list(actor_id) do
      {:ok, users} -> users
      {:error, _reason} -> []
    end
  end

  defp reload(socket), do: assign(socket, users: authorized_users(socket.assigns.actor_id))

  defp parse_id(raw) do
    case Integer.parse(to_string(raw)) do
      {id, ""} when id > 0 -> {:ok, id}
      _invalid -> :error
    end
  end

  defp authorize_error({:ok, :already_authorized}), do: "That user is already authorized."

  defp authorize_error({:error, :owner_is_implicit}),
    do: "The instance owner is always authorized."

  defp authorize_error(_), do: "Enter a valid Telegram user ID greater than zero."

  defp revoke_error({:ok, :not_authorized}), do: "That user is not authorized."
  defp revoke_error(:error), do: "Enter a valid Telegram user ID greater than zero."
  defp revoke_error(_), do: "That user could not be revoked."
end
