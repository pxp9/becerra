# Run by mix ecto.setup in dev only. Running this script in another environment is a no-op.
if Application.get_env(:becerra, :dev_seeds, false) do
  alias Becerra.Accounts
  alias Becerra.Accounts.{Password, User}
  alias Becerra.Authorization
  alias Becerra.Dispatch
  alias Becerra.Dispatch.DispatcherFeed
  alias Becerra.Feeds
  alias Becerra.Repo
  alias Ecto.Changeset

  if not match?([[true]], Repo.query!("SELECT to_regclass('users') IS NOT NULL").rows) do
    raise "Run mix ecto.setup to create and migrate the development database before seeding"
  end

  owner_id = Authorization.owner_id()
  username = "pmarquez"
  password = "pmarquez"

  {:ok, :seeded} =
    Repo.transact(fn ->
      user = Accounts.get_by_username(username) || %User{name: "Local preview owner"}

      if linked = Accounts.get_by_telegram_id(owner_id) do
        if linked.id != user.id do
          raise "BOT_OWNER is already linked to another local account. Unlink it before seeding pmarquez."
        end
      end

      # Store a normal hash without making the demo password valid for public sign-up.
      hash =
        if Password.verify(password, user.password_hash),
          do: user.password_hash,
          else: Password.hash(password)

      user
      |> User.profile_changeset(%{username: username})
      |> Changeset.put_change(:password_hash, hash)
      |> Changeset.put_change(:telegram_user_id, owner_id)
      |> Repo.insert_or_update!()

      chat_id = -1_005_689_244_167

      forum =
        case Dispatch.get_dispatcher(chat_id) do
          nil ->
            {:ok, forum} =
              Dispatch.register_dispatcher(%{forum_chat_id: chat_id, owner_telegram_id: owner_id})

            forum

          forum ->
            forum
        end

      {:ok, feed} =
        Feeds.get_or_create_feed("https://rss.nytimes.com/services/xml/rss/nyt/Technology.xml")

      # Link the feed without enable_feed/2, which enqueues an immediate poll.
      if is_nil(Dispatch.get_source(forum, feed.id)) do
        Repo.insert!(%DispatcherFeed{dispatcher_id: forum.id, feed_id: feed.id})
      end

      {:ok, :seeded}
    end)
end
