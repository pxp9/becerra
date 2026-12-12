defmodule BecerraWeb.ForumsLive do
  @moduledoc "Dashboard page listing the forum groups the signed-in account may manage."

  use BecerraWeb, :live_view

  alias Becerra.Dashboard

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Becerra.Stats.subscribe()
    {:ok, assign(socket, forums: Dashboard.forum_stats(socket.assigns.current_user))}
  end

  @impl true
  def handle_info(:stats_changed, socket) do
    {:noreply, assign(socket, forums: Dashboard.forum_stats(socket.assigns.current_user))}
  end
end
