defmodule Becerra.Repo.Migrations.AddUserAccounts do
  use Ecto.Migration

  # Both indexes and check constraints are on the new, empty user table.
  # excellent_migrations:safety-assured-for-this-file index_not_concurrently check_constraint_added

  def up do
    create table(:users) do
      add :name, :string, size: 80, null: false
      add :username, :string, size: 32, null: false
      add :password_hash, :text
      add :telegram_user_id, :bigint
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:users, [:username])
    # Multiple NULLs stay allowed: only linked accounts have a Telegram ID.
    create unique_index(:users, [:telegram_user_id])

    create constraint(:users, :positive_telegram_user_id,
             check: "telegram_user_id IS NULL OR telegram_user_id > 0"
           )

    create constraint(:users, :credential_present,
             check: "password_hash IS NOT NULL OR telegram_user_id IS NOT NULL"
           )
  end

  def down do
    # Rollback removes only the table created above.
    # excellent_migrations:safety-assured-for-next-line table_dropped
    drop table(:users)
  end
end
