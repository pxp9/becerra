defmodule BecerraWeb.DashboardCrudTest do
  use BecerraWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Becerra.Accounts
  alias Becerra.Authorization
  alias Becerra.Dispatch
  alias Becerra.Dispatch.{DispatcherFeed, RoutingRule, Topic}
  alias Becerra.Feeds
  alias Becerra.Repo

  setup do
    {:ok, :authorized} = Authorization.authorize(999, 42)

    {:ok, dispatcher} =
      Dispatch.register_dispatcher(%{owner_telegram_id: 42, forum_chat_id: -1001})

    {:ok, topic} =
      Dispatch.register_topic(dispatcher, %{name: "Releases", telegram_thread_id: 12})

    {:ok, user} = Accounts.register(%{name: "Pepe", username: "pepe", password: "twelve chars!"})
    {:ok, _} = Accounts.link_telegram(user, 42)

    %{dispatcher: dispatcher, topic: topic, user: user}
  end

  test "feeds and routing rules are managed end to end from the dashboard", ctx do
    {:ok, view, _html} = live(signed_in_conn(ctx.user), ~p"/dashboard")

    assert has_element?(
             view,
             "#nav-dashboard[href='/dashboard'][aria-current='page']",
             "Dashboard"
           )

    assert has_element?(view, "#dashboard-group-count", "1")
    assert has_element?(view, "#dashboard-feed-count", "0")
    assert has_element?(view, "#forum-#{ctx.dispatcher.id}")
    assert has_element?(view, "#add-webhook-#{ctx.dispatcher.id}")
    assert has_element?(view, "#issue-token-#{ctx.dispatcher.id}")
    refute has_element?(view, "#dashboard-empty")

    view
    |> form("#add-feed-#{ctx.dispatcher.id}", %{"url" => "https://example.org/news.rss"})
    |> render_submit()

    assert feed = Repo.get_by(Becerra.Feeds.Feed, url: "https://example.org/news.rss")
    assert source = Dispatch.get_source(ctx.dispatcher, feed.id)
    assert has_element?(view, "#dashboard-feed-count", "1")

    html =
      view
      |> form("#create-rule-#{source.id}", %{
        "feed_id" => feed.id,
        "topic_id" => ctx.topic.id,
        "match_kind" => "title_contains",
        "match_text" => "Release"
      })
      |> render_submit()

    assert html =~ "Routing rule added"

    assert [%RoutingRule{match_kind: :title_contains, match_text: "Release"} = rule] =
             Repo.all(RoutingRule)

    source = Dispatch.get_source(ctx.dispatcher, feed.id)
    assert [%Topic{name: "Releases"}] = Dispatch.route_topics(source, "New Release")
    assert [%Topic{name: "General"}] = Dispatch.route_topics(source, "Issue closed")

    view
    |> form("#update-rule-#{rule.id}", %{
      "rule_id" => rule.id,
      "topic_id" => ctx.topic.id,
      "match_kind" => "all",
      "match_text" => ""
    })
    |> render_submit()

    assert %RoutingRule{match_kind: :all, match_text: nil} = Repo.get!(RoutingRule, rule.id)

    assert view |> element("button[phx-click=delete_rule]") |> render_click() =~
             "Routing rule deleted"

    assert Repo.aggregate(RoutingRule, :count) == 0

    assert view |> element("button[phx-click=remove_feed]") |> render_click() =~
             "Feed removed"

    assert Repo.aggregate(DispatcherFeed, :count) == 0
    refute feed.id in Feeds.pollable_feed_ids()
  end

  test "the integration forms still reveal and dismiss new credentials", ctx do
    {:ok, view, _html} = live(signed_in_conn(ctx.user), ~p"/dashboard")

    view
    |> form("#add-webhook-#{ctx.dispatcher.id}", %{
      "topic_id" => ctx.topic.id,
      "url" => "https://example.org/hooks/releases"
    })
    |> render_submit()

    assert has_element?(view, "#dashboard-webhook-count", "1")
    assert has_element?(view, "#dashboard-new-secret pre")
    view |> element("#dashboard-dismiss-secret") |> render_click()
    refute has_element?(view, "#dashboard-new-secret")

    view
    |> form("#issue-token-#{ctx.dispatcher.id}", %{"name" => "release agent"})
    |> render_submit()

    assert has_element?(view, "#dashboard-new-secret pre")
    view |> element("#dashboard-dismiss-secret") |> render_click()
    refute has_element?(view, "#dashboard-new-secret")
  end

  test "an invalid filter is reported instead of being saved", ctx do
    {:ok, feed} = Feeds.create_feed(%{url: "https://example.org/rss"})
    {:ok, _source} = Dispatch.enable_feed(ctx.dispatcher, feed)
    {:ok, view, _html} = live(signed_in_conn(ctx.user), ~p"/dashboard")

    html =
      view
      |> form("form[phx-submit=create_rule]", %{
        "feed_id" => feed.id,
        "topic_id" => ctx.topic.id,
        "match_kind" => "title_contains",
        "match_text" => "   "
      })
      |> render_submit()

    assert html =~ "Rule not saved"
    assert Repo.aggregate(RoutingRule, :count) == 0
  end

  test "a second account never sees someone else's dispatcher", ctx do
    {:ok, :authorized} = Authorization.authorize(999, 43)

    {:ok, outsider} =
      Accounts.register(%{name: "Other", username: "other", password: "twelve chars!"})

    {:ok, _} = Accounts.link_telegram(outsider, 43)

    {:ok, view, _html} = live(signed_in_conn(outsider), ~p"/dashboard")

    assert has_element?(view, "#dashboard-empty")
    assert has_element?(view, "#dashboard-group-count", "0")
    refute has_element?(view, "#forum-#{ctx.dispatcher.id}")
  end

  defp signed_in_conn(user) do
    build_conn() |> Plug.Test.init_test_session(%{"user_id" => user.id})
  end
end
