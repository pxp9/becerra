defmodule BecerraWeb.TelegramAuthController do
  @moduledoc "Telegram OpenID Connect sign-in and account linking via Ueberauth."

  use BecerraWeb, :controller

  alias Becerra.Accounts
  alias Becerra.Accounts.TelegramOidc
  alias BecerraWeb.UserAuth

  plug :remember_link_intent when action in [:request]
  plug Ueberauth

  @doc "Reached only if Ueberauth did not redirect; the strategy normally halts first."
  def request(conn, _params) do
    conn
    |> put_flash(:error, "Telegram sign-in is unavailable on this instance.")
    |> redirect(to: "/login")
  end

  def callback(%{assigns: %{ueberauth_auth: auth}} = conn, _params) do
    claims = TelegramOidc.claims(auth)
    link_user_id = get_session(conn, :oidc_link_user_id)

    conn
    |> delete_session(:oidc_link_user_id)
    |> complete(claims, link_user_id)
  end

  def callback(%{assigns: %{ueberauth_failure: _failure}} = conn, _params) do
    conn
    |> delete_session(:oidc_link_user_id)
    |> put_flash(:error, "Telegram sign-in could not be verified. Please try again.")
    |> redirect(to: "/login")
  end

  def callback(conn, _params) do
    conn
    |> put_flash(:error, "Telegram sign-in was cancelled.")
    |> redirect(to: "/login")
  end

  @doc false
  def complete(conn, claims, nil) do
    case Accounts.upsert_from_telegram(claims) do
      {:ok, user} ->
        conn
        |> UserAuth.log_in(user)
        |> put_flash(:info, "Signed in with Telegram as #{user.name}.")
        |> redirect(to: "/dashboard")

      {:error, :telegram_not_authorized} ->
        conn |> put_flash(:error, not_authorized_message()) |> redirect(to: "/login")

      {:error, _reason} ->
        conn
        |> put_flash(:error, "Telegram did not return a usable identity.")
        |> redirect(to: "/login")
    end
  end

  def complete(conn, claims, link_user_id) do
    with %Accounts.User{} = user <- Accounts.get_user(link_user_id),
         telegram_id when is_integer(telegram_id) <- claims["id"],
         {:ok, _user} <- Accounts.link_telegram(user, telegram_id) do
      conn
      |> put_flash(:info, "Telegram account linked.")
      |> redirect(to: "/settings")
    else
      {:error, :telegram_not_authorized} ->
        conn |> put_flash(:error, not_authorized_message()) |> redirect(to: "/settings")

      {:error, %Ecto.Changeset{}} ->
        conn
        |> put_flash(:error, "That Telegram account is already linked elsewhere.")
        |> redirect(to: "/settings")

      _missing ->
        conn
        |> put_flash(:error, "Telegram account could not be linked.")
        |> redirect(to: "/settings")
    end
  end

  defp remember_link_intent(conn, _opts) do
    if conn.params["link"] in ["1", "true"] do
      case UserAuth.current_user(conn) do
        %Accounts.User{id: id} -> put_session(conn, :oidc_link_user_id, id)
        nil -> delete_session(conn, :oidc_link_user_id)
      end
    else
      conn
    end
  end

  defp not_authorized_message do
    "That Telegram account is not authorized for this instance. Send /whoami to the bot and ask the owner."
  end
end
