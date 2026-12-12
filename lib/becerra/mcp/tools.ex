defmodule Becerra.Mcp.Tools do
  @moduledoc """
  Management tools exposed over MCP, scoped to the dispatcher owning the API token.

  Feed URLs are returned without their query string, matching the dashboard: feed
  credentials stay out of third-party tool transcripts.
  """

  import Ecto.Query

  alias Becerra.Dashboard
  alias Becerra.Dispatch
  alias Becerra.DispatcherTokens
  alias Becerra.Feeds
  alias Becerra.Webhooks

  @tools [
    %{
      "name" => "list_topics",
      "description" => "List the dispatcher's topics (routing targets).",
      "inputSchema" => %{"type" => "object", "properties" => %{}, "additionalProperties" => false}
    },
    %{
      "name" => "list_feeds",
      "description" => "List feeds followed by this dispatcher, with fetch health.",
      "inputSchema" => %{"type" => "object", "properties" => %{}, "additionalProperties" => false}
    },
    %{
      "name" => "add_feed",
      "description" => "Follow a new RSS/Atom feed for this dispatcher.",
      "inputSchema" => %{
        "type" => "object",
        "properties" => %{"url" => %{"type" => "string", "description" => "Feed URL"}},
        "required" => ["url"],
        "additionalProperties" => false
      }
    },
    %{
      "name" => "remove_feed",
      "description" => "Stop following a feed; its routing rules are deleted.",
      "inputSchema" => %{
        "type" => "object",
        "properties" => %{"feed_id" => %{"type" => "integer"}},
        "required" => ["feed_id"],
        "additionalProperties" => false
      }
    },
    %{
      "name" => "list_routing_rules",
      "description" => "List routing rules (feed → topic, with an optional title filter).",
      "inputSchema" => %{"type" => "object", "properties" => %{}, "additionalProperties" => false}
    },
    %{
      "name" => "create_routing_rule",
      "description" => "Route entries of a feed to a topic.",
      "inputSchema" => %{
        "type" => "object",
        "properties" => %{
          "feed_id" => %{"type" => "integer"},
          "topic_id" => %{"type" => "integer"},
          "match_kind" => %{"type" => "string", "enum" => ["all", "title_contains"]},
          "match_text" => %{
            "type" => "string",
            "description" => "Required for title_contains, ignored for all"
          }
        },
        "required" => ["feed_id", "topic_id", "match_kind"],
        "additionalProperties" => false
      }
    },
    %{
      "name" => "update_routing_rule",
      "description" => "Change a rule's topic or filter.",
      "inputSchema" => %{
        "type" => "object",
        "properties" => %{
          "rule_id" => %{"type" => "integer"},
          "topic_id" => %{"type" => "integer"},
          "match_kind" => %{"type" => "string", "enum" => ["all", "title_contains"]},
          "match_text" => %{"type" => "string"}
        },
        "required" => ["rule_id", "topic_id", "match_kind"],
        "additionalProperties" => false
      }
    },
    %{
      "name" => "delete_routing_rule",
      "description" => "Delete a routing rule.",
      "inputSchema" => %{
        "type" => "object",
        "properties" => %{"rule_id" => %{"type" => "integer"}},
        "required" => ["rule_id"],
        "additionalProperties" => false
      }
    },
    %{
      "name" => "list_webhook_subscriptions",
      "description" => "List HTTPS callbacks subscribed to this dispatcher's topics.",
      "inputSchema" => %{"type" => "object", "properties" => %{}, "additionalProperties" => false}
    },
    %{
      "name" => "create_webhook_subscription",
      "description" => "Subscribe an HTTPS callback to a topic. Returns the signing secret once.",
      "inputSchema" => %{
        "type" => "object",
        "properties" => %{
          "topic_id" => %{"type" => "integer"},
          "url" => %{"type" => "string", "description" => "HTTPS callback URL"}
        },
        "required" => ["topic_id", "url"],
        "additionalProperties" => false
      }
    },
    %{
      "name" => "delete_webhook_subscription",
      "description" => "Remove a webhook subscription.",
      "inputSchema" => %{
        "type" => "object",
        "properties" => %{"subscription_id" => %{"type" => "integer"}},
        "required" => ["subscription_id"],
        "additionalProperties" => false
      }
    },
    %{
      "name" => "list_api_tokens",
      "description" => "List API tokens for this dispatcher (never returns the secret).",
      "inputSchema" => %{"type" => "object", "properties" => %{}, "additionalProperties" => false}
    },
    %{
      "name" => "create_api_token",
      "description" => "Create an API token. Returns the token once; only its digest is stored.",
      "inputSchema" => %{
        "type" => "object",
        "properties" => %{"name" => %{"type" => "string"}},
        "required" => ["name"],
        "additionalProperties" => false
      }
    },
    %{
      "name" => "revoke_api_token",
      "description" => "Revoke an API token.",
      "inputSchema" => %{
        "type" => "object",
        "properties" => %{"token_id" => %{"type" => "integer"}},
        "required" => ["token_id"],
        "additionalProperties" => false
      }
    }
  ]

  def definitions, do: @tools

  def call(dispatcher, "list_topics", _args) do
    {:ok,
     Enum.map(Dispatch.list_topics(dispatcher), fn topic ->
       %{
         id: topic.id,
         name: topic.name,
         general: is_nil(topic.telegram_thread_id),
         thread_id: topic.telegram_thread_id
       }
     end)}
  end

  def call(dispatcher, "list_feeds", _args) do
    {:ok,
     Enum.map(Dispatch.list_sources(dispatcher, 100), fn source ->
       %{
         feed_id: source.feed_id,
         url: Dashboard.mask_url(source.feed.url),
         last_fetched_at: source.feed.last_fetched_at,
         last_error: source.feed.last_error
       }
     end)}
  end

  def call(dispatcher, "add_feed", %{"url" => url}) do
    with {:ok, feed} <- Feeds.get_or_create_feed(url),
         {:ok, _source} <- Dispatch.enable_feed(dispatcher, feed) do
      {:ok, %{feed_id: feed.id, url: Dashboard.mask_url(feed.url)}}
    else
      {:error, reason} -> {:error, feed_error(reason)}
    end
  end

  def call(dispatcher, "remove_feed", %{"feed_id" => feed_id}) do
    with {:ok, feed_id} <- id(feed_id),
         {:ok, :removed} <- Dispatch.disable_feed(dispatcher, feed_id) do
      {:ok, %{removed: feed_id}}
    else
      _missing -> {:error, "That feed is not followed by this dispatcher."}
    end
  end

  def call(dispatcher, "list_routing_rules", _args) do
    {:ok,
     dispatcher
     |> rules()
     |> Enum.map(fn rule ->
       %{
         rule_id: rule.id,
         feed_id: rule.dispatcher_feed_id,
         topic_id: rule.topic_id,
         match_kind: Atom.to_string(rule.match_kind),
         match_text: rule.match_text
       }
     end)}
  end

  def call(dispatcher, "create_routing_rule", args) do
    with {:ok, feed_id} <- id(args["feed_id"]),
         %{} = source <- Dispatch.get_source(dispatcher, feed_id),
         {:ok, rule} <- Dispatch.create_rule(source, rule_attrs(args)) do
      {:ok, %{rule_id: rule.id}}
    else
      reason -> {:error, rule_failure(reason, "Feed or topic not found in this dispatcher.")}
    end
  end

  def call(dispatcher, "update_routing_rule", args) do
    with {:ok, rule_id} <- id(args["rule_id"]),
         %{} = rule <- Dispatch.get_rule(dispatcher, rule_id),
         {:ok, rule} <- Dispatch.update_rule(rule, rule_attrs(args)) do
      {:ok, %{rule_id: rule.id}}
    else
      reason -> {:error, rule_failure(reason, "Rule not found in this dispatcher.")}
    end
  end

  def call(dispatcher, "delete_routing_rule", %{"rule_id" => rule_id}) do
    with {:ok, rule_id} <- id(rule_id),
         {:ok, :deleted} <- Dispatch.delete_rule(dispatcher, rule_id) do
      {:ok, %{deleted: rule_id}}
    else
      _missing -> {:error, "Rule not found in this dispatcher."}
    end
  end

  def call(dispatcher, "list_webhook_subscriptions", _args) do
    {:ok,
     dispatcher
     |> Webhooks.list()
     |> Enum.map(&%{subscription_id: &1.id, topic_id: &1.topic_id, url: &1.url, state: &1.state})}
  end

  def call(dispatcher, "create_webhook_subscription", args) do
    attrs = %{
      "topic_id" => args["topic_id"],
      "url" => args["url"],
      "created_by_telegram_id" => dispatcher.owner_telegram_id
    }

    case Webhooks.subscribe(dispatcher, attrs) do
      {:ok, subscription, secret} ->
        {:ok,
         %{
           subscription_id: subscription.id,
           topic_id: subscription.topic_id,
           url: subscription.url,
           secret: Base.url_encode64(secret, padding: false)
         }}

      {:error, %Ecto.Changeset{}} ->
        {:error, "Use a full HTTPS callback URL."}

      {:error, :topic_not_found} ->
        {:error, "Topic not found in this dispatcher."}

      {:error, :too_many_subscriptions} ->
        {:error, "This topic already has 20 webhooks."}

      {:error, _reason} ->
        {:error, "Webhook could not be created."}
    end
  end

  def call(dispatcher, "delete_webhook_subscription", %{"subscription_id" => subscription_id}) do
    with {:ok, subscription_id} <- id(subscription_id),
         {:ok, :revoked} <- Webhooks.revoke(dispatcher, subscription_id) do
      {:ok, %{deleted: subscription_id}}
    else
      _missing -> {:error, "Webhook not found in this dispatcher."}
    end
  end

  def call(dispatcher, "list_api_tokens", _args) do
    {:ok,
     dispatcher
     |> DispatcherTokens.list()
     |> Enum.map(&%{token_id: &1.id, name: &1.name, revoked: not is_nil(&1.revoked_at)})}
  end

  def call(dispatcher, "create_api_token", %{"name" => name}) do
    case DispatcherTokens.issue(dispatcher, bounded_name(name), dispatcher.owner_telegram_id) do
      {:ok, token} -> {:ok, %{token: token}}
      {:error, _changeset} -> {:error, "Token could not be created."}
    end
  end

  def call(dispatcher, "revoke_api_token", %{"token_id" => token_id}) do
    with {:ok, token_id} <- id(token_id),
         {:ok, :revoked} <- DispatcherTokens.revoke(dispatcher, token_id) do
      {:ok, %{revoked: token_id}}
    else
      _missing -> {:error, "Token not found in this dispatcher."}
    end
  end

  def call(_dispatcher, name, _args), do: {:error, "Unknown tool: #{name}"}

  defp rules(dispatcher) do
    dispatcher
    |> Dispatch.list_sources(100)
    |> Enum.flat_map(fn source ->
      Becerra.Dispatch.RoutingRule
      |> where([rule], rule.dispatcher_feed_id == ^source.id)
      |> order_by([rule], rule.id)
      |> Becerra.Repo.all()
    end)
  end

  defp rule_attrs(args) do
    %{
      "topic_id" => args["topic_id"],
      "match_kind" => args["match_kind"],
      "match_text" => args["match_text"]
    }
  end

  defp rule_message(%Ecto.Changeset{errors: errors}) do
    case Enum.find(errors, fn {field, _} -> field in [:match_text, :topic_id, :match_kind] end) do
      {_field, {message, _opts}} -> "Rule not saved: " <> message
      nil -> "Rule not saved."
    end
  end

  defp rule_failure({:error, %Ecto.Changeset{} = changeset}, _fallback),
    do: rule_message(changeset)

  defp rule_failure(_other, fallback), do: fallback

  defp feed_error(%Ecto.Changeset{}), do: "Use a full HTTP(S) feed URL."
  defp feed_error(_), do: "Feed could not be added."

  defp bounded_name(name) do
    case String.trim(to_string(name || "")) do
      "" -> "mcp"
      value -> String.slice(value, 0, 80)
    end
  end

  defp id(value) do
    case Integer.parse(to_string(value)) do
      {id, ""} when id > 0 -> {:ok, id}
      _invalid -> {:error, :invalid_id}
    end
  end
end
