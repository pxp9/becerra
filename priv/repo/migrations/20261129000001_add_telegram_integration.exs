defmodule Becerra.Repo.Migrations.AddTelegramIntegration do
  use Ecto.Migration

  # The foreign key and indexes are installed on a new, empty delivery table.
  # excellent_migrations:safety-assured-for-this-file column_reference_added index_not_concurrently

  def up do
    create table(:telegram_poll_cursors, primary_key: false) do
      add :id, :integer, primary_key: true
      add :last_update_id, :bigint, null: false
      add :updated_at, :utc_datetime_usec, null: false
    end

    create table(:telegram_deliveries) do
      add :topic_event_id, references(:topic_events, on_delete: :delete_all), null: false
      add :state, :string, null: false
      add :message_id, :bigint
      add :error_reason, :text
      add :delivered_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:telegram_deliveries, [:topic_event_id])
    create index(:telegram_deliveries, [:state, :updated_at])
  end

  def down do
    # Explicit rollback drops only the tables created above.
    # excellent_migrations:safety-assured-for-this-file table_dropped
    drop table(:telegram_deliveries)
    drop table(:telegram_poll_cursors)
  end
end
