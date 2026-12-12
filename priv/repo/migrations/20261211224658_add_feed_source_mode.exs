defmodule Becerra.Repo.Migrations.AddFeedSourceMode do
  use Ecto.Migration

  def up do
    # Nullable columns; the static default is metadata-only on Postgres 11+.
    alter table(:feeds) do
      # excellent_migrations:safety-assured-for-next-line column_added_with_default
      add :source_type, :string, null: false, default: "feed"
      add :link_selector, :string
      add :link_template, :string
    end
  end

  def down do
    alter table(:feeds) do
      # Rollback discards only the columns introduced above.
      # excellent_migrations:safety-assured-for-next-line column_removed
      remove :source_type

      # excellent_migrations:safety-assured-for-next-line column_removed
      remove :link_selector

      # excellent_migrations:safety-assured-for-next-line column_removed
      remove :link_template
    end
  end
end
