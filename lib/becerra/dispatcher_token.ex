defmodule Becerra.DispatcherToken do
  @moduledoc "A hashed API credential scoped to one notification dispatcher."

  use Ecto.Schema

  alias Becerra.Dispatch.NotificationDispatcher

  @derive {Inspect, except: [:token_digest]}
  schema "dispatcher_api_tokens" do
    belongs_to :dispatcher, NotificationDispatcher
    field :name, :string
    field :token_digest, :binary, redact: true
    field :created_by_telegram_id, :integer
    field :revoked_at, :utc_datetime_usec
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
