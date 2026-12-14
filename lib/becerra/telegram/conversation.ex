defmodule Becerra.Telegram.Conversation do
  @moduledoc "A single in-progress Telegram command, scoped to a user and conversation location."

  use Ecto.Schema

  schema "telegram_conversations" do
    field :actor_id, :integer
    field :chat_id, :integer
    field :thread_id, :integer

    field :step, Ecto.Enum,
      values: [
        :subscribe_group,
        :subscribe_url,
        :bind_name,
        :new_topic_name,
        :attach_feed,
        :attach_filter,
        :link_template_feed,
        :link_template_value,
        :unsubscribe_feed,
        :detach_rule
      ]

    field :revision, :integer
    field :data, :map
    field :expires_at, :utc_datetime_usec
  end
end
