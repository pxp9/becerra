defmodule Becerra.Telegram.PollCursor do
  @moduledoc false

  use Ecto.Schema

  @primary_key {:id, :integer, autogenerate: false}
  schema "telegram_poll_cursors" do
    field :last_update_id, :integer
    field :updated_at, :utc_datetime_usec
  end
end
