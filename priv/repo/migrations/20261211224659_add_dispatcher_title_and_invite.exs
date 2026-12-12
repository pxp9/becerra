defmodule Becerra.Repo.Migrations.AddDispatcherTitleAndInvite do
  use Ecto.Migration

  def up do
    # Nullable columns without defaults: metadata-only change, no table rewrite.
    alter table(:notification_dispatchers) do
      add :title, :string
      add :invite_url, :string
    end
  end

  def down do
    alter table(:notification_dispatchers) do
      # Rollback discards only the columns introduced above.
      # excellent_migrations:safety-assured-for-next-line column_removed
      remove :title

      # excellent_migrations:safety-assured-for-next-line column_removed
      remove :invite_url
    end
  end
end
