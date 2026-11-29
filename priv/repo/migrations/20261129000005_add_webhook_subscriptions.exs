defmodule Becerra.Repo.Migrations.AddWebhookSubscriptions do
  use Ecto.Migration

  # References, indexes, and the check constraint are installed on new, empty tables.
  # excellent_migrations:safety-assured-for-this-file column_reference_added index_not_concurrently check_constraint_added

  def up do
    create table(:dispatcher_api_tokens) do
      add :dispatcher_id, references(:notification_dispatchers, on_delete: :delete_all),
        null: false

      add :name, :string, size: 80, null: false
      add :token_digest, :binary, null: false
      add :created_by_telegram_id, :bigint, null: false
      add :revoked_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:dispatcher_api_tokens, [:token_digest])
    create index(:dispatcher_api_tokens, [:dispatcher_id])

    create table(:webhook_subscriptions) do
      add :dispatcher_id, :bigint, null: false

      add :topic_id,
          references(:topics, with: [dispatcher_id: :dispatcher_id], on_delete: :delete_all),
          null: false

      add :url, :text, null: false
      add :secret, :binary, null: false
      add :state, :string, null: false, default: "active"
      add :created_by_telegram_id, :bigint, null: false
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:webhook_subscriptions, [:topic_id, :url])
    create index(:webhook_subscriptions, [:topic_id])

    create constraint(:webhook_subscriptions, :https_webhook_url, check: "url LIKE 'https://%'")

    create constraint(:webhook_subscriptions, :known_state,
             check: "state IN ('active', 'paused')"
           )

    create table(:webhook_deliveries) do
      add :subscription_id, references(:webhook_subscriptions, on_delete: :delete_all),
        null: false

      add :topic_event_id, references(:topic_events, on_delete: :delete_all), null: false
      add :state, :string, null: false, default: "pending"
      add :attempts, :integer, null: false, default: 0
      add :last_status, :integer
      add :last_error, :text
      add :delivered_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:webhook_deliveries, [:subscription_id, :topic_event_id])
    create index(:webhook_deliveries, [:state, :updated_at])
  end

  def down do
    # Rollback removes only the tables created above.
    # excellent_migrations:safety-assured-for-this-file table_dropped
    drop table(:webhook_deliveries)
    drop table(:webhook_subscriptions)
    drop table(:dispatcher_api_tokens)
  end
end
