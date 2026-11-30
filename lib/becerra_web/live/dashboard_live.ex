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
    {:ok, socket |> assign(:dashboard_form, to_form(%{})) |> load()}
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

  defp topic_options(topics), do: Enum.map(topics, &{&1.name, &1.id})
  defp match_options, do: [{"all entries", :all}, {"title contains", :title_contains}]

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

  defp mask_number(nil), do: "—"

  defp mask_number(id) when is_integer(id) do
    text = Integer.to_string(id)

    if String.length(text) <= 4,
      do: text,
      else: String.slice(text, 0, 2) <> "…" <> String.slice(text, -2, 2)
  end
end
