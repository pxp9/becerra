defmodule BecerraWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use BecerraWeb, :html

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @doc """
  Renders your app layout.

  This function is typically invoked from every template,
  and it often contains your application menu, sidebar,
  or similar.

  ## Examples

      <Layouts.app flash={@flash}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://phoenix.hexdocs.pm/scopes.html)"

  attr :page, :atom, default: nil
  attr :signed_in, :boolean, default: false
  attr :dashboard_access, :boolean, default: false
  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    <div class="ui-shell" id="app-shell">
      <header class="ui-topbar">
        <div class="ui-frame ui-topbar-inner">
          <.link href={~p"/"} class="ui-brand">
            <img src={~p"/images/becerra-logo.svg"} width="41" height="34" alt="" /> Becerra
          </.link>

          <nav :if={@signed_in} id="workspace-nav" class="ui-nav" aria-label="Workspace">
            <.nav_icon
              :if={@dashboard_access}
              id="nav-dashboard"
              icon="hero-squares-2x2"
              label="Dashboard"
              navigate={~p"/dashboard"}
              active={@page == :dashboard}
            />
            <.nav_icon
              :if={@dashboard_access}
              id="nav-users"
              icon="hero-user-group"
              label="Authorized users"
              navigate={~p"/dashboard/users"}
              active={@page == :users}
            />
            <.nav_icon
              id="nav-settings"
              icon="hero-cog-6-tooth"
              label="Settings"
              navigate={~p"/settings"}
              active={@page == :settings}
            />
            <.nav_icon
              id="nav-bot-help"
              icon="hero-question-mark-circle"
              label="Bot commands"
              href={~p"/settings#bot-commands"}
            />
            <.nav_icon
              id="nav-sign-out"
              icon="hero-arrow-right-start-on-rectangle"
              label="Sign out"
              href={~p"/logout"}
              method="delete"
            />
          </nav>
          <.theme_toggle />
        </div>
      </header>

      <main class="ui-frame ui-main" id="main-content">
        {render_slot(@inner_block)}
      </main>
      <.flash_group flash={@flash} />
    </div>
    """
  end

  attr :id, :string, required: true
  attr :icon, :string, required: true
  attr :label, :string, required: true
  attr :active, :boolean, default: false
  attr :rest, :global, include: ~w(href navigate method)

  defp nav_icon(assigns) do
    ~H"""
    <.link
      id={@id}
      class="ui-nav-action"
      title={@label}
      aria-current={if(@active, do: "page")}
      {@rest}
    >
      <.icon name={@icon} class="size-5" />
      <span class="sr-only">{@label}</span>
    </.link>
    """
  end

  attr :id, :string, required: true
  attr :eyebrow, :string, required: true
  attr :title, :string, required: true
  attr :description, :string, required: true
  slot :inner_block

  def page_heading(assigns) do
    ~H"""
    <header id={@id} class="ui-hero ui-page-heading">
      <div>
        <p class="ui-eyebrow">{@eyebrow}</p>
        <h1 class="ui-display">{@title}</h1>
        <p class="ui-hero-description">{@description}</p>
      </div>
      {render_slot(@inner_block)}
    </header>
    """
  end

  attr :title, :string, required: true
  attr :description, :string, required: true
  attr :show_telegram, :boolean, default: true
  slot :inner_block, required: true
  slot :footer, required: true

  def auth_panel(assigns) do
    ~H"""
    <section class="ui-auth ui-card" aria-labelledby="auth-heading">
      <aside class="ui-hero ui-auth-aside">
        <div class="ui-auth-mark">
          <img src={~p"/images/becerra-logo.svg"} width="144" height="120" alt="" />
        </div>
        <div>
          <p class="ui-eyebrow">Telegram workspace</p>
          <p class="ui-display">Becerra</p>
          <p class="ui-hero-description">
            Follow feeds and send updates to the right Telegram topics.
          </p>
        </div>
      </aside>
      <div class="ui-auth-content space-y-5">
        <header class="space-y-1">
          <h1 id="auth-heading" class="text-3xl font-bold tracking-tight">{@title}</h1>
          <p class="ui-muted text-sm">{@description}</p>
        </header>

        {render_slot(@inner_block)}

        <div :if={@show_telegram} class="space-y-3">
          <p class="ui-divider">or</p>
          <.link href={~p"/auth/telegram"} class="ui-button w-full">
            <.icon name="hero-paper-airplane" class="size-4" /> Continue with Telegram
          </.link>
        </div>

        <p class="ui-muted text-center text-sm">{render_slot(@footer)}</p>
      </div>
    </section>
    """
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        phx-disconnected={
          show(".phx-client-error #client-error")
          |> JS.remove_attribute("hidden", to: ".phx-client-error #client-error")
        }
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        phx-disconnected={
          show(".phx-server-error #server-error")
          |> JS.remove_attribute("hidden", to: ".phx-server-error #server-error")
        }
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  Provides dark vs light theme toggle based on themes defined in app.css.

  The client-side theme module applies the stored or system preference.
  """
  def theme_toggle(assigns) do
    ~H"""
    <div class="ui-theme" role="group" aria-label="Appearance">
      <button
        :for={
          {theme, label, icon} <- [
            {"system", gettext("System theme"), "hero-computer-desktop"},
            {"light", gettext("Light theme"), "hero-sun"},
            {"dark", gettext("Dark theme"), "hero-moon"}
          ]
        }
        type="button"
        title={label}
        aria-label={label}
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme={theme}
      >
        <.icon name={icon} class="size-4" />
      </button>
    </div>
    """
  end
end
