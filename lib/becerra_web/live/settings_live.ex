defmodule BecerraWeb.SettingsLive do
  @moduledoc "Edit your profile, password, and linked Telegram identity."

  use BecerraWeb, :live_view

  alias Becerra.Accounts
  alias Becerra.Accounts.User

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Settings")
     |> assign(:profile, Accounts.change_profile(socket.assigns.current_user))
     |> assign_template()}
  end

  @impl true
  def handle_event("save_profile", %{"user" => params}, socket) do
    case Accounts.update_profile(socket.assigns.current_user, params) do
      {:ok, user} ->
        {:noreply,
         socket
         |> assign(:current_user, user)
         |> assign(:profile, Accounts.change_profile(user))
         |> put_flash(:info, "Profile updated.")}

      {:error, changeset} ->
        {:noreply, assign(socket, :profile, changeset)}
    end
  end

  def handle_event("change_password", %{"user" => %{"password" => password}}, socket) do
    if String.length(password) < 12 do
      {:noreply, put_flash(socket, :error, "Use at least 12 characters.")}
    else
      case Accounts.change_password(socket.assigns.current_user, password) do
        {:ok, user} ->
          {:noreply,
           socket
           |> assign(:current_user, user)
           |> put_flash(:info, "Password updated.")}

        {:error, _changeset} ->
          {:noreply, put_flash(socket, :error, "Password could not be updated.")}
      end
    end
  end

  def handle_event("continue_from_link", _params, socket), do: {:noreply, socket}

  defp assign_template(socket) do
    assign(socket, verification: verification(socket.assigns.current_user))
  end

  defp verification(%User{telegram_user_id: nil}), do: :unlinked

  defp verification(%User{} = user) do
    if Accounts.authorized?(user), do: :authorized, else: :unauthorized
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="mx-auto max-w-2xl space-y-8">
        <header class="space-y-1">
          <h1 class="text-2xl font-semibold tracking-tight">Settings</h1>
          <p class="text-sm text-base-content/70">
            Signed in as {@current_user.username}
          </p>
        </header>

        <div :if={@verification == :unlinked} class="alert alert-warning items-start gap-3">
          <div class="space-y-1 text-sm">
            <p class="font-semibold">Link Telegram to open the dashboard</p>
            <p>
              Groups are owned by Telegram users, so the menu and dashboard are hidden
              until your Telegram identity is linked and authorized by the bot owner.
            </p>
          </div>
          <a href={~p"/auth/telegram?link=1"} class="btn btn-primary btn-sm">Link Telegram</a>
        </div>

        <div :if={@verification == :unauthorized} class="alert alert-error items-start text-sm">
          This Telegram account is no longer authorized. Ask the bot owner to authorize it again.
        </div>

        <div :if={@verification == :authorized} class="alert alert-success items-start text-sm">
          <span>
            Telegram linked: <span class="font-mono">#{@current_user.telegram_user_id}</span>
          </span>
          <.link navigate={~p"/dashboard"} class="btn btn-sm">Go to dashboard</.link>
        </div>

        <section class="card space-y-4 border border-base-300 p-6">
          <h2 class="text-lg font-semibold">Profile</h2>

          <form phx-submit="save_profile" class="space-y-4">
            <label class="form-control w-full">
              <span class="label-text mb-1 text-sm font-medium">Name</span>
              <input
                type="text"
                name="user[name]"
                maxlength="80"
                value={Ecto.Changeset.get_field(@profile, :name)}
                required
                class="input input-bordered w-full"
              />
            </label>

            <label class="form-control w-full">
              <span class="label-text mb-1 text-sm font-medium">Username</span>
              <input
                type="text"
                name="user[username]"
                pattern="[a-z0-9_]{3,32}"
                autocapitalize="none"
                spellcheck="false"
                value={Ecto.Changeset.get_field(@profile, :username)}
                required
                class="input input-bordered w-full"
              />
            </label>

            <ul :if={@profile.action} class="list-disc space-y-1 pl-5 text-sm text-error">
              <li :for={{field, {message, opts}} <- @profile.errors}>
                {Phoenix.Naming.humanize(field)} {translate_error({message, opts})}
              </li>
            </ul>

            <button class="btn btn-primary">Save profile</button>
          </form>
        </section>

        <section class="card space-y-4 border border-base-300 p-6">
          <h2 class="text-lg font-semibold">Password</h2>

          <form phx-submit="change_password" class="flex flex-wrap items-end gap-2">
            <label class="form-control grow">
              <span class="label-text mb-1 text-sm font-medium">New password</span>
              <input
                type="password"
                name="user[password]"
                autocomplete="new-password"
                minlength="12"
                required
                class="input input-bordered w-full"
              />
            </label>
            <button class="btn btn-primary">Update password</button>
          </form>
        </section>
      </div>
    </Layouts.app>
    """
  end
end
