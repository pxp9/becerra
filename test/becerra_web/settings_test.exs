defmodule BecerraWeb.SettingsTest do
  use BecerraWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Becerra.Accounts

  setup %{conn: conn} do
    {:ok, user} = Accounts.register(%{name: "Pepe", username: "pepe", password: "twelve chars!"})
    %{conn: Plug.Test.init_test_session(conn, %{"user_id" => user.id}), user: user}
  end

  test "the profile form saves the updated username", %{conn: conn, user: user} do
    {:ok, view, _html} = live(conn, ~p"/settings")

    view
    |> form("#profile-form", user: %{name: "New name", username: "new_name"})
    |> render_submit()

    assert %{name: "New name", username: "new_name"} = Accounts.get_user!(user.id)
    assert has_element?(view, "#profile-form input[name='user[username]'][value='new_name']")
  end

  test "the password form updates sign-in credentials without rendering the password", %{
    conn: conn
  } do
    {:ok, view, _html} = live(conn, ~p"/settings")

    view
    |> form("#password-form", user: %{password: "new password phrase"})
    |> render_submit()

    assert {:ok, _user} = Accounts.authenticate("pepe", "new password phrase")

    assert has_element?(
             view,
             "#settings-new-password[type='password'][autocomplete='new-password']"
           )

    refute has_element?(view, "#settings-new-password[value='new password phrase']")
  end
end
