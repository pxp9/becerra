defmodule BecerraWeb.SettingsLive do
  @moduledoc "Edit your profile, password, and linked Telegram identity."

  use BecerraWeb, :live_view

  alias Becerra.Accounts
  alias Becerra.Accounts.User
  alias BecerraWeb.UserAuth

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Settings")
     |> assign(:profile_form, to_form(Accounts.change_profile(socket.assigns.current_user)))
     |> assign(:password_form, to_form(%{}, as: :user))
     |> assign(:verification, verification(socket.assigns.current_user))
     |> assign(:show_telegram, UserAuth.telegram_sign_in_available?())}
  end

  @impl true
  def handle_event("save_profile", %{"user" => params}, socket) do
    case Accounts.update_profile(socket.assigns.current_user, params) do
      {:ok, user} ->
        {:noreply,
         socket
         |> assign(:current_user, user)
         |> assign(:profile_form, to_form(Accounts.change_profile(user)))
         |> put_flash(:info, "Profile updated.")}

      {:error, changeset} ->
        {:noreply, assign(socket, :profile_form, to_form(changeset))}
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

  defp verification(%User{telegram_user_id: nil}), do: :unlinked

  defp verification(%User{} = user) do
    if Accounts.authorized?(user), do: :authorized, else: :unauthorized
  end
end
