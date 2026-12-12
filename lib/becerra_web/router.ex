defmodule BecerraWeb.Router do
  use BecerraWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {BecerraWeb.Layouts, :root}
    plug :protect_from_forgery

    plug :put_secure_browser_headers, %{
      "content-security-policy" => """
      default-src 'self'; object-src 'none'; base-uri 'self'; frame-ancestors 'self'; \
      form-action 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:\
      """
    }
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  # Orchestrator probes: no session, no CSRF, no auth.
  scope "/", BecerraWeb do
    get "/livez", HealthController, :live
    get "/readyz", HealthController, :ready
  end

  scope "/", BecerraWeb do
    pipe_through :browser

    get "/", AuthController, :home
    get "/login", AuthController, :new_login
    post "/login", AuthController, :create_login
    get "/signup", AuthController, :new_signup
    post "/signup", AuthController, :create_signup
    delete "/logout", AuthController, :delete
    get "/auth/:provider", TelegramAuthController, :request
    get "/auth/:provider/callback", TelegramAuthController, :callback

    live_session :account, on_mount: {BecerraWeb.UserAuth, :require_user} do
      live "/settings", SettingsLive
    end

    live_session :authenticated, on_mount: {BecerraWeb.UserAuth, :require_authorized} do
      live "/dashboard", DashboardLive
      live "/dashboard/users", UsersLive
      live "/dashboard/forums", ForumsLive
      live "/dashboard/forums/:chat_id", ForumLive
      live "/dashboard/forums/:chat_id/feeds/:feed_id", FeedLive
    end
  end

  scope "/api", BecerraWeb.Api, as: :api do
    pipe_through [:api, BecerraWeb.Api.Auth]

    resources "/subscriptions", SubscriptionController, only: [:create, :index, :delete]
  end

  scope "/", BecerraWeb do
    pipe_through [:api, BecerraWeb.Api.Auth]

    post "/mcp", McpController, :handle
  end

  # Enable LiveDashboard in development
  if Application.compile_env(:becerra, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: BecerraWeb.Telemetry
    end
  end
end
