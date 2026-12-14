defmodule Becerra.Repo.Migrations.AddDispatcherFeedLinkTemplate do
  use Ecto.Migration

  def up do
    alter table(:dispatcher_feeds) do
      add :link_template, :text
    end

    # Preserve existing Telegram links, then let each forum edit its own copy.
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute """
    UPDATE dispatcher_feeds AS source
    SET link_template = feed.link_template
    FROM feeds AS feed
    WHERE source.feed_id = feed.id AND feed.link_template IS NOT NULL
    """
  end

  def down do
    alter table(:dispatcher_feeds) do
      # excellent_migrations:safety-assured-for-next-line column_removed
      remove :link_template
    end
  end
end
