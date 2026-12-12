defmodule BecerraWeb.AuthTest do
  use BecerraWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Becerra.Accounts
  alias Becerra.Authorization
  alias Becerra.Dispatch

  setup do
    {:ok, :authorized} = Authorization.authorize(999, 42)

    {:ok, dispatcher} =
      Dispatch.register_dispatcher(%{owner_telegram_id: 42, forum_chat_id: -1001})

    {:ok, user} =
      Accounts.register(%{name: "Pepe", username: "pepe", password: "twelve chars!"})

    %{dispatcher: dispatcher, user: user}
  end

  defp sign_in(conn, username, password) do
    post(conn, ~p"/login", %{"session" => %{"username" => username, "password" => password}})
  end

  defp telegram_callback(conn, claims, link_user_id \\ nil) do
    session = if link_user_id, do: %{"oidc_link_user_id" => link_user_id}, else: %{}

    conn
    |> Plug.Test.init_test_session(session)
    |> Phoenix.Controller.fetch_flash()
    |> Plug.Conn.assign(:ueberauth_auth, telegram_auth(claims))
    |> then(&BecerraWeb.TelegramAuthController.callback(&1, %{"provider" => "telegram"}))
  end

  defp telegram_auth(claims) do
    %Ueberauth.Auth{
      provider: "telegram",
      uid: to_string(claims["id"]),
      info: %Ueberauth.Auth.Info{
        name: claims["name"],
        nickname: claims["preferred_username"]
      },
      extra: %Ueberauth.Auth.Extra{raw_info: claims}
    }
  end

  defp ada_claims, do: %{"id" => 42, "name" => "Ada Lovelace", "preferred_username" => "ada"}

  test "password sign-in sets a session and opens the dashboard", %{conn: conn, user: user} do
    {:ok, _} = Accounts.link_telegram(user, 42)
    conn = sign_in(conn, "pepe", "twelve chars!")
    assert redirected_to(conn) == "/dashboard"

    {:ok, view, _html} = live(conn, ~p"/dashboard")
    assert has_element?(view, "#dashboard-account-name", "Pepe")
  end

  test "wrong credentials are rejected", %{conn: conn} do
    conn = sign_in(conn, "pepe", "wrong password")
    assert redirected_to(conn) == "/login"
    assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Wrong username or password"
  end

  test "the dashboard requires a session", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/login"}}} = live(conn, ~p"/dashboard")
  end

  test "an unlinked account is sent to settings instead of the dashboard", %{conn: conn} do
    conn = sign_in(conn, "pepe", "twelve chars!")

    assert {:error, {:redirect, %{to: "/settings"}}} = live(conn, ~p"/dashboard")
    {:ok, _view, html} = live(conn, ~p"/settings")
    assert html =~ "Link Telegram to open the dashboard"
  end

  test "sign-up creates an account and lands on settings", %{conn: conn} do
    conn =
      post(conn, ~p"/signup", %{
        "user" => %{
          "name" => "New Person",
          "username" => "new_person",
          "password" => "twelve chars!"
        }
      })

    assert redirected_to(conn) == "/settings"
    assert Accounts.get_by_username("new_person")
  end

  test "sign-up re-renders errors", %{conn: conn} do
    conn =
      post(conn, ~p"/signup", %{
        "user" => %{"name" => "", "username" => "x", "password" => "short"}
      })

    html = html_response(conn, 422)
    assert html =~ "Create account"
    assert html =~ "at least 12"
  end

  test "Telegram OIDC signs in an authorized identity and seeds the profile", %{conn: conn} do
    conn = telegram_callback(conn, ada_claims())
    assert redirected_to(conn) == "/dashboard"

    user = Accounts.get_by_telegram_id(42)
    assert %{name: "Ada Lovelace", username: "ada", password_hash: nil} = user

    conn = build_conn() |> Plug.Test.init_test_session(%{"user_id" => user.id})
    {:ok, view, _html} = live(conn, ~p"/dashboard")
    assert has_element?(view, "#dashboard-account-name", "Ada Lovelace")
  end

  test "Telegram OIDC refuses an unauthorized identity", %{conn: conn} do
    conn = telegram_callback(conn, %{"id" => 7777, "name" => "Nobody"})
    assert redirected_to(conn) == "/login"
    assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "not authorized"
    assert Accounts.get_by_telegram_id(7777) == nil
  end

  test "a failed Ueberauth callback is reported without creating an account", %{conn: conn} do
    conn =
      conn
      |> Plug.Test.init_test_session(%{})
      |> Phoenix.Controller.fetch_flash()
      |> Plug.Conn.assign(:ueberauth_failure, %Ueberauth.Failure{})
      |> then(&BecerraWeb.TelegramAuthController.callback(&1, %{"provider" => "telegram"}))

    assert redirected_to(conn) == "/login"
    assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "could not be verified"
    assert Accounts.get_by_telegram_id(42) == nil
  end

  test "an existing account can link Telegram later", %{conn: conn, user: user} do
    assert is_nil(user.telegram_user_id)
    conn = telegram_callback(conn, ada_claims(), user.id)
    assert redirected_to(conn) == "/settings"

    linked = Accounts.get_user!(user.id)
    assert linked.telegram_user_id == 42
    assert :ok == linked |> Accounts.authorized?() |> then(&if(&1, do: :ok, else: :error))
  end

  test "a linked account can manage dashboard tokens and webhooks", %{
    conn: conn,
    dispatcher: dispatcher
  } do
    {:ok, _} = Accounts.link_telegram(Accounts.get_by_username("pepe"), 42)
    conn = sign_in(conn, "pepe", "twelve chars!")

    {:ok, view, html} = live(conn, ~p"/dashboard/forums/#{dispatcher.forum_chat_id}")
    assert html =~ "Forum"

    html =
      view
      |> form("#issue-token-form", %{"name" => "agent"})
      |> render_submit()

    assert html =~ "Copy this now"
    assert [token] = Becerra.DispatcherTokens.list(dispatcher)
    assert token.name == "agent"

    html =
      view
      |> form("#add-webhook-form", %{
        "topic_id" => to_string(Becerra.Dispatch.get_topic(dispatcher, nil).id),
        "url" => "https://agent.example/hooks"
      })
      |> render_submit()

    assert html =~ "agent.example/hooks"
    assert [subscription] = Becerra.Webhooks.list(dispatcher)
    assert subscription.state == :active
  end
end
