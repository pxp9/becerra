defmodule Becerra.Dispatch.Topic do
  @moduledoc "A Telegram forum topic. General uses a nil thread identifier."

  use Ecto.Schema
  import Ecto.Changeset

  alias Becerra.Dispatch.NotificationDispatcher

  schema "topics" do
    field :name, :string
    field :telegram_thread_id, :integer
    belongs_to :dispatcher, NotificationDispatcher

    timestamps(type: :utc_datetime)
  end

  def general_changeset(%NotificationDispatcher{id: dispatcher_id}) do
    %__MODULE__{dispatcher_id: dispatcher_id}
    |> change(name: "General")
    |> validate_database_constraints()
  end

  def changeset(topic, attrs) do
    topic
    |> cast(attrs, [:name, :telegram_thread_id])
    |> update_change(:name, &String.trim/1)
    |> validate_required([:name, :telegram_thread_id])
    |> validate_length(:name, max: 128)
    |> validate_number(:telegram_thread_id, greater_than: 1)
    |> validate_database_constraints()
  end

  defp validate_database_constraints(changeset) do
    changeset
    |> foreign_key_constraint(:dispatcher_id)
    |> unique_constraint([:dispatcher_id, :telegram_thread_id])
    |> check_constraint(:telegram_thread_id, name: :ordinary_telegram_thread_id)
  end
end
