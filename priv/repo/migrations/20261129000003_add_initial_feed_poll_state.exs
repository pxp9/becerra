defmodule Becerra.Repo.Migrations.AddInitialFeedPollState do
  use Ecto.Migration

  def up do
    # Existing subscriptions keep nil so deploying the change does not replay them.
    alter table(:dispatcher_feeds) do
      add :initial_pending_at, :utc_datetime_usec
    end
  end

  def down do
    alter table(:dispatcher_feeds) do
      # The rollback only discards the pending marker introduced by this migration.
      # excellent_migrations:safety-assured-for-next-line column_removed
      remove :initial_pending_at
    end
  end
end
