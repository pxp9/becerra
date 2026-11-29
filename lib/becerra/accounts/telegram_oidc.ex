defmodule Becerra.Accounts.TelegramOidc do
  @moduledoc """
  Telegram OpenID Connect identity, normalised from Ueberauth.

  `ueberauth_oidcc` (Oidcc) verifies the ID token and exposes the claims in
  `extra.raw_info`. Telegram has no userinfo endpoint, so claims come from the ID
  token only and `userinfo` stays disabled.
  """

  alias Ueberauth.Auth
  alias Ueberauth.Auth.Info
  alias UeberauthOidcc.RawInfo

  @doc "Claims map with a numeric Telegram id, name, and username when available."
  def claims(%Auth{} = auth) do
    raw = raw_info(auth)
    info = info_map(auth)

    %{
      "id" => telegram_id(raw, auth.uid),
      "name" => first_present([raw["name"], info.name, raw["given_name"]]),
      "preferred_username" => first_present([raw["preferred_username"], info.nickname]),
      "picture" => first_present([raw["picture"], info.image])
    }
  end

  # UeberauthOidcc hands over a RawInfo struct, not a plain map: read its claims.
  defp raw_info(%Auth{extra: %{raw_info: %RawInfo{claims: claims}}}) when is_map(claims),
    do: claims

  defp raw_info(%Auth{extra: %{raw_info: raw}}) when is_map(raw) and not is_struct(raw), do: raw
  defp raw_info(_auth), do: %{}

  defp info_map(%Auth{info: %Info{} = info}), do: info
  defp info_map(_auth), do: %Info{}

  defp telegram_id(raw, uid) do
    cond do
      is_integer(raw["id"]) and raw["id"] > 0 -> raw["id"]
      is_binary(raw["id"]) -> parse_id(raw["id"])
      is_binary(uid) -> parse_id(uid)
      true -> nil
    end
  end

  defp parse_id(value) do
    case Integer.parse(value) do
      {id, ""} when id > 0 -> id
      _invalid -> nil
    end
  end

  defp first_present(values) do
    Enum.find(values, &(is_binary(&1) and String.trim(&1) != ""))
  end
end
