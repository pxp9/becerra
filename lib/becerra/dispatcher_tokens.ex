defmodule Becerra.DispatcherTokens do
  @moduledoc "Issues and authenticates bearer tokens scoped to a single dispatcher."

  import Ecto.Query

  alias Becerra.Dispatch.NotificationDispatcher
  alias Becerra.DispatcherToken
  alias Becerra.Repo

  @doc "Creates a token and returns the plaintext once; only its digest is stored."
  def issue(%NotificationDispatcher{} = dispatcher, name, created_by) do
    token = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

    %DispatcherToken{}
    |> Ecto.Changeset.change(%{
      dispatcher_id: dispatcher.id,
      name: name,
      token_digest: digest(token),
      created_by_telegram_id: created_by
    })
    |> Repo.insert()
    |> case do
      {:ok, _record} -> {:ok, token}
      {:error, changeset} -> {:error, changeset}
    end
  end

  @doc "Returns the dispatcher and the issuing user for a valid, non-revoked token."
  def authenticate(token) when is_binary(token) and byte_size(token) in 32..128 do
    DispatcherToken
    |> where([t], t.token_digest == ^digest(token) and is_nil(t.revoked_at))
    |> preload(:dispatcher)
    |> Repo.one()
    |> case do
      %DispatcherToken{dispatcher: %NotificationDispatcher{} = dispatcher} = record ->
        {:ok, dispatcher, record.created_by_telegram_id}

      _missing ->
        :error
    end
  end

  def authenticate(_token), do: :error

  def list(%NotificationDispatcher{id: id}) do
    Repo.all(from t in DispatcherToken, where: t.dispatcher_id == ^id, order_by: [desc: t.id])
  end

  def revoke(%NotificationDispatcher{id: id}, token_id) do
    {count, _} =
      Repo.update_all(
        from(t in DispatcherToken,
          where:
            t.id == ^token_id and t.dispatcher_id == ^id and
              is_nil(t.revoked_at)
        ),
        set: [revoked_at: DateTime.utc_now(:microsecond)]
      )

    if count == 1, do: {:ok, :revoked}, else: {:error, :not_found}
  end

  def digest(token), do: :crypto.hash(:sha256, token)
end
