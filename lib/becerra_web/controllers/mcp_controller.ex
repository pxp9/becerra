defmodule BecerraWeb.McpController do
  @moduledoc "MCP management endpoint (Streamable HTTP, JSON responses)."

  use BecerraWeb, :controller

  alias Becerra.Mcp

  def handle(conn, params) do
    case Mcp.handle(params, conn.assigns.api_dispatcher) do
      :notification ->
        send_resp(conn, 202, "")

      {:ok, result} ->
        json(conn, %{"jsonrpc" => "2.0", "id" => params["id"], "result" => result})

      {:error, code, message} ->
        conn
        |> put_status(:ok)
        |> json(%{
          "jsonrpc" => "2.0",
          "id" => params["id"],
          "error" => %{"code" => code, "message" => message}
        })
    end
  end
end
