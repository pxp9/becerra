defmodule Becerra.AccountsTest do
  use Becerra.DataCase, async: false

  alias Becerra.Accounts
  alias Becerra.Accounts.{Password, User}
  alias Becerra.Authorization
  alias Becerra.Repo

  setup do
    {:ok, :authorized} = Authorization.authorize(999, 42)
    :ok
  end

  test "passwords are hashed with PBKDF2 and verify only the right secret" do
    {:ok, user} =
      Accounts.register(%{name: "Pepe", username: "Pepe_Dev", password: "correct horse battery"})

    assert user.username == "pepe_dev"
    assert is_binary(user.password_hash)
    refute user.password_hash =~ "correct horse"
    assert Password.verify("correct horse battery", user.password_hash)
    refute Password.verify("nope", user.password_hash)
    refute Password.verify("correct horse battery", "garbage")
  end

  test "registration validates password length, username shape, and uniqueness" do
    assert {:error, changeset} =
             Accounts.register(%{name: "A", username: "ab", password: "short"})

    assert %{username: [_], password: [_]} = errors_on(changeset)

    assert {:error, changeset} =
             Accounts.register(%{name: "A", username: "bad name!", password: "long enough pass"})

    assert %{username: [_]} = errors_on(changeset)

    {:ok, _user} =
      Accounts.register(%{name: "A", username: "taken", password: "long enough pass"})

    assert {:error, changeset} =
             Accounts.register(%{name: "B", username: "TAKEN", password: "long enough pass"})

    assert %{username: ["has already been taken"]} = errors_on(changeset)
  end

  test "authentication returns the account only for the right password" do
    {:ok, user} =
      Accounts.register(%{name: "A", username: "login_user", password: "twelve chars!"})

    assert {:ok, %User{id: id}} = Accounts.authenticate("LOGIN_USER", "twelve chars!")
    assert id == user.id
    assert :error = Accounts.authenticate("login_user", "wrong password")
    assert :error = Accounts.authenticate("missing", "twelve chars!")
    assert :error = Accounts.authenticate(nil, "twelve chars!")
  end

  test "a password account is unusable until an authorized Telegram identity is linked" do
    {:ok, user} = Accounts.register(%{name: "A", username: "pending", password: "twelve chars!"})
    refute Accounts.authorized?(user)

    assert {:error, :telegram_not_authorized} = Accounts.link_telegram(user, 7777)

    {:ok, linked} = Accounts.link_telegram(user, 42)
    assert linked.telegram_user_id == 42
    assert Accounts.authorized?(linked)
  end

  test "a Telegram identity cannot be linked to two accounts" do
    {:ok, first} = Accounts.register(%{name: "A", username: "first", password: "twelve chars!"})
    {:ok, second} = Accounts.register(%{name: "B", username: "second", password: "twelve chars!"})

    {:ok, _} = Accounts.link_telegram(first, 42)
    assert {:error, changeset} = Accounts.link_telegram(second, 42)
    assert %{telegram_user_id: [_]} = errors_on(changeset)
  end

  test "Telegram sign-in seeds an editable profile and reuses the account" do
    claims = %{"id" => 42, "name" => "Ada Lovelace", "preferred_username" => "ada"}

    assert {:ok, user} = Accounts.upsert_from_telegram(claims)
    assert %User{telegram_user_id: 42, name: "Ada Lovelace", username: "ada"} = user
    assert is_nil(user.password_hash)

    assert {:ok, same} = Accounts.upsert_from_telegram(claims)
    assert same.id == user.id

    assert {:ok, renamed} = Accounts.update_profile(user, %{name: "Ada L", username: "ada_l"})
    assert %User{name: "Ada L", username: "ada_l", telegram_user_id: 42} = renamed
  end

  test "Telegram usernames collide safely and unauthorized identities are refused" do
    {:ok, _taken} =
      Accounts.register(%{name: "X", username: "ada", password: "twelve chars!"})

    {:ok, user} =
      Accounts.upsert_from_telegram(%{"id" => 42, "name" => "Ada", "preferred_username" => "ada"})

    assert user.username != "ada"
    assert String.starts_with?(user.username, "ada_")

    assert {:error, :telegram_not_authorized} =
             Accounts.upsert_from_telegram(%{"id" => 7777, "name" => "Nobody"})

    assert {:error, :telegram_not_authorized} =
             Accounts.upsert_from_telegram(%{"id" => 8888})

    assert Repo.aggregate(User, :count) == 2
  end

  test "Telegram claims with a string subject are parsed, malformed ones rejected" do
    assert {:ok, %User{telegram_user_id: 42}} =
             Accounts.upsert_from_telegram(%{"sub" => "42", "name" => "Ada"})

    assert {:error, :missing_telegram_id} =
             Accounts.upsert_from_telegram(%{"sub" => "not-a-number"})
  end

  test "profile edits keep the username unique" do
    {:ok, user} = Accounts.register(%{name: "A", username: "one", password: "twelve chars!"})
    {:ok, _other} = Accounts.register(%{name: "B", username: "two", password: "twelve chars!"})

    assert {:error, changeset} = Accounts.update_profile(user, %{name: "A", username: "two"})
    assert %{username: ["has already been taken"]} = errors_on(changeset)
  end
end
