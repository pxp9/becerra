defmodule BecerraWeb.AuthController do
  @moduledoc "Password sign-in, sign-up, and sign-out."

  use BecerraWeb, :controller

  alias Becerra.Accounts
  alias BecerraWeb.UserAuth
  alias Phoenix.Component

  def home(conn, _params), do: redirect(conn, to: ~p"/dashboard")

  def new_login(conn, _params) do
    render(conn, :login,
      page_title: "Sign in",
      form: Component.to_form(%{}, as: :session),
      show_telegram: UserAuth.telegram_sign_in_available?()
    )
  end

  def create_login(conn, %{"session" => %{"username" => username, "password" => password}}) do
    case Accounts.authenticate(username, password) do
      {:ok, user} ->
        conn
        |> UserAuth.log_in(user)
        |> put_flash(:info, "Welcome back, #{user.name}.")
        |> redirect(to: "/dashboard")

      :error ->
        conn
        |> put_flash(:error, "Wrong username or password.")
        |> redirect(to: "/login")
    end
  end

  def create_login(conn, _params) do
    conn |> put_flash(:error, "Enter your username and password.") |> redirect(to: "/login")
  end

  def new_signup(conn, _params) do
    render_signup(conn, Accounts.change_registration())
  end

  def create_signup(conn, %{"user" => params}) do
    case Accounts.register(params) do
      {:ok, user} ->
        conn
        |> UserAuth.log_in(user)
        |> put_flash(:info, "Account created. Link Telegram to unlock your groups.")
        |> redirect(to: "/settings")

      {:error, changeset} ->
        conn |> put_status(:unprocessable_entity) |> render_signup(changeset)
    end
  end

  def create_signup(conn, _params), do: new_signup(conn, %{})

  def delete(conn, _params) do
    conn |> UserAuth.log_out() |> redirect(to: ~p"/login")
  end

  defp render_signup(conn, changeset) do
    render(conn, :signup,
      page_title: "Create account",
      form: Component.to_form(changeset),
      show_telegram: UserAuth.telegram_sign_in_available?()
    )
  end
end
