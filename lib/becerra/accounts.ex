defmodule Becerra.Accounts do
  @moduledoc """
  Dashboard accounts.

  There are two ways in: a username/password account, and Telegram OpenID Connect.
  A password account becomes usable once it is linked to an authorized Telegram
  identity, because every group is owned by a Telegram user.
  """

  import Ecto.Query

  alias Becerra.Accounts.{Password, User}
  alias Becerra.Authorization
  alias Becerra.Repo

  @doc "Registers a password account. It stays unusable until Telegram is linked."
  def register(attrs) do
    %User{}
    |> User.registration_changeset(attrs)
    |> Repo.insert()
  end

  def change_registration(attrs \\ %{}), do: User.registration_changeset(%User{}, attrs)
  def change_profile(%User{} = user), do: User.profile_changeset(user, %{})

  @doc "Returns the account for valid credentials, or nil."
  def authenticate(username, password) when is_binary(username) and is_binary(password) do
    case Repo.get_by(User, username: User.normalize_username(username)) do
      %User{password_hash: hash} = user when is_binary(hash) ->
        if Password.verify(password, hash), do: {:ok, user}, else: :error

      _missing ->
        # Equalize timing a little when the user does not exist or has no password.
        Password.verify(password, dummy_hash())
        :error
    end
  end

  def authenticate(_username, _password), do: :error

  def get_user(id), do: Repo.get(User, id)
  def get_user!(id), do: Repo.get!(User, id)

  def get_by_username(username),
    do: Repo.get_by(User, username: User.normalize_username(username))

  def get_by_telegram_id(id) when is_integer(id), do: Repo.get_by(User, telegram_user_id: id)
  def get_by_telegram_id(_id), do: nil

  @doc "An account may use the dashboard only when its Telegram identity is authorized."
  def authorized?(%User{telegram_user_id: nil}), do: false

  def authorized?(%User{telegram_user_id: id}),
    do: is_integer(id) and Authorization.actor_allowed?(id)

  def update_profile(%User{} = user, attrs),
    do: user |> User.profile_changeset(attrs) |> Repo.update()

  def change_password(%User{} = user, password) do
    user |> User.password_changeset(password) |> Repo.update()
  end

  @doc "Links an authorized Telegram identity to an existing account."
  def link_telegram(%User{} = user, telegram_user_id) do
    if Authorization.actor_allowed?(telegram_user_id) do
      user |> User.telegram_link_changeset(telegram_user_id) |> Repo.update()
    else
      {:error, :telegram_not_authorized}
    end
  end

  @doc """
  Signs in with verified Telegram claims, creating the account on first use.

  The name and username are seeded from Telegram but remain editable afterwards.
  """
  def upsert_from_telegram(claims) do
    with {:ok, telegram_id} <- telegram_id(claims),
         :ok <- require_actor_allowed(telegram_id) do
      find_or_create_user(claims, telegram_id)
    else
      {:error, reason} -> {:error, reason}
    end
  end

  defp require_actor_allowed(telegram_id) do
    if Authorization.actor_allowed?(telegram_id),
      do: :ok,
      else: {:error, :telegram_not_authorized}
  end

  defp find_or_create_user(claims, telegram_id) do
    case get_by_telegram_id(telegram_id) do
      %User{} = user ->
        {:ok, user}

      nil ->
        %User{}
        |> User.telegram_changeset(%{
          name: display_name(claims, telegram_id),
          username: available_username(claims),
          telegram_user_id: telegram_id
        })
        |> Repo.insert()
    end
  end

  defp telegram_id(claims) do
    case claims["id"] || claims["sub"] do
      id when is_integer(id) and id > 0 -> {:ok, id}
      id when is_binary(id) -> parse_id(id)
      _missing -> {:error, :missing_telegram_id}
    end
  end

  defp parse_id(value) do
    case Integer.parse(value) do
      {id, ""} when id > 0 -> {:ok, id}
      _invalid -> {:error, :missing_telegram_id}
    end
  end

  defp display_name(claims, telegram_id) do
    [claims["name"], claims["given_name"]]
    |> Enum.find(&(is_binary(&1) and String.trim(&1) != ""))
    |> case do
      nil -> "Telegram user #{telegram_id}"
      name -> String.slice(name, 0, 80)
    end
  end

  defp available_username(claims) do
    base =
      [claims["preferred_username"], claims["username"]]
      |> Enum.find(&(is_binary(&1) and &1 != ""))
      |> case do
        nil -> "user"
        handle -> handle
      end
      |> User.normalize_username()
      |> String.replace(~r/[^a-z0-9_]/, "_")
      |> String.slice(0, 24)
      |> String.trim("_")

    base = if String.length(base) >= 3, do: base, else: "user_" <> base
    first_available(base, 0)
  end

  defp first_available(base, attempt) when attempt < 6 do
    candidate =
      if attempt == 0,
        do: base,
        else: String.slice(base, 0, 26) <> "_" <> random_suffix()

    if User |> where([u], u.username == ^candidate) |> Repo.exists?(),
      do: first_available(base, attempt + 1),
      else: candidate
  end

  defp first_available(base, _attempt), do: String.slice(base, 0, 24) <> "_" <> random_suffix()

  defp random_suffix, do: Base.encode16(:crypto.strong_rand_bytes(2), case: :lower)

  defp dummy_hash, do: Password.hash("not-a-real-password-placeholder")
end
