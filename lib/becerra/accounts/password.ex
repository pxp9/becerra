defmodule Becerra.Accounts.Password do
  @moduledoc "PBKDF2-HMAC-SHA256 password hashing without native dependencies."

  @prefix "pbkdf2_sha256"

  def hash(password) when is_binary(password) do
    salt = :crypto.strong_rand_bytes(16)
    iterations = iterations()

    derived = :crypto.pbkdf2_hmac(:sha256, password, salt, iterations, 32)

    Enum.join(
      [
        @prefix,
        iterations,
        Base.url_encode64(salt, padding: false),
        Base.url_encode64(derived, padding: false)
      ],
      "$"
    )
  end

  def verify(password, stored) when is_binary(password) and is_binary(stored) do
    with [@prefix, raw_iterations, raw_salt, raw_derived] <- String.split(stored, "$"),
         {iterations, ""} when iterations > 0 <- Integer.parse(raw_iterations),
         {:ok, salt} <- Base.url_decode64(raw_salt, padding: false),
         {:ok, derived} <- Base.url_decode64(raw_derived, padding: false) do
      candidate = :crypto.pbkdf2_hmac(:sha256, password, salt, iterations, byte_size(derived))
      Plug.Crypto.secure_compare(candidate, derived)
    else
      _invalid -> false
    end
  end

  def verify(_password, _stored), do: false

  defp iterations do
    Application.get_env(:becerra, __MODULE__, [])[:iterations] || 310_000
  end
end
