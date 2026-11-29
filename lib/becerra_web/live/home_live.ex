defmodule BecerraWeb.HomeLive do
  @moduledoc "Main menu: what this account can configure."

  use BecerraWeb, :live_view

  alias Becerra.Dashboard

  @impl true
  def mount(_params, _session, socket) do
    overview = Dashboard.overview(socket.assigns.current_user)

    {:ok,
     socket
     |> assign(:page_title, "Becerra")
     |> assign(:overview, overview)
     |> assign(:counts, counts(overview))}
  end

  defp topic_labels(overview) do
    overview
    |> Enum.flat_map(& &1.topics)
    |> Enum.map(& &1.name)
    |> Enum.uniq()
    |> Enum.take(6)
  end

  defp counts(overview) do
    %{
      groups: length(overview),
      topics: overview |> Enum.map(&length(&1.topics)) |> Enum.sum(),
      feeds: overview |> Enum.map(&length(&1.sources)) |> Enum.sum(),
      rules: overview |> Enum.map(&length(&1.rules)) |> Enum.sum(),
      webhooks: overview |> Enum.map(&length(&1.subscriptions)) |> Enum.sum(),
      tokens: overview |> Enum.map(&length(&1.tokens)) |> Enum.sum()
    }
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="mx-auto max-w-4xl space-y-8">
        <header class="flex flex-wrap items-end justify-between gap-3">
          <div class="space-y-1">
            <h1 class="text-2xl font-semibold tracking-tight">
              Hi {@current_user.name}
            </h1>
            <p class="text-sm text-base-content/70">
              Telegram {mask_number(@current_user.telegram_user_id)} · {@current_user.username}
            </p>
          </div>
          <div class="flex gap-2">
            <.link navigate={~p"/settings"} class="btn btn-ghost btn-sm">Account</.link>
            <.link href={~p"/logout"} method="delete" class="btn btn-ghost btn-sm">Sign out</.link>
          </div>
        </header>

        <p :if={@counts.groups == 0} class="alert alert-info text-sm">
          No forum groups yet. Add the bot to a forum group, make it an administrator with <strong>Manage Topics</strong>, then send
          <code class="font-mono">/register</code>
          there.
        </p>

        <section class="grid gap-4 sm:grid-cols-2">
          <.menu_card
            title="Groups & feeds"
            count={@counts.groups}
            unit="groups"
            description="Follow feeds, route them to topics, and remove what you no longer need."
            navigate={~p"/dashboard"}
            items={[
              {"#{@counts.feeds} feeds followed", "General is the fallback when a feed has no rules"},
              {"#{@counts.rules} routing rules", "title filters send matching entries to a topic"}
            ]}
          />

          <.menu_card
            title="Topics"
            count={@counts.topics}
            unit="topics"
            description="Create topics with /new_topic, or bind an existing one with /bind inside it."
            navigate={~p"/dashboard"}
            items={
              Enum.map(topic_labels(@overview), fn name -> {name, "routing target"} end) ++
                [
                  {"#{@counts.webhooks} webhooks", "external systems subscribing to a topic"},
                  {"#{@counts.tokens} API tokens", "bearer credentials for the webhook API"}
                ]
            }
          />

          <.menu_card
            title="Account"
            description="Change your name or username, set a password, and link or re-check Telegram."
            navigate={~p"/settings"}
            items={[
              {"Telegram linked", "dashboard access follows your authorized Telegram identity"},
              {"Password login", "use it when you are not signing in through Telegram"}
            ]}
          />

          <article class="card space-y-3 border border-base-300 p-5">
            <h2 class="text-base font-semibold">Bot commands</h2>
            <ul class="space-y-1 font-mono text-xs text-base-content/80">
              <li>/register · /groups</li>
              <li>/subscribe · /attach</li>
              <li>/new_topic · /bind</li>
              <li>/whoami · /help</li>
            </ul>
            <p class="text-xs text-base-content/60">
              Send commands in the forum group; /subscribe also works in DM.
            </p>
          </article>
        </section>
      </div>
    </Layouts.app>
    """
  end

  attr :title, :string, required: true
  attr :count, :any, default: nil
  attr :unit, :string, default: ""
  attr :description, :string, required: true
  attr :navigate, :string, required: true
  attr :items, :list, default: []

  defp menu_card(assigns) do
    ~H"""
    <article class="card space-y-3 border border-base-300 p-5">
      <div class="flex items-start justify-between gap-3">
        <h2 class="text-base font-semibold">{@title}</h2>
        <span :if={@count} class="badge badge-outline">
          {@count} {@unit}
        </span>
      </div>
      <p class="text-sm text-base-content/70">{@description}</p>
      <ul class="space-y-1 text-xs text-base-content/60">
        <li :for={{label, hint} <- @items}>
          <span class="font-medium text-base-content/80">{label}</span> — {hint}
        </li>
      </ul>
      <.link navigate={@navigate} class="btn btn-sm btn-primary w-fit">Open</.link>
    </article>
    """
  end

  defp mask_number(nil), do: "—"

  defp mask_number(id) when is_integer(id) do
    text = Integer.to_string(id)

    if String.length(text) <= 4,
      do: text,
      else: String.slice(text, 0, 2) <> "…" <> String.slice(text, -2, 2)
  end
end
