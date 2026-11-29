defmodule Becerra.Status do
  @moduledoc "Instance-wide counters for the owner's /status command and the dashboard."

  import Ecto.Query

  alias Becerra.Dispatch.{NotificationDispatcher, Topic}
  alias Becerra.Feeds
  alias Becerra.Feeds.{Entry, Feed}
  alias Becerra.Repo
  alias Becerra.Telegram.Delivery, as: TelegramDelivery
  alias Becerra.Webhooks.Delivery, as: WebhookDelivery

  def summary do
    %{
      dispatchers: Repo.aggregate(NotificationDispatcher, :count),
      topics: Repo.aggregate(Topic, :count),
      feeds_enabled: length(Feeds.pollable_feed_ids()),
      feeds_failing: Repo.aggregate(from(f in Feed, where: not is_nil(f.last_error)), :count),
      entries: Repo.aggregate(Entry, :count),
      telegram_uncertain:
        Repo.aggregate(from(d in TelegramDelivery, where: d.state == :uncertain), :count),
      telegram_failed:
        Repo.aggregate(from(d in TelegramDelivery, where: d.state == :failed), :count),
      telegram_pending:
        Repo.aggregate(from(d in TelegramDelivery, where: d.state == :pending), :count),
      webhooks_failed:
        Repo.aggregate(from(d in WebhookDelivery, where: d.state == :failed), :count),
      webhooks_pending:
        Repo.aggregate(from(d in WebhookDelivery, where: d.state == :pending), :count),
      webhook_subscriptions: Repo.aggregate(Becerra.Webhooks.Subscription, :count)
    }
  end

  @doc "Feeds currently failing, newest failure first."
  def failing_feeds(limit \\ 5) do
    Repo.all(
      from feed in Feed,
        where: not is_nil(feed.last_error),
        order_by: [desc: feed.last_error_at],
        limit: ^limit,
        select: %{id: feed.id, error: feed.last_error, at: feed.last_error_at}
    )
  end
end
