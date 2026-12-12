defmodule BecerraWeb.UsersTest do
  use BecerraWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Becerra.Accounts
  alias Becerra.Authorization

  setup do
    {:ok, :authorized} = Authorization.authorize(999, 42)

    {:ok, owner} =
      Accounts.register(%{name: "Owner", username: "owner", password: "twelve chars!"})

    {:ok, _} = Accounts.link_telegram(owner, 999)

    {:ok, member} =
      Accounts.register(%{name: "Member", username: "member", password: "twelve chars!"})

    {:ok, _} = Accounts.link_telegram(member, 42)

    %{owner: owner, member: member}
  end

  test "the main menu links to the authorized users page", ctx do
    {:ok, view, _html} = live(signed_in_conn(ctx.owner), ~p"/dashboard/users")

    assert has_element?(view, "#nav-users[href='/dashboard/users']")
  end

  test "the owner can authorize and revoke users", ctx do
    {:ok, view, _html} = live(signed_in_conn(ctx.owner), ~p"/dashboard/users")

    assert has_element?(view, "#owner-card")
    assert has_element?(view, "#authorized-user-42")

    view
    |> form("#authorize-user-form", %{"telegram_user_id" => "12345"})
    |> render_submit()

    assert has_element?(view, "#authorized-user-12345")
    assert {:ok, users} = Authorization.list(999)
    assert Enum.sort(users) == [42, 12_345]

    view |> element("#revoke-user-12345") |> render_click()

    refute has_element?(view, "#authorized-user-12345")
    assert {:ok, [42]} = Authorization.list(999)
  end

  test "an invalid user id is rejected without changing the list", ctx do
    {:ok, view, _html} = live(signed_in_conn(ctx.owner), ~p"/dashboard/users")

    html =
      view
      |> form("#authorize-user-form", %{"telegram_user_id" => "not-a-number"})
      |> render_submit()

    assert html =~ "valid Telegram user ID"
    assert {:ok, [42]} = Authorization.list(999)
  end

  test "a non-owner sees an owner-only state", ctx do
    {:ok, view, _html} = live(signed_in_conn(ctx.member), ~p"/dashboard/users")

    assert has_element?(view, "#users-not-authorized")
    refute has_element?(view, "#authorize-user-form")
  end

  defp signed_in_conn(user) do
    build_conn() |> Plug.Test.init_test_session(%{"user_id" => user.id})
  end
end
