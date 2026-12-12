defmodule Becerra.Mcp do
  @moduledoc """
  Minimal, stateless MCP server: JSON-RPC 2.0 over Streamable HTTP.

  Every request is authenticated with a dispatcher-scoped bearer token, so the
  server can answer with plain JSON instead of keeping an SSE session.
  """

  alias Becerra.Mcp.Tools

  @default_protocol "2025-06-18"

  def protocol_version, do: @default_protocol

  @doc "Handles one JSON-RPC request object. Notifications return `:notification`."
  def handle(request, dispatcher \\ nil)

  def handle(%{"method" => "initialize"} = request, _dispatcher) do
    version =
      case request["params"] do
        %{"protocolVersion" => version} when is_binary(version) -> version
        _params -> @default_protocol
      end

    {:ok,
     %{
       "protocolVersion" => version,
       "capabilities" => %{"tools" => %{"listChanged" => false}},
       "serverInfo" => %{"name" => "becerra", "version" => "0.1.0"}
     }}
  end

  def handle(%{"method" => "notifications/" <> _rest}, _dispatcher), do: :notification
  def handle(%{"method" => "ping"}, _dispatcher), do: {:ok, %{}}

  def handle(%{"method" => "tools/list"}, _dispatcher) do
    {:ok, %{"tools" => Tools.definitions()}}
  end

  def handle(%{"method" => "tools/call", "params" => params}, dispatcher)
      when is_map(params) do
    with {name, args} when is_binary(name) and is_map(args) <-
           {params["name"], params["arguments"] || %{}},
         {:ok, result} <- Tools.call(dispatcher, name, args) do
      {:ok, text_result(result, false)}
    else
      failure -> tool_call_failure(failure)
    end
  end

  def handle(%{"method" => method}, _dispatcher) when is_binary(method) do
    {:error, -32_601, "Method not found: #{method}"}
  end

  def handle(_request, _dispatcher), do: {:error, -32_600, "Invalid Request"}

  defp tool_call_failure({:error, message}), do: {:ok, text_result(%{error: message}, true)}
  defp tool_call_failure(_invalid), do: {:error, -32_602, "Invalid tools/call params"}

  defp text_result(result, is_error) do
    %{
      "content" => [%{"type" => "text", "text" => Jason.encode!(result, pretty: true)}],
      "isError" => is_error
    }
  end
end
