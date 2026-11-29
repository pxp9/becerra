defmodule Becerra.Repo.Migrations.AddFeedIngestion do
  use Ecto.Migration

  # The indexes are on new, empty tables. The foreign keys validate no existing source rows.
  # excellent_migrations:safety-assured-for-this-file index_not_concurrently column_reference_added

  def up do
    alter table(:feeds) do
      add :last_fetched_at, :utc_datetime_usec
      add :etag, :text
    end

    create table(:feed_entries) do
      add :feed_id, references(:feeds, on_delete: :delete_all), null: false
      add :fingerprint, :binary, null: false
      add :title, :text
      add :url, :text
      add :published_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:feed_entries, [:feed_id, :fingerprint])

    create table(:topic_events) do
      add :entry_id, references(:feed_entries, on_delete: :delete_all), null: false
      add :topic_id, references(:topics, on_delete: :delete_all), null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:topic_events, [:entry_id, :topic_id])
    create index(:topic_events, [:topic_id, :id])
  end

  def down do
    # Explicit rollback removes only the tables and columns introduced by up/0.
    # excellent_migrations:safety-assured-for-this-file table_dropped column_removed
    drop table(:topic_events)
    drop table(:feed_entries)

    alter table(:feeds) do
      remove :etag
      remove :last_fetched_at
    end
  end
end
