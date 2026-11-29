defmodule Becerra.Dispatch.RoutingRule do
  @moduledoc "Routes matching entries from a dispatcher feed to an existing topic."

  use Ecto.Schema
  import Ecto.Changeset

  alias Becerra.Dispatch.{DispatcherFeed, NotificationDispatcher, Topic}

  schema "routing_rules" do
    belongs_to :dispatcher, NotificationDispatcher
    belongs_to :dispatcher_feed, DispatcherFeed
    belongs_to :topic, Topic
    field :match_kind, Ecto.Enum, values: [:all, :title_contains]
    field :match_text, :string

    timestamps(type: :utc_datetime)
  end

  def changeset(rule, attrs) do
    rule
    |> cast(attrs, [:topic_id, :match_kind, :match_text])
    |> update_change(:match_text, fn
      nil -> nil
      text -> String.trim(text)
    end)
    |> validate_required([:topic_id, :match_kind])
    |> validate_match()
    |> foreign_key_constraint(:dispatcher_feed_id)
    |> foreign_key_constraint(:topic_id, message: "must be an existing topic in this dispatcher")
    |> check_constraint(:match_kind, name: :valid_match)
  end

  def matches?(%__MODULE__{match_kind: :all}, _title), do: true

  def matches?(%__MODULE__{match_kind: :title_contains, match_text: text}, title)
      when is_binary(text) and is_binary(title) do
    String.contains?(String.downcase(title), String.downcase(text))
  end

  def matches?(%__MODULE__{}, _title), do: false

  defp validate_match(changeset) do
    case get_field(changeset, :match_kind) do
      :all ->
        put_change(changeset, :match_text, nil)

      :title_contains ->
        changeset |> validate_required(:match_text) |> validate_length(:match_text, max: 255)

      nil ->
        changeset
    end
  end
end
