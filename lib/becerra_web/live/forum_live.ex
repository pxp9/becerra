defmodule BecerraWeb.ForumLive do
  @moduledoc "Dashboard page for one forum group: topics, feeds, and integrations."

  use BecerraWeb, :live_view

  alias Becerra.Dashboard
  alias Becerra.Dispatch
  alias Becerra.DispatcherTokens
  alias Becerra.Feeds
  alias Becerra.Webhooks

  @impl true
  def mount(%{"chat_id" => chat_id}, _session, socket) do
    if connected?(socket), do: Becerra.Stats.subscribe()

    with {:ok, chat_id} <- parse_id(chat_id),
         {:ok, forum} <- Dashboard.forum_detail(socket.assigns.current_user, chat_id) do
      {:ok,
       assign(socket,
         forum: forum,
         forum_form: to_form(%{}),
         feed_form: to_form(%{}),
         webhook_form: to_form(%{}),
         token_form: to_form(%{}),
         new_token: nil,
         new_secret: nil
       )}
    else
      _missing ->
        {:ok, assign(socket, forum: nil)}
    end
  end

  @impl true
  def handle_info(:stats_changed, %{assigns: %{forum: nil}} = socket), do: {:noreply, socket}

  def handle_info(:stats_changed, socket) do
    chat_id = socket.assigns.forum.dispatcher.forum_chat_id

    case Dashboard.forum_detail(socket.assigns.current_user, chat_id) do
      {:ok, forum} -> {:noreply, assign(socket, forum: forum)}
      :error -> {:noreply, socket}
    end
  end

  @impl true
  def handle_event("update_forum", params, socket) do
    with_forum(socket, fn forum ->
      attrs = Map.take(params, ["title", "invite_url"])

      case Dispatch.update_dispatcher(forum.dispatcher, attrs) do
        {:ok, _dispatcher} ->
          {:noreply, socket |> put_flash(:info, "Forum updated.") |> reload()}

        {:error, %Ecto.Changeset{}} ->
          {:noreply,
           put_flash(socket, :error, "Use a full HTTP(S) invite URL without credentials.")}
      end
    end)
  end

  def handle_event("add_feed", params, socket) do
    with_forum(socket, fn forum ->
      attrs =
        params
        |> Map.take(["url", "source_type", "link_selector", "link_template"])

      with {:ok, feed} <- Feeds.get_or_create_feed(attrs["url"], attrs),
           {:ok, _source} <- Dispatch.enable_feed(forum.dispatcher, feed) do
        {:noreply,
         socket
         |> put_flash(:info, "Following feed ##{feed.id}. First entries are on their way.")
         |> reload()}
      else
        {:error, reason} -> {:noreply, put_flash(socket, :error, feed_error(reason))}
      end
    end)
  end

  def handle_event("remove_feed", %{"feed_id" => feed_id}, socket) do
    with_forum(socket, fn forum ->
      case Dispatch.disable_feed(forum.dispatcher, feed_id) do
        {:ok, :removed} ->
          {:noreply, socket |> put_flash(:info, "Feed removed; its rules are gone.") |> reload()}

        {:error, :not_found} ->
          {:noreply, put_flash(socket, :error, "That feed is not followed here.")}
      end
    end)
  end

  def handle_event("subscribe", params, socket) do
    with_forum(socket, fn forum ->
      attrs =
        params
        |> Map.take(["topic_id", "url"])
        |> Map.put("created_by_telegram_id", socket.assigns.current_user.telegram_user_id)

      case Webhooks.subscribe(forum.dispatcher, attrs) do
        {:ok, _subscription, secret} ->
          {:noreply,
           socket
           |> put_flash(:info, "Webhook subscribed. Copy the signing secret now.")
           |> assign(new_secret: Base.url_encode64(secret, padding: false))
           |> reload()}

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

  def handle_event("revoke_subscription", %{"id" => subscription_id}, socket) do
    with_forum(socket, fn forum ->
      case Webhooks.revoke(forum.dispatcher, subscription_id) do
        {:ok, :revoked} ->
          {:noreply, socket |> put_flash(:info, "Webhook removed.") |> reload()}

        {:error, :not_found} ->
          {:noreply, put_flash(socket, :error, "Webhook not found.")}
      end
    end)
  end

  def handle_event("issue_token", %{"name" => name}, socket) do
    with_forum(socket, fn forum ->
      case DispatcherTokens.issue(
             forum.dispatcher,
             default_name(name),
             socket.assigns.current_user.telegram_user_id
           ) do
        {:ok, token} ->
          {:noreply,
           socket
           |> put_flash(:info, "Token issued. Copy it now; it is not shown again.")
           |> assign(new_token: token)
           |> reload()}

        {:error, _changeset} ->
          {:noreply, put_flash(socket, :error, "Token could not be issued.")}
      end
    end)
  end

  def handle_event("revoke_token", %{"id" => token_id}, socket) do
    with_forum(socket, fn forum ->
      case DispatcherTokens.revoke(forum.dispatcher, token_id) do
        {:ok, :revoked} -> {:noreply, socket |> put_flash(:info, "Token revoked.") |> reload()}
        {:error, :not_found} -> {:noreply, put_flash(socket, :error, "Token not found.")}
      end
    end)
  end

  def handle_event("dismiss_secret", _params, socket) do
    {:noreply, assign(socket, new_token: nil, new_secret: nil)}
  end

  defp with_forum(socket, fun) do
    case socket.assigns[:forum] do
      %{dispatcher: _dispatcher} = forum -> fun.(forum)
      _missing -> {:noreply, put_flash(socket, :error, "That group is not available to you.")}
    end
  end

  defp reload(socket), do: assign(socket, forum: reload_forum(socket))

  defp reload_forum(socket) do
    chat_id = socket.assigns.forum.dispatcher.forum_chat_id
    {:ok, forum} = Dashboard.forum_detail(socket.assigns.current_user, chat_id)
    forum
  end

  defp parse_id(value) do
    case Integer.parse(to_string(value)) do
      {id, ""} -> {:ok, id}
      _invalid -> :error
    end
  end

  defp default_name(name) do
    case String.trim(name || "") do
      "" -> "dashboard"
      value -> String.slice(value, 0, 80)
    end
  end

  def topic_options(topics), do: Enum.map(topics, &{&1.name, &1.id})

  def telegram_line(counts) do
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

  def webhook_line(nil), do: "no deliveries yet"

  def webhook_line(delivery) do
    status = if delivery.last_status, do: " (HTTP #{delivery.last_status})", else: ""

    time =
      case delivery.delivered_at do
        nil -> ""
        at -> " · " <> Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")
      end

    "last delivery: #{delivery.state} after #{delivery.attempts} attempt(s)#{status}#{time}"
  end

  def source_type_options, do: [{"RSS/Atom feed", "feed"}, {"HTML index page", "index"}]

  defp feed_error(%Ecto.Changeset{}),
    do:
      "Use a full HTTP(S) feed URL, a valid link template, and an existing feed URL that is not followed yet."

  defp feed_error(_), do: "Feed could not be added."
end
