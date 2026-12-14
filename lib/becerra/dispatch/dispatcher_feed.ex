defmodule Becerra.Dispatch.DispatcherFeed do
  @moduledoc "Enables a shared feed for a dispatcher, even before any routing rules exist."

  use Ecto.Schema
  import Ecto.Changeset

  alias Becerra.Dispatch.NotificationDispatcher
  alias Becerra.Feeds.Feed

  schema "dispatcher_feeds" do
    belongs_to :dispatcher, NotificationDispatcher
    belongs_to :feed, Feed
    field :initial_pending_at, :utc_datetime_usec
    field :link_template, :string
    has_many :routing_rules, Becerra.Dispatch.RoutingRule

    timestamps(type: :utc_datetime)
  end

  def link_template_changeset(source, template) do
    source
    |> cast(%{link_template: template}, [:link_template])
    |> Feed.validate_link_template()
  end

  def changeset(dispatcher_feed, attrs) do
    dispatcher_feed
    |> cast(attrs, [:dispatcher_id, :feed_id])
    |> validate_required([:dispatcher_id, :feed_id])
    |> foreign_key_constraint(:dispatcher_id)
    |> foreign_key_constraint(:feed_id)
    |> unique_constraint([:dispatcher_id, :feed_id])
  end
end
