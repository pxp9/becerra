defmodule Becerra.Telegram.AuthorizedUser do
  @moduledoc "A Telegram account explicitly permitted to manage this bot instance."

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:telegram_user_id, :integer, autogenerate: false}
  schema "telegram_authorized_users" do
    field :authorized_by_telegram_id, :integer
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  def changeset(user, attrs) do
    user
    |> cast(attrs, [:telegram_user_id, :authorized_by_telegram_id])
    |> validate_required([:telegram_user_id, :authorized_by_telegram_id])
    |> validate_number(:telegram_user_id, greater_than: 0)
    |> check_constraint(:telegram_user_id, name: :positive_telegram_user_id)
  end
end
