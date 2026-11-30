defmodule BecerraWeb.NavigationTest do
  use BecerraWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Becerra.Accounts
  alias Becerra.Authorization

  setup do
    {:ok, :authorized} = Authorization.authorize(999, 42)
    {:ok, user} = Accounts.register(%{name: "Pepe", username: "pepe", password: "twelve chars!"})
    %{user: user}
  end

  test "the old menu URL redirects to the protected dashboard", %{conn: conn} do
    assert conn |> get(~p"/") |> redirected_to() == ~p"/dashboard"
    assert {:error, {:redirect, %{to: "/login"}}} = live(conn, ~p"/dashboard")
  end

  test "settings shows navigation, bot commands and sign-out", %{conn: conn, user: user} do
    {:ok, user} = Accounts.link_telegram(user, 42)
    {:ok, view, _html} = conn |> sign_in(user) |> live(~p"/settings")

    assert has_element?(view, "#nav-settings[aria-current='page']", "Settings")
    assert has_element?(view, "#nav-dashboard[href='/dashboard']", "Dashboard")
    assert has_element?(view, "#nav-bot-help[href='/settings#bot-commands']", "Bot commands")
    assert has_element?(view, "#bot-commands")
    assert has_element?(view, "#nav-sign-out[data-method='delete']", "Sign out")
    assert has_element?(view, "#telegram-linked")
  end

  test "unlinked accounts have settings and sign-out but no dashboard shortcut", %{
    conn: conn,
    user: user
  } do
    conn = sign_in(conn, user)
    assert {:error, {:redirect, %{to: "/settings"}}} = live(conn, ~p"/dashboard")
    {:ok, view, _html} = live(conn, ~p"/settings")

    assert has_element?(view, "#telegram-unlinked")
    assert has_element?(view, "#nav-settings[aria-current='page']")
    assert has_element?(view, "#nav-sign-out")
    refute has_element?(view, "#nav-dashboard")
  end

  test "signing out clears the session and returns to login", %{conn: conn, user: user} do
    conn = conn |> sign_in(user) |> delete(~p"/logout")
    assert redirected_to(conn) == ~p"/login"
    assert is_nil(get_session(conn, "user_id"))
  end

  defp sign_in(conn, user), do: Plug.Test.init_test_session(conn, %{"user_id" => user.id})
end
