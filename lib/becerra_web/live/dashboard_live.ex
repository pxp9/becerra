defmodule BecerraWeb.DashboardLive do
  @moduledoc "Dashboard overview: aggregate workspace statistics."

  use BecerraWeb, :live_view

  alias Becerra.Dashboard

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Becerra.Stats.subscribe()
    {:ok, assign(socket, stats: Dashboard.overview_stats(socket.assigns.current_user))}
  end

  @impl true
  def handle_info(:stats_changed, socket) do
    {:noreply, assign(socket, stats: Dashboard.overview_stats(socket.assigns.current_user))}
  end

  attr :id, :string, required: true
  attr :icon, :string, required: true
  attr :label, :string, required: true
  attr :value, :integer, required: true

  defp metric(assigns) do
    ~H"""
    <div class="dashboard-metric ui-card">
      <span class="ui-icon"><.icon name={@icon} class="size-5" /></span>
      <div>
        <dt>{@label}</dt>
        <dd id={@id}>{@value}</dd>
      </div>
    </div>
    """
  end
end
