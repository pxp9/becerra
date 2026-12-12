defmodule Becerra.Stats do
  @moduledoc """
  Publishes dashboard statistics change notifications.

  Telegram delivery workers, feed pollers, and authorization changes broadcast on
  this topic so connected dashboard LiveViews refresh their counts as soon as the
  underlying data changes, instead of waiting for a manual reload.
  """

  @topic "dashboard:stats"

  @doc "Subscribes the calling process to stats-change notifications."
  def subscribe do
    Phoenix.PubSub.subscribe(Becerra.PubSub, @topic)
  end

  @doc "Notifies every subscriber that dashboard statistics changed."
  def notify_changed do
    Phoenix.PubSub.broadcast(Becerra.PubSub, @topic, :stats_changed)
  end
end
