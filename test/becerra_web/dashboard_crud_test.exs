defmodule BecerraWeb.DashboardCrudTest do
  use BecerraWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Becerra.Accounts
  alias Becerra.Authorization
  alias Becerra.Dispatch
  alias Becerra.Dispatch.{NotificationDispatcher, RoutingRule}
  alias Becerra.Feeds
  alias Becerra.Feeds.Feed
  alias Becerra.Repo

  setup do
    {:ok, :authorized} = Authorization.authorize(999, 42)

    {:ok, dispatcher} =
      Dispatch.register_dispatcher(%{
        owner_telegram_id: 42,
        forum_chat_id: -1001,
        title: "Release team"
      })

    {:ok, topic} =
      Dispatch.register_topic(dispatcher, %{name: "Releases", telegram_thread_id: 12})

    {:ok, user} = Accounts.register(%{name: "Pepe", username: "pepe", password: "twelve chars!"})
    {:ok, _} = Accounts.link_telegram(user, 42)

    %{dispatcher: dispatcher, topic: topic, user: user}
  end

  defp forum_path(dispatcher), do: ~p"/dashboard/forums/#{dispatcher.forum_chat_id}"

  defp feed_path(dispatcher, feed_id),
    do: ~p"/dashboard/forums/#{dispatcher.forum_chat_id}/feeds/#{feed_id}"

  test "the overview shows aggregate counts for the signed-in user", ctx do
    {:ok, feed} = Feeds.create_feed(%{url: "https://example.org/news.rss"})
    {:ok, _source} = Dispatch.enable_feed(ctx.dispatcher, feed)

    {:ok, view, _html} = live(signed_in_conn(ctx.user), ~p"/dashboard")

    assert has_element?(view, "#dashboard-forum-count", "1")
    assert has_element?(view, "#dashboard-feed-count", "1")
    # General plus the bound Releases topic.
    assert has_element?(view, "#dashboard-topic-count", "2")
    assert has_element?(view, "#dashboard-user-count", "1")
    assert has_element?(view, "#dashboard-delivered-count", "0")
    assert has_element?(view, "#dashboard-error-feed-count", "0")
    assert has_element?(view, "#dashboard-forums-card[href='/dashboard/forums']")
  end

  test "the forums list shows forum names, not chat ids", ctx do
    {:ok, view, html} = live(signed_in_conn(ctx.user), ~p"/dashboard/forums")

    assert has_element?(view, "#forum-row-#{ctx.dispatcher.id}")
    assert has_element?(view, "#forum-link-#{ctx.dispatcher.id}", "Release team")
    refute html =~ "Forum -1001"

    # An untitled forum falls back to a masked label, never the raw chat id.
    {:ok, _} = Dispatch.update_dispatcher(ctx.dispatcher, %{title: nil})
    {:ok, view, _html} = live(signed_in_conn(ctx.user), ~p"/dashboard/forums")

    assert has_element?(view, "#forum-link-#{ctx.dispatcher.id}", "Forum -1…01")
  end

  test "the invite copy button appears only when an invite link is set", ctx do
    {:ok, view, _html} = live(signed_in_conn(ctx.user), ~p"/dashboard/forums")
    refute has_element?(view, "#copy-invite-#{ctx.dispatcher.id}")

    {:ok, _} = Dispatch.update_dispatcher(ctx.dispatcher, %{invite_url: "https://t.me/+abc"})
    {:ok, view, _html} = live(signed_in_conn(ctx.user), ~p"/dashboard/forums")

    assert has_element?(view, "#copy-invite-#{ctx.dispatcher.id}")
  end

  test "forum name and invite link are editable from the dashboard", ctx do
    {:ok, view, _html} = live(signed_in_conn(ctx.user), forum_path(ctx.dispatcher))

    view
    |> form("#update-forum-form", %{
      "title" => "Core team",
      "invite_url" => "https://t.me/+xyz"
    })
    |> render_submit()

    dispatcher = Repo.get!(NotificationDispatcher, ctx.dispatcher.id)
    assert dispatcher.title == "Core team"
    assert dispatcher.invite_url == "https://t.me/+xyz"
    assert has_element?(view, "#forum-copy-invite")

    view
    |> form("#update-forum-form", %{"invite_url" => "javascript:alert(1)"})
    |> render_submit()

    assert Repo.get!(NotificationDispatcher, ctx.dispatcher.id).invite_url == "https://t.me/+xyz"
  end

  test "feeds and routing rules are managed end to end from the dashboard", ctx do
    {:ok, view, _html} = live(signed_in_conn(ctx.user), forum_path(ctx.dispatcher))

    view
    |> form("#add-feed-form", %{
      "url" => "https://example.org/news.rss",
      "source_type" => "feed"
    })
    |> render_submit()

    feed = Repo.get_by!(Feed, url: "https://example.org/news.rss")
    assert has_element?(view, "#feed-link-#{feed.id}")
    source = Dispatch.get_source(ctx.dispatcher, feed.id)

    {:ok, feed_view, _html} =
      live(signed_in_conn(ctx.user), feed_path(ctx.dispatcher, feed.id))

    assert feed_view |> element("#feed-details") |> render() =~ "https://example.org/news.rss"

    html =
      feed_view
      |> form("#create-rule-form", %{
        "topic_id" => to_string(ctx.topic.id),
        "match_kind" => "title_contains",
        "match_text" => "Release"
      })
      |> render_submit()

    assert html =~ "Routing rule added"

    assert [%RoutingRule{match_kind: :title_contains, match_text: "Release"} = rule] =
             Repo.all(RoutingRule)

    assert [%{name: "Releases"}] = Dispatch.route_topics(source, "New Release")
    assert [%{name: "General"}] = Dispatch.route_topics(source, "Issue closed")

    feed_view
    |> form("#update-rule-#{rule.id}", %{
      "rule_id" => to_string(rule.id),
      "topic_id" => to_string(ctx.topic.id),
      "match_kind" => "all",
      "match_text" => ""
    })
    |> render_submit()

    assert %RoutingRule{match_kind: :all, match_text: nil} = Repo.get!(RoutingRule, rule.id)

    assert feed_view |> element("#delete-rule-#{rule.id}") |> render_click() =~
             "Routing rule deleted"

    assert Repo.aggregate(RoutingRule, :count) == 0

    view
    |> element("#remove-feed-#{source.id}")
    |> render_click() =~ "Feed removed"

    assert Repo.aggregate(Becerra.Dispatch.DispatcherFeed, :count) == 0
    refute feed.id in Feeds.pollable_feed_ids()
  end

  test "the integration forms still reveal and dismiss new credentials", ctx do
    {:ok, view, _html} = live(signed_in_conn(ctx.user), forum_path(ctx.dispatcher))

    view
    |> form("#add-webhook-form", %{
      "topic_id" => to_string(ctx.topic.id),
      "url" => "https://example.org/hooks/releases"
    })
    |> render_submit()

    assert has_element?(view, "#dashboard-new-secret pre")
    view |> element("#dashboard-dismiss-secret") |> render_click()
    refute has_element?(view, "#dashboard-new-secret")

    view
    |> form("#issue-token-form", %{"name" => "release agent"})
    |> render_submit()

    assert has_element?(view, "#dashboard-new-secret pre")
    view |> element("#dashboard-dismiss-secret") |> render_click()
    refute has_element?(view, "#dashboard-new-secret")
  end

  test "an invalid filter is reported instead of being saved", ctx do
    {:ok, feed} = Feeds.create_feed(%{url: "https://example.org/rss"})
    {:ok, _source} = Dispatch.enable_feed(ctx.dispatcher, feed)

    {:ok, view, _html} = live(signed_in_conn(ctx.user), feed_path(ctx.dispatcher, feed.id))

    html =
      view
      |> form("#create-rule-form", %{
        "topic_id" => to_string(ctx.topic.id),
        "match_kind" => "title_contains",
        "match_text" => "   "
      })
      |> render_submit()

    assert html =~ "Rule not saved"
    assert Repo.aggregate(RoutingRule, :count) == 0
  end

  test "edit, validate, cancel and clear a forum's link template", ctx do
    url = "https://example.org/news.rss"
    original = "https://reader.example/%{url}"
    {:ok, forum, _html} = live(signed_in_conn(ctx.user), forum_path(ctx.dispatcher))

    forum
    |> form("#add-feed-form", %{"url" => url, "link_template" => original})
    |> render_submit()

    feed = Repo.get_by!(Feed, url: url)
    assert is_nil(feed.link_template)
    {:ok, view, _html} = live(signed_in_conn(ctx.user), feed_path(ctx.dispatcher, feed.id))
    assert has_element?(view, "#link-template-value", original)

    view |> element("#edit-link-template") |> render_click()
    assert has_element?(view, "#feed-link-template[value='#{original}']")
    submit_template(view, "https://unwall.app/")
    assert has_element?(view, "#feed-link-template-errors", "%{url}")
    assert Dispatch.get_source(ctx.dispatcher, feed.id).link_template == original

    view |> element("#cancel-link-template") |> render_click()
    refute has_element?(view, "#link-template-form")
    view |> element("#edit-link-template") |> render_click()
    assert has_element?(view, "#feed-link-template[value='#{original}']")

    template = "https://unwall.app/%{url}"
    submit_template(view, "  #{template}  ")
    assert has_element?(view, "#link-template-value", template)
    assert Dispatch.get_source(ctx.dispatcher, feed.id).link_template == template

    view |> element("#edit-link-template") |> render_click()
    submit_template(view, "")
    refute has_element?(view, "#link-template-value code")
    assert is_nil(Dispatch.get_source(ctx.dispatcher, feed.id).link_template)
  end

  defp submit_template(view, value) do
    view
    |> form("#link-template-form", %{"source" => %{"link_template" => value}})
    |> render_submit()
  end

  test "a second account never sees someone else's dispatcher", ctx do
    {:ok, :authorized} = Authorization.authorize(999, 43)

    {:ok, outsider} =
      Accounts.register(%{name: "Other", username: "other", password: "twelve chars!"})

    {:ok, _} = Accounts.link_telegram(outsider, 43)

    {:ok, feed} = Feeds.create_feed(%{url: "https://example.org/news.rss"})
    {:ok, _source} = Dispatch.enable_feed(ctx.dispatcher, feed)

    {:ok, view, _html} = live(signed_in_conn(outsider), ~p"/dashboard")
    assert has_element?(view, "#dashboard-forum-count", "0")

    {:ok, view, _html} = live(signed_in_conn(outsider), ~p"/dashboard/forums")
    assert has_element?(view, "#forums-empty")
    refute has_element?(view, "#forum-row-#{ctx.dispatcher.id}")

    {:ok, view, _html} = live(signed_in_conn(outsider), forum_path(ctx.dispatcher))
    assert has_element?(view, "#forum-not-found")

    {:ok, view, _html} = live(signed_in_conn(outsider), feed_path(ctx.dispatcher, feed.id))
    assert has_element?(view, "#feed-not-found")
    refute has_element?(view, "#edit-link-template")

    render_submit(view, "update_link_template", %{
      "source" => %{"link_template" => "https://reader.example/%{url}"}
    })

    assert is_nil(Dispatch.get_source(ctx.dispatcher, feed.id).link_template)
  end

  test "the instance owner sees every dispatcher", ctx do
    {:ok, _} = Accounts.link_telegram(ctx.user, 999)

    {:ok, view, _html} = live(signed_in_conn(ctx.user), ~p"/dashboard/forums")
    assert has_element?(view, "#forum-row-#{ctx.dispatcher.id}")

    {:ok, view, _html} = live(signed_in_conn(ctx.user), forum_path(ctx.dispatcher))
    assert has_element?(view, "#forum-settings")
  end

  defp signed_in_conn(user) do
    build_conn() |> Plug.Test.init_test_session(%{"user_id" => user.id})
  end
end
