defmodule BecerraWeb.DashboardLive do
  @moduledoc "Management dashboard: dispatchers, feeds, routes, webhooks, and API tokens."

  use BecerraWeb, :live_view

  alias Becerra.Dashboard
  alias Becerra.Dispatch
  alias Becerra.DispatcherTokens
  alias Becerra.Feeds
  alias Becerra.Webhooks

  @impl true
  def mount(_params, _session, socket) do
    {:ok, load(socket)}
  end

  @impl true
  def handle_event("issue_token", %{"dispatcher_id" => id, "name" => name}, socket) do
    with_owned(socket, id, fn dispatcher ->
      case DispatcherTokens.issue(
             dispatcher,
             default_name(name),
             socket.assigns.current_user.telegram_user_id
           ) do
        {:ok, token} ->
          {:noreply,
           socket
           |> put_flash(:info, "Token issued. Copy it now; it is not shown again.")
           |> assign(:new_token, token)
           |> load()}

        {:error, _changeset} ->
          {:noreply, put_flash(socket, :error, "Token could not be issued.")}
      end
    end)
  end

  def handle_event("revoke_token", %{"dispatcher_id" => id, "id" => token_id}, socket) do
    with_owned(socket, id, fn dispatcher ->
      case DispatcherTokens.revoke(dispatcher, token_id) do
        {:ok, :revoked} -> {:noreply, socket |> put_flash(:info, "Token revoked.") |> load()}
        {:error, :not_found} -> {:noreply, put_flash(socket, :error, "Token not found.")}
      end
    end)
  end

  def handle_event("subscribe", %{"dispatcher_id" => id} = params, socket) do
    with_owned(socket, id, fn dispatcher ->
      attrs =
        params
        |> Map.take(["topic_id", "url"])
        |> Map.put("created_by_telegram_id", socket.assigns.current_user.telegram_user_id)

      case Webhooks.subscribe(dispatcher, attrs) do
        {:ok, _subscription, secret} ->
          {:noreply,
           socket
           |> put_flash(:info, "Webhook subscribed. Copy the signing secret now.")
           |> assign(:new_secret, Base.url_encode64(secret, padding: false))
           |> load()}

        {:error, :topic_not_found} ->
          {:noreply, put_flash(socket, :error, "Pick one of this group's topics.")}

        {:error, :too_many_subscriptions} ->
          {:noreply, put_flash(socket, :error, "This topic already has 20 webhooks.")}

        {:error, %Ecto.Changeset{}} ->
          {:noreply, put_flash(socket, :error, "Use a full HTTPS callback URL.")}

        {:error, _reason} ->
          {:noreply, put_flash(socket, :error, "Webhook could not be created.")}
      end
    end)
  end

  def handle_event(
        "revoke_subscription",
        %{"dispatcher_id" => id, "id" => subscription_id},
        socket
      ) do
    with_owned(socket, id, fn dispatcher ->
      case Webhooks.revoke(dispatcher, subscription_id) do
        {:ok, :revoked} -> {:noreply, socket |> put_flash(:info, "Webhook removed.") |> load()}
        {:error, :not_found} -> {:noreply, put_flash(socket, :error, "Webhook not found.")}
      end
    end)
  end

  def handle_event("add_feed", %{"dispatcher_id" => id, "url" => url}, socket) do
    with_owned(socket, id, fn dispatcher ->
      with {:ok, feed} <- Feeds.get_or_create_feed(url),
           {:ok, _source} <- Dispatch.enable_feed(dispatcher, feed) do
        {:noreply,
         socket
         |> put_flash(:info, "Following feed ##{feed.id}. First entries are on their way.")
         |> load()}
      else
        {:error, %Ecto.Changeset{}} ->
          {:noreply,
           put_flash(socket, :error, "Use a full HTTP(S) feed URL that is not followed yet.")}

        {:error, _reason} ->
          {:noreply, put_flash(socket, :error, "Feed could not be added.")}
      end
    end)
  end

  def handle_event("remove_feed", %{"dispatcher_id" => id, "feed_id" => feed_id}, socket) do
    with_owned(socket, id, fn dispatcher ->
      case Dispatch.disable_feed(dispatcher, feed_id) do
        {:ok, :removed} ->
          {:noreply, socket |> put_flash(:info, "Feed removed; its rules are gone.") |> load()}

        {:error, :not_found} ->
          {:noreply, put_flash(socket, :error, "That feed is not followed here.")}
      end
    end)
  end

  def handle_event("create_rule", %{"dispatcher_id" => id} = params, socket) do
    with_owned(socket, id, fn dispatcher ->
      with {:ok, feed_id} <- parse_id(params["feed_id"]),
           %{} = source <- Dispatch.get_source(dispatcher, feed_id),
           {:ok, _rule} <- Dispatch.create_rule(source, rule_attrs(params)) do
        {:noreply, socket |> put_flash(:info, "Routing rule added.") |> load()}
      else
        {:error, %Ecto.Changeset{} = changeset} ->
          {:noreply, put_flash(socket, :error, rule_error(changeset))}

        _missing ->
          {:noreply, put_flash(socket, :error, "That feed is not followed here.")}
      end
    end)
  end

  def handle_event("update_rule", %{"dispatcher_id" => id} = params, socket) do
    with_owned(socket, id, fn dispatcher ->
      with {:ok, rule_id} <- parse_id(params["rule_id"]),
           %{} = rule <- Dispatch.get_rule(dispatcher, rule_id),
           {:ok, _rule} <- Dispatch.update_rule(rule, rule_attrs(params)) do
        {:noreply, socket |> put_flash(:info, "Routing rule updated.") |> load()}
      else
        {:error, %Ecto.Changeset{} = changeset} ->
          {:noreply, put_flash(socket, :error, rule_error(changeset))}

        _missing ->
          {:noreply, put_flash(socket, :error, "That rule no longer exists.")}
      end
    end)
  end

  def handle_event("delete_rule", %{"dispatcher_id" => id, "rule_id" => rule_id}, socket) do
    with_owned(socket, id, fn dispatcher ->
      case Dispatch.delete_rule(dispatcher, rule_id) do
        {:ok, :deleted} ->
          {:noreply, socket |> put_flash(:info, "Routing rule deleted.") |> load()}

        {:error, :not_found} ->
          {:noreply, put_flash(socket, :error, "That rule no longer exists.")}
      end
    end)
  end

  def handle_event("dismiss_secret", _params, socket) do
    {:noreply, assign(socket, new_token: nil, new_secret: nil)}
  end

  defp with_owned(socket, raw_id, fun) do
    case owned(socket, raw_id) do
      {:ok, dispatcher} -> fun.(dispatcher)
      :error -> {:noreply, put_flash(socket, :error, "That group is not available to you.")}
    end
  end

  defp owned(socket, raw_id) do
    with {id, ""} <- Integer.parse(to_string(raw_id)),
         %{} = dispatcher <-
           Enum.find(Dashboard.visible_dispatchers(socket.assigns.current_user), &(&1.id == id)),
         true <- Dashboard.owns?(socket.assigns.current_user, dispatcher) do
      {:ok, dispatcher}
    else
      _missing -> :error
    end
  end

  defp load(socket) do
    assign(socket,
      overview: Dashboard.overview(socket.assigns.current_user),
      new_token: socket.assigns[:new_token],
      new_secret: socket.assigns[:new_secret]
    )
  end

  defp parse_id(value) do
    case Integer.parse(to_string(value)) do
      {id, ""} when id > 0 -> {:ok, id}
      _invalid -> {:error, :invalid_id}
    end
  end

  defp rule_attrs(params) do
    %{
      "topic_id" => params["topic_id"],
      "match_kind" => params["match_kind"],
      "match_text" => params["match_text"]
    }
  end

  defp rule_error(%Ecto.Changeset{errors: errors}) do
    case Enum.find(errors, fn {field, _} -> field in [:topic_id, :match_text, :match_kind] end) do
      {_field, {message, _opts}} -> "Rule not saved: " <> message
      nil -> "Rule not saved."
    end
  end

  defp telegram_line(counts) do
    parts =
      [
        {counts[:pending], "pending"},
        {counts[:delivered], "delivered"},
        {counts[:failed], "failed"},
        {counts[:uncertain], "uncertain"}
      ]
      |> Enum.reject(fn {count, _label} -> is_nil(count) or count == 0 end)
      |> Enum.map(fn {count, label} -> "#{count} #{label}" end)

    if parts == [], do: "no deliveries yet", else: Enum.join(parts, " · ")
  end

  defp webhook_line(nil), do: "no deliveries yet"

  defp webhook_line(delivery) do
    status = if delivery.last_status, do: " (HTTP #{delivery.last_status})", else: ""

    time =
      case delivery.delivered_at do
        nil -> ""
        at -> " · " <> Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")
      end

    "last delivery: #{delivery.state} after #{delivery.attempts} attempt(s)#{status}#{time}"
  end

  defp rules_for(view, source) do
    Enum.filter(view.rules, &(&1.dispatcher_feed_id == source.id))
  end

  defp default_name(name) do
    case String.trim(name || "") do
      "" -> "dashboard"
      value -> String.slice(value, 0, 80)
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="space-y-8">
        <header class="flex flex-wrap items-center justify-between gap-3">
          <div>
            <h1 class="text-2xl font-semibold tracking-tight">Dashboard</h1>
            <p class="text-sm text-base-content/70">
              Signed in as {@current_user.name} ({@current_user.username})
            </p>
          </div>
          <div class="flex items-center gap-2">
            <.link navigate={~p"/"} class="btn btn-ghost btn-sm">Menu</.link>
            <.link navigate={~p"/settings"} class="btn btn-ghost btn-sm">Settings</.link>
            <.link href={~p"/logout"} method="delete" class="btn btn-ghost btn-sm">Sign out</.link>
          </div>
        </header>

        <div
          :if={@new_token || @new_secret}
          class="alert alert-warning items-start justify-between gap-4"
        >
          <div class="space-y-2 text-sm">
            <p class="font-semibold">Copy this now — it will not be shown again.</p>
            <pre
              :if={@new_token}
              class="whitespace-pre-wrap break-all rounded bg-base-100 p-3 font-mono text-xs"
            >{@new_token}</pre>
            <pre
              :if={@new_secret}
              class="whitespace-pre-wrap break-all rounded bg-base-100 p-3 font-mono text-xs"
            >{@new_secret}</pre>
          </div>
          <button class="btn btn-sm" phx-click="dismiss_secret">Done</button>
        </div>

        <p :if={@overview == []} class="text-base-content/70">
          No groups yet. Register a forum group with the bot, then reload.
        </p>

        <section :for={view <- @overview} class="space-y-6 rounded-xl border border-base-300 p-6">
          <header class="flex flex-wrap items-baseline justify-between gap-2">
            <h2 class="text-lg font-semibold">
              Forum {mask_number(view.dispatcher.forum_chat_id)}
            </h2>
            <span class="text-xs text-base-content/60">
              dispatcher #{view.dispatcher.id} · owner {mask_number(view.dispatcher.owner_telegram_id)}
            </span>
          </header>

          <p class="text-xs text-base-content/60">
            Telegram: {telegram_line(view.telegram)}
          </p>

          <div class="flex flex-wrap gap-2">
            <span
              :for={topic <- view.topics}
              class="badge badge-outline gap-1"
              title={"topic ##{topic.id}"}
            >
              {topic.name}
              <span class="text-[10px] opacity-60">
                {if topic.telegram_thread_id,
                  do: "thread #{topic.telegram_thread_id}",
                  else: "General"}
              </span>
            </span>
          </div>

          <div class="space-y-4">
            <div class="flex items-center justify-between">
              <h3 class="text-sm font-semibold">Feeds &amp; routing</h3>
              <span class="text-xs text-base-content/60">
                no rules means General
              </span>
            </div>

            <p :if={view.sources == []} class="text-sm text-base-content/60">
              No feeds yet. Add one below with its RSS or Atom URL.
            </p>

            <div
              :for={source <- view.sources}
              class="space-y-3 rounded-lg border border-base-300 p-3"
            >
              <div class="flex flex-wrap items-start justify-between gap-2">
                <div class="space-y-0.5 text-sm">
                  <div class="font-medium">
                    <span class="font-mono text-xs">#{source.feed_id}</span>
                    {Dashboard.mask_url(source.feed.url)}
                  </div>
                  <div class="text-xs text-base-content/60">
                    {if source.feed.last_fetched_at,
                      do:
                        "fetched " <>
                          Calendar.strftime(source.feed.last_fetched_at, "%Y-%m-%d %H:%M UTC"),
                      else: "never fetched"}
                  </div>
                  <div :if={source.feed.last_error} class="text-xs text-error">
                    last fetch failed: {Dashboard.fetch_error_label(source.feed.last_error)}
                    {if source.feed.last_error_at,
                      do:
                        " · " <>
                          Calendar.strftime(source.feed.last_error_at, "%Y-%m-%d %H:%M UTC")}
                  </div>
                </div>
                <button
                  class="btn btn-ghost btn-xs text-error"
                  phx-click="remove_feed"
                  phx-value-feed_id={source.feed_id}
                  phx-value-dispatcher_id={view.dispatcher.id}
                  data-confirm="Remove this feed and all its routing rules?"
                >
                  Remove feed
                </button>
              </div>

              <ul class="space-y-2 text-sm">
                <li
                  :for={rule <- rules_for(view, source)}
                  class="flex flex-wrap items-end gap-2"
                >
                  <form phx-submit="update_rule" class="flex flex-wrap items-end gap-2">
                    <input type="hidden" name="dispatcher_id" value={view.dispatcher.id} />
                    <input type="hidden" name="rule_id" value={rule.id} />
                    <label class="form-control">
                      <span class="label-text text-[11px]">Topic</span>
                      <select name="topic_id" class="select select-bordered select-xs">
                        <option
                          :for={topic <- view.topics}
                          value={topic.id}
                          selected={topic.id == rule.topic_id}
                        >
                          {topic.name}
                        </option>
                      </select>
                    </label>
                    <label class="form-control">
                      <span class="label-text text-[11px]">Match</span>
                      <select name="match_kind" class="select select-bordered select-xs">
                        <option value="all" selected={rule.match_kind == :all}>all entries</option>
                        <option
                          value="title_contains"
                          selected={rule.match_kind == :title_contains}
                        >
                          title contains
                        </option>
                      </select>
                    </label>
                    <label class="form-control">
                      <span class="label-text text-[11px]">Filter</span>
                      <input
                        type="text"
                        name="match_text"
                        maxlength="255"
                        value={rule.match_text}
                        placeholder="Release"
                        class="input input-bordered input-xs w-36"
                      />
                    </label>
                    <button class="btn btn-xs">Save</button>
                  </form>
                  <button
                    class="btn btn-ghost btn-xs text-error"
                    phx-click="delete_rule"
                    phx-value-rule_id={rule.id}
                    phx-value-dispatcher_id={view.dispatcher.id}
                    data-confirm="Delete this rule?"
                  >
                    Delete
                  </button>
                </li>
                <li :if={rules_for(view, source) == []} class="text-xs text-base-content/60">
                  No rules — this feed posts to General.
                </li>
              </ul>

              <form phx-submit="create_rule" class="flex flex-wrap items-end gap-2">
                <input type="hidden" name="dispatcher_id" value={view.dispatcher.id} />
                <input type="hidden" name="feed_id" value={source.feed_id} />
                <label class="form-control">
                  <span class="label-text text-[11px]">New rule → topic</span>
                  <select name="topic_id" class="select select-bordered select-xs">
                    <option :for={topic <- view.topics} value={topic.id}>{topic.name}</option>
                  </select>
                </label>
                <label class="form-control">
                  <span class="label-text text-[11px]">Match</span>
                  <select name="match_kind" class="select select-bordered select-xs">
                    <option value="all">all entries</option>
                    <option value="title_contains">title contains</option>
                  </select>
                </label>
                <label class="form-control">
                  <span class="label-text text-[11px]">Filter</span>
                  <input
                    type="text"
                    name="match_text"
                    maxlength="255"
                    placeholder="Release"
                    class="input input-bordered input-xs w-36"
                  />
                </label>
                <button class="btn btn-primary btn-xs">Add rule</button>
              </form>
            </div>

            <form phx-submit="add_feed" class="flex flex-wrap items-end gap-2">
              <input type="hidden" name="dispatcher_id" value={view.dispatcher.id} />
              <label class="form-control grow">
                <span class="label-text text-xs">Feed URL</span>
                <input
                  type="url"
                  name="url"
                  required
                  placeholder="https://example.org/feed.xml"
                  class="input input-bordered input-sm w-full"
                />
              </label>
              <button class="btn btn-primary btn-sm">Follow feed</button>
            </form>
          </div>

          <div class="space-y-3">
            <h3 class="text-sm font-semibold">Webhooks</h3>
            <ul class="space-y-2 text-sm">
              <li
                :for={subscription <- view.subscriptions}
                class="flex flex-wrap items-center justify-between gap-2"
              >
                <span class="break-all">
                  topic #{subscription.topic_id} · {subscription.url}
                  <span class="badge badge-ghost badge-sm">{subscription.state}</span>
                  <span class="block text-xs text-base-content/60">
                    {webhook_line(Map.get(view.webhook_deliveries, subscription.id))}
                  </span>
                </span>
                <button
                  class="btn btn-ghost btn-xs"
                  phx-click="revoke_subscription"
                  phx-value-id={subscription.id}
                  phx-value-dispatcher_id={view.dispatcher.id}
                  data-confirm="Remove this webhook?"
                >
                  Remove
                </button>
              </li>
              <li :if={view.subscriptions == []} class="text-base-content/60">No webhooks yet.</li>
            </ul>

            <form phx-submit="subscribe" class="flex flex-wrap items-end gap-2">
              <input type="hidden" name="dispatcher_id" value={view.dispatcher.id} />
              <label class="form-control">
                <span class="label-text text-xs">Topic</span>
                <select name="topic_id" class="select select-bordered select-sm">
                  <option :for={topic <- view.topics} value={topic.id}>{topic.name}</option>
                </select>
              </label>
              <label class="form-control grow">
                <span class="label-text text-xs">HTTPS callback</span>
                <input
                  type="url"
                  name="url"
                  required
                  placeholder="https://agent.example/hooks/releases"
                  class="input input-bordered input-sm w-full"
                />
              </label>
              <button class="btn btn-primary btn-sm">Add webhook</button>
            </form>
          </div>

          <div class="space-y-3">
            <h3 class="text-sm font-semibold">API tokens</h3>
            <ul class="space-y-2 text-sm">
              <li
                :for={token <- view.tokens}
                class="flex flex-wrap items-center justify-between gap-2"
              >
                <span>
                  {token.name}
                  <span class="text-xs text-base-content/60">
                    created {Calendar.strftime(token.inserted_at, "%Y-%m-%d")}
                  </span>
                  <span :if={token.revoked_at} class="badge badge-error badge-sm">revoked</span>
                </span>
                <button
                  :if={is_nil(token.revoked_at)}
                  class="btn btn-ghost btn-xs"
                  phx-click="revoke_token"
                  phx-value-id={token.id}
                  phx-value-dispatcher_id={view.dispatcher.id}
                  data-confirm="Revoke this token?"
                >
                  Revoke
                </button>
              </li>
              <li :if={view.tokens == []} class="text-base-content/60">No tokens yet.</li>
            </ul>

            <form phx-submit="issue_token" class="flex flex-wrap items-end gap-2">
              <input type="hidden" name="dispatcher_id" value={view.dispatcher.id} />
              <label class="form-control grow">
                <span class="label-text text-xs">Token name</span>
                <input
                  type="text"
                  name="name"
                  maxlength="80"
                  placeholder="release agent"
                  class="input input-bordered input-sm w-full"
                />
              </label>
              <button class="btn btn-primary btn-sm">Create token</button>
            </form>
          </div>
        </section>
      </div>
    </Layouts.app>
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
