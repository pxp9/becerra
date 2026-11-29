defmodule Becerra.Repo.Migrations.AddFeedFetchErrors do
  use Ecto.Migration

  def up do
    # Nullable columns without defaults: metadata-only change, no table rewrite.
    alter table(:feeds) do
      add :last_error, :text
      add :last_error_at, :utc_datetime_usec
    end
  end

  def down do
    alter table(:feeds) do
      # Rollback discards only the columns introduced above.
      # excellent_migrations:safety-assured-for-next-line column_removed
      remove :last_error
    end

    alter table(:feeds) do
      # excellent_migrations:safety-assured-for-next-line column_removed
      remove :last_error_at
    end
  end
end
