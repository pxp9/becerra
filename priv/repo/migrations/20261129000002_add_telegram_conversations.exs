defmodule Becerra.Repo.Migrations.AddTelegramConversations do
  use Ecto.Migration

  def up do
    create table(:telegram_conversations) do
      add :actor_id, :bigint, null: false
      add :chat_id, :bigint, null: false
      add :thread_id, :bigint, null: false
      add :step, :string, null: false
      add :revision, :bigint, null: false
      add :data, :map, null: false
      add :expires_at, :utc_datetime_usec, null: false
    end

    # Both indexes are on the new, empty conversation table.
    # excellent_migrations:safety-assured-for-this-file index_not_concurrently
    create unique_index(:telegram_conversations, [:actor_id, :chat_id, :thread_id])
    create index(:telegram_conversations, [:expires_at])
  end

  def down do
    # Rollback removes only the conversation table introduced above.
    # excellent_migrations:safety-assured-for-next-line table_dropped
    drop table(:telegram_conversations)
  end
end
