defmodule BecerraWeb.Api.Auth do
  @moduledoc "Authenticates a dispatcher-scoped bearer token for the JSON API."

  import Plug.Conn

  alias Becerra.DispatcherTokens

  def init(opts), do: opts

  def call(conn, _opts) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         {:ok, dispatcher, created_by} <- DispatcherTokens.authenticate(token) do
      conn
      |> assign(:api_dispatcher, dispatcher)
      |> assign(:api_created_by, created_by)
    else
      _unauthorized -> unauthorized(conn)
    end
  end

  defp unauthorized(conn) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(401, Jason.encode!(%{error: "unauthorized"}))
    |> halt()
  end
end
