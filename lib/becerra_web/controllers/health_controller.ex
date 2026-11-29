defmodule BecerraWeb.HealthController do
  @moduledoc """
  Probe endpoints for orchestrators (k3s/Kubernetes probes).

  `/livez` is liveness: cheap and dependency-free, so a database outage does not
  restart a healthy VM. `/readyz` is readiness: it checks that the database still
  answers, so traffic is withheld instead of failing user requests.
  """

  use BecerraWeb, :controller

  alias Ecto.Adapters.SQL

  @db_timeout 2_000

  def live(conn, _params), do: text(conn, 200, "ok")

  def ready(conn, _params) do
    case database_status() do
      :ok -> text(conn, 200, "ready")
      :error -> text(conn, 503, "not ready")
    end
  end

  @doc false
  def database_status(repo \\ Becerra.Repo) do
    case SQL.query(repo, "SELECT 1", [], timeout: @db_timeout) do
      {:ok, _result} -> :ok
      _other -> :error
    end
  rescue
    _error -> :error
  catch
    _kind, _reason -> :error
  end

  defp text(conn, status, body) do
    conn
    |> put_resp_content_type("text/plain")
    |> send_resp(status, body <> "\n")
  end
end
