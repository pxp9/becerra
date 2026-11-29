defmodule BecerraWeb.HealthTest do
  use BecerraWeb.ConnCase, async: true

  alias BecerraWeb.HealthController

  test "liveness responds without touching the database", %{conn: conn} do
    conn = get(conn, "/livez")

    assert response(conn, 200) == "ok\n"
    assert response_content_type(conn, :txt) =~ "text/plain"
  end

  test "readiness reports the database is reachable", %{conn: conn} do
    conn = get(conn, "/readyz")

    assert response(conn, 200) == "ready\n"
  end

  test "readiness fails when the database cannot be reached" do
    assert HealthController.database_status(Nonexistent.Repo) == :error
  end

  test "probes are not protected by the API bearer auth" do
    conn = build_conn() |> get("/livez")
    assert response(conn, 200) == "ok\n"

    conn = build_conn() |> get("/readyz")
    assert response(conn, 200) == "ready\n"
  end
end
