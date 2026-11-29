defmodule Becerra.Accounts.User do
  @moduledoc "A dashboard account, optionally linked to a Telegram identity."

  use Ecto.Schema
  import Ecto.Changeset

  alias Becerra.Accounts.Password

  @username_format ~r/\A[a-z0-9_]{3,32}\z/
  @min_password 12

  @derive {Inspect, except: [:password_hash]}
  schema "users" do
    field :name, :string
    field :username, :string
    field :password_hash, :string, redact: true
    field :password, :string, virtual: true, redact: true
    field :telegram_user_id, :integer
    timestamps(type: :utc_datetime_usec)
  end

  @doc "Registration with a password. The account stays unverified until Telegram is linked."
  def registration_changeset(user, attrs) do
    user
    |> cast(attrs, [:name, :username, :password])
    |> update_change(:name, &String.trim/1)
    |> update_change(:username, &normalize_username/1)
    |> validate_required([:name, :username, :password])
    |> validate_length(:name, min: 1, max: 80)
    |> validate_format(:username, @username_format,
      message: "must be 3-32 lowercase letters, digits, or underscores"
    )
    |> validate_length(:password, min: @min_password, max: 256)
    |> put_password_hash()
    |> unique_constraint(:username)
  end

  @doc "Profile fields only; username changes are still validated."
  def profile_changeset(user, attrs) do
    user
    |> cast(attrs, [:name, :username])
    |> update_change(:name, &String.trim/1)
    |> update_change(:username, &normalize_username/1)
    |> validate_required([:name, :username])
    |> validate_length(:name, min: 1, max: 80)
    |> validate_format(:username, @username_format,
      message: "must be 3-32 lowercase letters, digits, or underscores"
    )
    |> unique_constraint(:username)
  end

  @doc "OIDC-created accounts: name and username come from Telegram, no password yet."
  def telegram_changeset(user, attrs) do
    user
    |> cast(attrs, [:name, :username, :telegram_user_id])
    |> update_change(:name, &String.trim/1)
    |> update_change(:username, &normalize_username/1)
    |> validate_required([:name, :username, :telegram_user_id])
    |> validate_length(:name, min: 1, max: 80)
    |> validate_format(:username, @username_format,
      message: "must be 3-32 lowercase letters, digits, or underscores"
    )
    |> unique_constraint(:username)
    |> unique_constraint(:telegram_user_id)
    |> check_constraint(:telegram_user_id, name: :positive_telegram_user_id)
  end

  @doc "Sets or clears (nil) the linked Telegram identity."
  def telegram_link_changeset(user, telegram_user_id) do
    user
    |> change(telegram_user_id: telegram_user_id)
    |> validate_required([:telegram_user_id])
    |> unique_constraint(:telegram_user_id,
      message: "is already linked to another dashboard account"
    )
    |> check_constraint(:telegram_user_id, name: :positive_telegram_user_id)
  end

  def password_changeset(user, password) do
    user
    |> change()
    |> put_change(:password, password)
    |> validate_length(:password, min: @min_password, max: 256)
    |> put_password_hash()
  end

  def normalize_username(nil), do: nil

  def normalize_username(value) do
    value |> to_string() |> String.trim() |> String.downcase()
  end

  defp put_password_hash(changeset) do
    case get_change(changeset, :password) do
      nil -> changeset
      password -> put_change(changeset, :password_hash, Password.hash(password))
    end
  end
end
