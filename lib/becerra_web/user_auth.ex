defmodule BecerraWeb.UserAuth do
  @moduledoc "Session helpers and LiveView mounts for the dashboard."

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [redirect: 2]

  alias Becerra.Accounts

  @session_key "user_id"

  def log_in(conn, %Accounts.User{id: id}) do
    Plug.Conn.put_session(conn, @session_key, id)
  end

  def log_out(conn) do
    Plug.Conn.delete_session(conn, @session_key)
  end

  def current_user(conn) do
    case Plug.Conn.get_session(conn, @session_key) do
      id when is_integer(id) -> Accounts.get_user(id)
      _missing -> nil
    end
  end

  def telegram_sign_in_available?, do: not Application.get_env(:becerra, :dev_seeds, false)

  @doc "Any signed-in account; unlinked accounts still need /settings to link Telegram."
  def on_mount(:require_user, _params, session, socket) do
    with id when is_integer(id) <- session[@session_key],
         %Accounts.User{} = user <- Accounts.get_user(id) do
      {:cont, assign(socket, :current_user, user)}
    else
      _missing -> {:halt, redirect(socket, to: "/login")}
    end
  end

  # Accounts linked to an authorized Telegram identity may manage dispatchers.
  def on_mount(:require_authorized, _params, session, socket) do
    with id when is_integer(id) <- session[@session_key],
         %Accounts.User{} = user <- Accounts.get_user(id) do
      socket = assign(socket, :current_user, user)

      if Accounts.authorized?(user) do
        {:cont, socket}
      else
        {:halt, redirect(socket, to: "/settings")}
      end
    else
      _missing -> {:halt, redirect(socket, to: "/login")}
    end
  end
end
