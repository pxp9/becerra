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
      dispatchers: NotificationDispatcher |> Repo.aggregate(:count),
      topics: Topic |> Repo.aggregate(:count),
      feeds_enabled: length(Feeds.pollable_feed_ids()),
      feeds_failing: Feed |> where([f], not is_nil(f.last_error)) |> Repo.aggregate(:count),
      entries: Entry |> Repo.aggregate(:count),
      telegram_uncertain:
        TelegramDelivery |> where([d], d.state == :uncertain) |> Repo.aggregate(:count),
      telegram_failed:
        TelegramDelivery |> where([d], d.state == :failed) |> Repo.aggregate(:count),
      telegram_pending:
        TelegramDelivery |> where([d], d.state == :pending) |> Repo.aggregate(:count),
      webhooks_failed:
        WebhookDelivery |> where([d], d.state == :failed) |> Repo.aggregate(:count),
      webhooks_pending:
        WebhookDelivery |> where([d], d.state == :pending) |> Repo.aggregate(:count),
      webhook_subscriptions: Becerra.Webhooks.Subscription |> Repo.aggregate(:count)
    }
  end

  @doc "Feeds currently failing, newest failure first."
  def failing_feeds(limit \\ 5) do
    Feed
    |> where([feed], not is_nil(feed.last_error))
    |> order_by([feed], desc: feed.last_error_at)
    |> limit(^limit)
    |> select([feed], %{id: feed.id, error: feed.last_error, at: feed.last_error_at})
    |> Repo.all()
  end
end
