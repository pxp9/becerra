defmodule BecerraWeb.FeedLive do
  @moduledoc "Dashboard page for one feed within one forum: rules, metadata, and entries."

  use BecerraWeb, :live_view

  alias Becerra.Dashboard
  alias Becerra.Dispatch
  alias Becerra.Dispatch.RoutingRule

  @impl true
  def mount(%{"chat_id" => chat_id, "feed_id" => feed_id}, _session, socket) do
    if connected?(socket), do: Becerra.Stats.subscribe()
    user = socket.assigns.current_user

    with {:ok, chat_id} <- parse_id(chat_id),
         {:ok, feed_id} <- parse_id(feed_id),
         {:ok, feed_view} <- Dashboard.feed_detail(user, chat_id, feed_id) do
      {:ok,
       assign(socket,
         feed_view: feed_view,
         feed_form: to_form(%{}),
         rule_form: to_form(%{})
       )}
    else
      _missing ->
        {:ok, assign(socket, feed_view: nil)}
    end
  end

  @impl true
  def handle_info(:stats_changed, %{assigns: %{feed_view: nil}} = socket), do: {:noreply, socket}

  def handle_info(:stats_changed, socket) do
    chat_id = socket.assigns.feed_view.dispatcher.forum_chat_id
    feed_id = socket.assigns.feed_view.feed.id

    case Dashboard.feed_detail(socket.assigns.current_user, chat_id, feed_id) do
      {:ok, feed_view} -> {:noreply, assign(socket, feed_view: feed_view)}
      :error -> {:noreply, socket}
    end
  end

  @impl true
  def handle_event("create_rule", params, socket) do
    with_feed(socket, fn feed_view ->
      case Dispatch.create_rule(feed_view.source, rule_attrs(params)) do
        {:ok, _rule} ->
          {:noreply, socket |> put_flash(:info, "Routing rule added.") |> reload()}

        {:error, %Ecto.Changeset{} = changeset} ->
          {:noreply, put_flash(socket, :error, rule_error(changeset))}
      end
    end)
  end

  def handle_event("update_rule", %{"rule_id" => rule_id} = params, socket) do
    with_feed(socket, fn feed_view ->
      with {:ok, rule} <- find_rule(feed_view, rule_id),
           {:ok, _rule} <- Dispatch.update_rule(rule, rule_attrs(params)) do
        {:noreply, socket |> put_flash(:info, "Routing rule updated.") |> reload()}
      else
        reason -> {:noreply, put_flash(socket, :error, rule_update_error(reason))}
      end
    end)
  end

  def handle_event("delete_rule", %{"rule_id" => rule_id}, socket) do
    with_feed(socket, fn feed_view ->
      case Dispatch.delete_rule(feed_view.dispatcher, rule_id) do
        {:ok, :deleted} ->
          {:noreply, socket |> put_flash(:info, "Routing rule deleted.") |> reload()}

        {:error, :not_found} ->
          {:noreply, put_flash(socket, :error, "That rule no longer exists.")}
      end
    end)
  end

  defp with_feed(socket, fun) do
    case socket.assigns[:feed_view] do
      %{source: _source} = feed_view -> fun.(feed_view)
      _missing -> {:noreply, put_flash(socket, :error, "That feed is not available to you.")}
    end
  end

  defp find_rule(feed_view, rule_id) do
    with {id, ""} <- Integer.parse(to_string(rule_id)),
         %RoutingRule{} = rule <- Enum.find(feed_view.rules, &(&1.id == id)) do
      {:ok, rule}
    else
      _missing -> nil
    end
  end

  defp reload(socket) do
    chat_id = socket.assigns.feed_view.dispatcher.forum_chat_id
    feed_id = socket.assigns.feed_view.feed.id
    {:ok, feed_view} = Dashboard.feed_detail(socket.assigns.current_user, chat_id, feed_id)
    assign(socket, feed_view: feed_view)
  end

  defp parse_id(value) do
    case Integer.parse(to_string(value)) do
      {id, ""} -> {:ok, id}
      _invalid -> :error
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

  defp rule_update_error({:error, %Ecto.Changeset{} = changeset}), do: rule_error(changeset)
  defp rule_update_error(_), do: "That rule no longer exists."

  def topic_options(topics), do: Enum.map(topics, &{&1.name, &1.id})

  def match_options, do: [{"all entries", :all}, {"title contains", :title_contains}]
end
