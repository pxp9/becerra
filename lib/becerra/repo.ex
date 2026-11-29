defmodule Becerra.Repo do
  use Ecto.Repo,
    otp_app: :becerra,
    adapter: Ecto.Adapters.Postgres
end
