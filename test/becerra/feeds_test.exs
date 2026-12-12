defmodule Becerra.FeedsTest do
  use Becerra.DataCase, async: true
  use Oban.Testing, repo: Becerra.Repo

  alias Becerra.Dispatch
  alias Becerra.Dispatch.{DispatcherFeed, TopicEvent}
  alias Becerra.Feeds
  alias Becerra.Feeds.{Entry, Feed, Fetcher, PollFeed, SchedulePolls}
  alias Becerra.Telegram.DeliverTopicEvent

  setup do
    {:ok, feed} = Feeds.create_feed(%{url: "https://example.org/releases.rss"})

    {:ok, dispatcher} =
      Dispatch.register_dispatcher(%{owner_telegram_id: 42, forum_chat_id: -1001})

    {:ok, source} = Dispatch.enable_feed(dispatcher, feed)
    %{feed: feed, dispatcher: dispatcher, source: source}
  end

  test "each enabled source is scheduled once regardless of origin or dispatcher count",
       %{feed: feed, dispatcher: dispatcher} do
    {:ok, other} = Dispatch.register_dispatcher(%{owner_telegram_id: 43, forum_chat_id: -1002})
    {:ok, _source} = Dispatch.enable_feed(other, feed)
    {:ok, _inactive} = Feeds.create_feed(%{url: "https://example.org/unused"})
    {:ok, second} = Feeds.create_feed(%{url: "http://rss.example.net:8080/releases.rss"})
    {:ok, _source} = Dispatch.enable_feed(dispatcher, second)

    assert :ok = perform_job(SchedulePolls, %{})
    assert :ok = perform_job(SchedulePolls, %{})
    ids = Enum.map(all_enqueued(worker: PollFeed), & &1.args["feed_id"])
    assert Enum.sort(ids) == [feed.id, second.id]

    Req.Test.expect(Fetcher, fn conn ->
      assert conn.host == "rss.example.net"
      assert conn.port == 8080
      Plug.Conn.send_resp(conn, 200, rss([{"one", "First entry"}]))
    end)

    assert :ok = perform_job(PollFeed, %{feed_id: second.id})
    assert %Feed{last_fetched_at: %DateTime{}} = Repo.get!(Feed, second.id)
  end

  test "only valid HTTP(S) feed URLs are accepted" do
    for url <- [
          "ftp://example.org/feed",
          "https://user:password@example.org/feed",
          "https://example.org:0/feed"
        ] do
      assert {:error, changeset} = Feeds.get_or_create_feed(url)
      assert errors_on(changeset).url != []
    end
  end

  test "delivers the first snapshot and then only new entries, without duplicate topic events",
       %{feed: feed, source: source, dispatcher: dispatcher} do
    releases = topic!(dispatcher, "Releases", 10)
    updates = topic!(dispatcher, "Updates", 11)
    {:ok, _rule} = Dispatch.create_rule(source, %{topic_id: updates.id, match_kind: :all})
    {:ok, _rule} = Dispatch.create_rule(source, %{topic_id: releases.id, match_kind: :all})

    {:ok, _rule} =
      Dispatch.create_rule(source, %{
        topic_id: releases.id,
        match_kind: :title_contains,
        match_text: "release"
      })

    {:ok, other} = Dispatch.register_dispatcher(%{owner_telegram_id: 43, forum_chat_id: -1002})
    {:ok, other_source} = Dispatch.enable_feed(other, feed)
    [general] = Dispatch.route_topics(other_source, nil)

    original = {"old", "old release"}
    latest = {"new", "NEW Release"}
    expect_feed([original], ~s("v1"))

    assert :ok = perform_job(PollFeed, %{feed_id: feed.id})
    assert Repo.aggregate(Entry, :count) == 1
    assert Repo.aggregate(TopicEvent, :count) == 3

    assert Enum.sort(
             Enum.map(all_enqueued(worker: DeliverTopicEvent), & &1.args["topic_event_id"])
           ) ==
             Repo.all(from event in TopicEvent, order_by: event.id, select: event.id)

    expect_feed([latest, original, latest], ~s("v2"), ~s("v1"))
    assert :ok = perform_job(PollFeed, %{feed_id: feed.id})

    expect_feed([latest, original], ~s("v2"), ~s("v2"))
    assert :ok = perform_job(PollFeed, %{feed_id: feed.id})
    assert Repo.aggregate(Entry, :count) == 2

    assert [%{title: "NEW Release"} = entry] =
             Repo.all(from e in Entry, where: e.title == "NEW Release")

    topic_ids = Repo.all(from e in TopicEvent, where: e.entry_id == ^entry.id, select: e.topic_id)
    assert Enum.sort(topic_ids) == Enum.sort([releases.id, updates.id, general.id])
    assert Repo.aggregate(TopicEvent, :count) == 6
    assert length(all_enqueued(worker: DeliverTopicEvent)) == 6
    assert %Feed{etag: ~s("v2"), last_fetched_at: %DateTime{}} = Repo.get!(Feed, feed.id)
  end

  test "queues the latest ten on subscription, then all unseen entries in chronological order",
       %{feed: feed} do
    snapshot = Enum.map([12, 10, 11 | Enum.to_list(9..1//-1)], &dated_entry/1)
    expect_feed(snapshot, ~s("v1"))

    assert :ok = perform_job(PollFeed, %{feed_id: feed.id})
    assert Repo.aggregate(Entry, :count) == 12
    assert queued_titles() == Enum.map(3..12, &"Entry #{&1}")

    updates = Enum.map([24, 22, 23 | Enum.to_list(21..13//-1)], &dated_entry/1)
    expect_feed(updates ++ snapshot, ~s("v2"), ~s("v1"))

    assert :ok = perform_job(PollFeed, %{feed_id: feed.id})
    assert queued_titles() == Enum.map(3..24, &"Entry #{&1}")
  end

  test "a not-modified response keeps the previous ETag and creates no entries", %{feed: feed} do
    expect_feed([{"one", "Already seen"}], ~s("v1"))
    assert :ok = perform_job(PollFeed, %{feed_id: feed.id})
    previous = Repo.get!(Feed, feed.id)

    Req.Test.expect(Fetcher, fn conn ->
      assert Plug.Conn.get_req_header(conn, "if-none-match") == [~s("v1")]
      Plug.Conn.send_resp(conn, 304, "")
    end)

    assert :ok = perform_job(PollFeed, %{feed_id: feed.id})
    assert %Feed{etag: ~s("v1"), last_fetched_at: fetched_at} = Repo.get!(Feed, feed.id)
    assert DateTime.compare(fetched_at, previous.last_fetched_at) == :gt
    assert Repo.aggregate(Entry, :count) == 1
    assert Repo.aggregate(TopicEvent, :count) == 1
  end

  test "a second dispatcher gets the current feed, not the archive, without replaying it for the first",
       ctx do
    old = {"old", "Archived entry"}
    current = {"current", "Current entry"}

    expect_feed([current, old], ~s("v1"))
    assert :ok = perform_job(PollFeed, %{feed_id: ctx.feed.id})

    [existing_job] = all_enqueued(worker: PollFeed)
    future = DateTime.add(DateTime.utc_now(:microsecond), 300, :second)

    existing_job
    |> Ecto.Changeset.change(scheduled_at: future)
    |> Repo.update!()

    {:ok, other} = Dispatch.register_dispatcher(%{owner_telegram_id: 43, forum_chat_id: -1002})
    {:ok, new_source} = Dispatch.enable_feed(other, ctx.feed)
    assert %DateTime{} = new_source.initial_pending_at
    assert [job] = all_enqueued(worker: PollFeed)
    assert job.id == existing_job.id
    assert job.args["feed_id"] == ctx.feed.id
    assert DateTime.before?(job.scheduled_at, future)

    # The initial snapshot needs the body, even though the shared feed already has an ETag.
    expect_feed([current], ~s("v2"))
    assert :ok = perform_job(PollFeed, %{feed_id: ctx.feed.id})

    [general] = Dispatch.route_topics(new_source, nil)

    assert ["Current entry"] =
             Repo.all(
               from te in TopicEvent,
                 join: item in assoc(te, :entry),
                 where: te.topic_id == ^general.id,
                 select: item.title
             )

    assert is_nil(Repo.get!(DispatcherFeed, new_source.id).initial_pending_at)
    assert Repo.aggregate(TopicEvent, :count) == 3
    assert length(all_enqueued(worker: DeliverTopicEvent)) == 3
  end

  test "a 304 does not consume a subscription created while the request was in flight", %{
    feed: feed
  } do
    expect_feed([{"one", "Current item"}], ~s("v1"))
    assert :ok = perform_job(PollFeed, %{feed_id: feed.id})

    {:ok, other} = Dispatch.register_dispatcher(%{owner_telegram_id: 43, forum_chat_id: -1002})

    Req.Test.expect(Fetcher, fn conn ->
      assert Plug.Conn.get_req_header(conn, "if-none-match") == [~s("v1")]
      assert {:ok, _source} = Dispatch.enable_feed(other, feed)
      Plug.Conn.send_resp(conn, 304, "")
    end)

    assert {:snooze, 1} = perform_job(PollFeed, %{feed_id: feed.id})
    assert Dispatch.initial_poll_pending?(feed.id)

    expect_feed([{"one", "Current item"}], ~s("v1"))
    assert :ok = perform_job(PollFeed, %{feed_id: feed.id})
    refute Dispatch.initial_poll_pending?(feed.id)
    assert Repo.aggregate(TopicEvent, :count) == 2
  end

  test "an HTML index feed ingests entries with absolute URLs and deduplicates across polls",
       %{dispatcher: dispatcher} do
    {:ok, index_feed} =
      Feeds.create_feed(%{
        url: "https://eep.example.org/",
        source_type: "index",
        link_selector: "main a"
      })

    {:ok, _source} = Dispatch.enable_feed(dispatcher, index_feed)

    Req.Test.expect(Fetcher, fn conn ->
      assert conn.request_path == "/"

      conn
      |> Plug.Conn.put_resp_header("content-type", "text/html")
      |> Plug.Conn.put_resp_header("etag", ~s("v1"))
      |> Plug.Conn.send_resp(200, index_html())
    end)

    assert :ok = perform_job(PollFeed, %{feed_id: index_feed.id})

    entries = Repo.all(from entry in Entry, where: entry.feed_id == ^index_feed.id)

    assert Enum.map(entries, &{&1.title, &1.url}) |> Enum.sort() ==
             [
               {"First proposal", "https://eep.example.org/proposals/1"},
               {"Second proposal", "https://other.example/p/2"}
             ]

    assert %Feed{etag: ~s("v1"), last_fetched_at: %DateTime{}} =
             Repo.get!(Feed, index_feed.id)

    # An unchanged index page yields no duplicate deliveries.
    Req.Test.expect(Fetcher, fn conn ->
      assert Plug.Conn.get_req_header(conn, "if-none-match") == [~s("v1")]
      Plug.Conn.send_resp(conn, 304, "")
    end)

    assert :ok = perform_job(PollFeed, %{feed_id: index_feed.id})
    assert Repo.aggregate(Entry, :count) == 2
    assert Repo.aggregate(TopicEvent, :count) == 2

    # A changed index page only adds the new entry.
    Req.Test.expect(Fetcher, fn conn ->
      conn
      |> Plug.Conn.put_resp_header("content-type", "text/html")
      |> Plug.Conn.put_resp_header("etag", ~s("v2"))
      |> Plug.Conn.send_resp(200, index_html("<a href=\"/proposals/3\">Third proposal</a>"))
    end)

    assert :ok = perform_job(PollFeed, %{feed_id: index_feed.id})
    assert Repo.aggregate(Entry, :count) == 3
    assert Repo.aggregate(TopicEvent, :count) == 3
  end

  test "a link template must contain the URL placeholder exactly once and stay valid" do
    for template <- ["https://unwall.app/reader", "%{url} %{url}", "javascript:%{url}"] do
      assert {:error, changeset} =
               Feeds.create_feed(%{
                 url: "https://example.org/#{:erlang.phash2(template)}.rss",
                 link_template: template
               })

      assert errors_on(changeset)[:link_template], "expected an error for #{inspect(template)}"
    end

    assert {:ok, feed} =
             Feeds.create_feed(%{
               url: "https://example.org/rewritten.rss",
               link_template: "https://unwall.app/%{url}"
             })

    assert feed.link_template == "https://unwall.app/%{url}"
    assert feed.source_type == "feed"
  end

  test "the source type is restricted to feeds and index pages" do
    assert {:error, changeset} =
             Feeds.create_feed(%{url: "https://example.org/bad.rss", source_type: "html"})

    assert errors_on(changeset)[:source_type]
  end

  test "the recurring schedule waits five minutes after a successful fetch", %{feed: feed} do
    assert [{id, _now}] = Feeds.poll_schedule()
    assert id == feed.id
    expect_feed([{"first", "Current item"}], ~s("v1"))
    assert :ok = perform_job(PollFeed, %{feed_id: feed.id})

    fetched_at = Repo.get!(Feed, feed.id).last_fetched_at
    assert [] == Feeds.poll_schedule(DateTime.add(fetched_at, 239, :second))
    assert [{^id, due_at}] = Feeds.poll_schedule(DateTime.add(fetched_at, 240, :second))
    assert due_at == DateTime.add(fetched_at, 300, :second)
  end

  test "an existing subscription without a pending marker does not replay on upgrade", ctx do
    Repo.update_all(from(s in DispatcherFeed, where: s.id == ^ctx.source.id),
      set: [initial_pending_at: nil]
    )

    expect_feed([{"old", "Already present before upgrade"}], ~s("v1"))
    assert :ok = perform_job(PollFeed, %{feed_id: ctx.feed.id})
    assert Repo.aggregate(Entry, :count) == 1
    assert Repo.aggregate(TopicEvent, :count) == 0
    refute_enqueued(worker: DeliverTopicEvent)
  end

  test "normalizes Atom release entries and stores UTC publication times", %{feed: feed} do
    Req.Test.expect(Fetcher, fn conn ->
      Plug.Conn.send_resp(conn, 200, """
      <feed xmlns="http://www.w3.org/2005/Atom">
        <title>Releases</title>
        <id>https://example.org/releases</id>
        <entry>
          <id>tag:example.org,2026:release-1</id>
          <title>Release 1</title>
          <link href="https://example.org/releases/1"/>
          <published>2026-11-28T22:00:00+01:00</published>
        </entry>
      </feed>
      """)
    end)

    assert :ok = perform_job(PollFeed, %{feed_id: feed.id})

    assert [
             %Entry{
               title: "Release 1",
               url: "https://example.org/releases/1",
               published_at: published
             }
           ] =
             Repo.all(Entry)

    assert DateTime.compare(published, ~U[2026-11-28 21:00:00Z]) == :eq
  end

  test "does not follow redirects or mark a failed poll as successful", %{feed: feed} do
    Req.Test.expect(Fetcher, fn conn ->
      conn
      |> Plug.Conn.put_resp_header("location", "https://outside.example/other.rss")
      |> Plug.Conn.send_resp(302, "")
    end)

    assert {:error, {:http_status, 302}} = perform_job(PollFeed, %{feed_id: feed.id})
    assert %Feed{last_fetched_at: nil, etag: nil} = Repo.get!(Feed, feed.id)
    assert Repo.aggregate(Entry, :count) == 0
  end

  test "ignores a stale poll result instead of overwriting the successful poll", %{feed: feed} do
    expect_feed([{"one", "Baseline"}], ~s("v1"))
    assert :ok = perform_job(PollFeed, %{feed_id: feed.id})

    assert {:ok, :skipped} = Feeds.record_poll(feed, :not_modified)
    assert %Feed{etag: ~s("v1"), last_fetched_at: %DateTime{}} = Repo.get!(Feed, feed.id)
  end

  defp topic!(dispatcher, name, thread_id) do
    {:ok, topic} =
      Dispatch.register_topic(dispatcher, %{name: name, telegram_thread_id: thread_id})

    topic
  end

  defp index_html(extra_link \\ nil) do
    extra = if extra_link, do: "\n    #{extra_link}", else: ""

    """
    <html><body>
    <header><a href=\"/login\">Login</a></header>
    <main>
      <a href=\"/proposals/1\">First proposal</a>
      <a href=\"https://other.example/p/2\">Second proposal</a>#{extra}
    </main>
    </body></html>
    """
  end

  defp expect_feed(items, etag, previous_etag \\ nil) do
    Req.Test.expect(Fetcher, fn conn ->
      assert conn.method == "GET"
      assert conn.request_path == "/releases.rss"
      assert Plug.Conn.get_req_header(conn, "if-none-match") == List.wrap(previous_etag)

      conn
      |> Plug.Conn.put_resp_header("content-type", "application/rss+xml")
      |> Plug.Conn.put_resp_header("etag", etag)
      |> Plug.Conn.send_resp(200, rss(items))
    end)
  end

  defp queued_titles do
    titles =
      Repo.all(
        from event in TopicEvent,
          join: entry in assoc(event, :entry),
          select: {event.id, entry.title}
      )
      |> Map.new()

    all_enqueued(worker: DeliverTopicEvent)
    |> Enum.sort_by(& &1.id)
    |> Enum.map(&Map.fetch!(titles, &1.args["topic_event_id"]))
  end

  defp dated_entry(number) do
    date = DateTime.add(~U[2026-01-01 12:00:00Z], number, :day)
    pub_date = Calendar.strftime(date, "%a, %d %b %Y %H:%M:%S GMT")
    {Integer.to_string(number), "Entry #{number}", "<pubDate>#{pub_date}</pubDate>"}
  end

  defp rss(items) do
    entries =
      Enum.map_join(items, fn
        {id, title} -> rss_item(id, title, "")
        {id, title, extra} -> rss_item(id, title, extra)
      end)

    """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0"><channel>
      <title>Releases</title>
      <link>https://example.org/releases</link>
      <description>Software release feed</description>
      #{entries}
    </channel></rss>
    """
  end

  defp rss_item(id, title, extra) do
    """
    <item><guid>#{id}</guid><title>#{title}</title><link>https://example.org/releases/#{id}</link>#{extra}</item>
    """
  end
end
