defmodule Becerra.Webhooks.Subscription do
  @moduledoc "An HTTPS callback registered against one topic."

  use Ecto.Schema
  import Ecto.Changeset

  alias Becerra.Dispatch.{NotificationDispatcher, Topic}

  @derive {Inspect, except: [:secret]}
  schema "webhook_subscriptions" do
    belongs_to :dispatcher, NotificationDispatcher
    belongs_to :topic, Topic
    field :url, :string
    field :secret, :binary, redact: true
    field :state, Ecto.Enum, values: [:active, :paused], default: :active
    field :created_by_telegram_id, :integer

    timestamps(type: :utc_datetime_usec)
  end

  def changeset(subscription, attrs) do
    subscription
    |> cast(attrs, [:dispatcher_id, :topic_id, :url, :created_by_telegram_id])
    |> update_change(:url, &String.trim/1)
    |> validate_required([:dispatcher_id, :topic_id, :url, :created_by_telegram_id])
    |> validate_length(:url, max: 2_048, count: :bytes)
    |> validate_change(:url, &validate_url/2)
    |> check_constraint(:url, name: :https_webhook_url)
    |> foreign_key_constraint(:topic_id, message: "must be an existing topic in this dispatcher")
    |> unique_constraint([:topic_id, :url],
      name: :webhook_subscriptions_topic_id_url_index,
      message: "url is already subscribed for this topic"
    )
  end

  defp validate_url(:url, "https://" <> _ = url) do
    case URI.new(url) do
      {:ok, %URI{scheme: "https", host: host, userinfo: nil, fragment: nil}}
      when is_binary(host) and host != "" ->
        []

      _other ->
        [url: "must be an HTTPS URL without credentials or a fragment"]
    end
  end

  defp validate_url(:url, _url), do: [url: "must use HTTPS"]
end
