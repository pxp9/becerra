defmodule Becerra.Repo.Migrations.CreateDispatchRouting do
  use Ecto.Migration

  # Indexes, references, and constraints are installed on tables created empty here.
  # excellent_migrations:safety-assured-for-this-file index_not_concurrently column_reference_added check_constraint_added

  def up do
    create table(:notification_dispatchers) do
      add :owner_telegram_id, :bigint, null: false
      add :forum_chat_id, :bigint, null: false
      timestamps(type: :utc_datetime)
    end

    create unique_index(:notification_dispatchers, [:forum_chat_id])
    create index(:notification_dispatchers, [:owner_telegram_id])

    create table(:topics) do
      add :dispatcher_id, references(:notification_dispatchers, on_delete: :delete_all),
        null: false

      add :name, :string, size: 128, null: false
      # General is the only topic sent to without a message_thread_id.
      add :telegram_thread_id, :bigint
      timestamps(type: :utc_datetime)
    end

    create unique_index(:topics, [:dispatcher_id, :telegram_thread_id], nulls_distinct: false)
    create unique_index(:topics, [:id, :dispatcher_id])
    create constraint(:topics, :ordinary_telegram_thread_id, check: "telegram_thread_id > 1")

    create table(:feeds) do
      add :url, :text, null: false
      timestamps(type: :utc_datetime)
    end

    create unique_index(:feeds, [:url])

    create table(:dispatcher_feeds) do
      add :dispatcher_id, references(:notification_dispatchers, on_delete: :delete_all),
        null: false

      add :feed_id, references(:feeds, on_delete: :delete_all), null: false
      timestamps(type: :utc_datetime)
    end

    create unique_index(:dispatcher_feeds, [:dispatcher_id, :feed_id])
    create unique_index(:dispatcher_feeds, [:id, :dispatcher_id])
    create index(:dispatcher_feeds, [:feed_id])

    create table(:routing_rules) do
      add :dispatcher_id, :bigint, null: false

      add :dispatcher_feed_id,
          references(:dispatcher_feeds,
            with: [dispatcher_id: :dispatcher_id],
            on_delete: :delete_all
          ),
          null: false

      add :topic_id, references(:topics, with: [dispatcher_id: :dispatcher_id]), null: false
      add :match_kind, :string, null: false
      add :match_text, :string
      timestamps(type: :utc_datetime)
    end

    create index(:routing_rules, [:dispatcher_feed_id])
    create index(:routing_rules, [:topic_id])

    create constraint(:routing_rules, :valid_match,
             check: """
             (match_kind = 'all' AND match_text IS NULL) OR
             (match_kind = 'title_contains' AND match_text IS NOT NULL AND length(btrim(match_text)) > 0)
             """
           )
  end

  def down do
    # Explicit rollback drops only the tables created by up/0.
    # excellent_migrations:safety-assured-for-this-file table_dropped
    drop table(:routing_rules)
    drop table(:dispatcher_feeds)
    drop table(:feeds)
    drop table(:topics)
    drop table(:notification_dispatchers)
  end
end
