defmodule Becerra.Repo.Migrations.AddTelegramAuthorizations do
  use Ecto.Migration

  def up do
    create table(:telegram_authorized_users) do
      add :telegram_user_id, :bigint, null: false
      add :authorized_by_telegram_id, :bigint, null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    # The unique index and check constraint are on the new, empty authorization table.
    # excellent_migrations:safety-assured-for-this-file index_not_concurrently check_constraint_added
    create unique_index(:telegram_authorized_users, [:telegram_user_id])

    create constraint(:telegram_authorized_users, :positive_telegram_user_id,
             check: "telegram_user_id > 0"
           )
  end

  def down do
    # Rollback removes only the authorization table introduced above.
    # excellent_migrations:safety-assured-for-next-line table_dropped
    drop table(:telegram_authorized_users)
  end
end
