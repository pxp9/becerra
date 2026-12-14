<p align="center">
  <img src="priv/static/images/becerra-logo.svg" alt="" width="240">
</p>

<h1 align="center">Becerra</h1>

Becerra brings RSS and Atom feeds into Telegram forum groups. Follow the sites
you care about and send new posts to the topics where they belong.

## What it does

- **Follow feeds.** Add a blog, changelog, or news feed. Becerra starts with up to
  10 recent entries, then checks for new ones. Each batch goes from oldest to newest.
- **Route posts to topics.** Send entries with “Release” in the title to a
  Releases topic, for example. Entries that match no rules go to General.
- **Manage it from Telegram or the dashboard.** The bot and dashboard let you
  manage feeds and routing. The dashboard also shows delivery status and lets
  you manage webhooks and API tokens.
- **Connect other tools.** Signed HTTPS webhooks let other apps follow a topic.
  The MCP server lets compatible clients manage feeds, rules, and subscriptions.

Run `/subscribe` inside a forum topic to route every entry from the feed there.
Use `/list_feeds` in the forum to see which feeds it follows.

To change article links for one forum, open **Dashboard → Forums → your forum →
the feed → Edit link template**. Use `%{url}` exactly once, or leave the field
blank for original links. In Telegram, send `/link_template` in the forum as
an admin. Reply with the feed number the bot shows, then send a template such as
`https://unwall.app/%{url}`. Reply `clear` instead to restore original links,
or send `/cancel` to leave the setting unchanged. Only future Telegram deliveries change.

Becerra automatically registers new topics created in a forum you've connected
with `/register`. If an older topic isn't known yet, `/subscribe` still routes
to it by thread ID; use `/bind` to give it a display name.

Becerra is self-hosted and built with Elixir, Phoenix, and PostgreSQL. The
instance owner controls who can manage the bot and dashboard through linked
Telegram accounts.

## Testing the bot locally

Set `TELEGRAM_BOT_TOKEN` and your numeric `BOT_OWNER` in the dev `.env`,
then restart `mix phx.server`. Use a separate BotFather token from production:
only one instance should poll a bot. With no token, dev stays in offline preview
mode. When enabled, look for `[ExGram] getUpdates` in the dev logs.
