defmodule Becerra.Authorization do
  @moduledoc """
  Decides who may administer this bot instance.

  The instance owner comes from the `BOT_OWNER` environment variable and is always
  allowed. Everyone else must be explicitly authorized in the database; the default
  is deny, including for group administrators.
  """

  import Ecto.Query

  alias Becerra.Repo
  alias Becerra.Telegram.AuthorizedUser

  def owner_id do
    Application.get_env(:becerra, __MODULE__, [])[:owner_telegram_id]
  end

  def owner?(user_id), do: is_integer(user_id) and user_id == owner_id()

  @doc "True for the configured owner or a user explicitly authorized in the database."
  def actor_allowed?(user_id) when is_integer(user_id) and user_id > 0 do
    owner?(user_id) or authorized?(user_id)
  end

  def actor_allowed?(_user_id), do: false

  def authorized?(user_id) when is_integer(user_id) and user_id > 0 do
    AuthorizedUser |> where([user], user.telegram_user_id == ^user_id) |> Repo.exists?()
  end

  def authorized?(_user_id), do: false

  @doc "Authorizes another Telegram user. Only the instance owner may do this."
  def authorize(actor_id, user_id) do
    with :ok <- require_owner(actor_id),
         :ok <- validate_target(user_id) do
      if authorized?(user_id) do
        {:ok, :already_authorized}
      else
        insert_authorization(actor_id, user_id)
      end
    end
  end

  @doc "Revokes a user. Only the instance owner may do this; the owner is always allowed."
  def revoke(actor_id, user_id) do
    with :ok <- require_owner(actor_id),
         :ok <- validate_target(user_id) do
      {count, _} =
        AuthorizedUser
        |> where([user], user.telegram_user_id == ^user_id)
        |> Repo.delete_all()

      if count > 0, do: Becerra.Stats.notify_changed()
      {:ok, if(count > 0, do: :revoked, else: :not_authorized)}
    end
  end

  @doc "Authorized users, newest first. Only the instance owner may list them."
  def list(actor_id) do
    case require_owner(actor_id) do
      :ok ->
        {:ok,
         AuthorizedUser
         |> order_by([user], desc: user.inserted_at)
         |> select([user], user.telegram_user_id)
         |> Repo.all()}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp insert_authorization(actor_id, user_id) do
    %AuthorizedUser{}
    |> AuthorizedUser.changeset(%{
      telegram_user_id: user_id,
      authorized_by_telegram_id: actor_id
    })
    |> Repo.insert()
    |> case do
      {:ok, _user} ->
        Becerra.Stats.notify_changed()
        {:ok, :authorized}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  defp require_owner(actor_id) do
    if owner?(actor_id), do: :ok, else: {:error, :owner_only}
  end

  defp validate_target(user_id) do
    cond do
      not (is_integer(user_id) and user_id > 0) -> {:error, :usage}
      owner?(user_id) -> {:error, :owner_is_implicit}
      true -> :ok
    end
  end
end
