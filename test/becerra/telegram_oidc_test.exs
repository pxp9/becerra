defmodule Becerra.TelegramOidcTest do
  use ExUnit.Case, async: true

  alias Becerra.Accounts.TelegramOidc
  alias Ueberauth.Auth
  alias Ueberauth.Auth.{Extra, Info}
  alias UeberauthOidcc.RawInfo

  @claims %{
    "id" => "1350890521",
    "name" => "Pepe Márquez",
    "given_name" => "Pepe",
    "preferred_username" => "pmarquez_net",
    "picture" => "https://t.me/i/userpic/320/x.jpg"
  }

  test "reads claims from the RawInfo struct UeberauthOidcc returns" do
    auth = %Auth{
      provider: "telegram",
      uid: "5513201736227416183",
      info: %Info{},
      extra: %Extra{raw_info: %RawInfo{claims: @claims}}
    }

    assert %{
             "id" => 1_350_890_521,
             "name" => "Pepe Márquez",
             "preferred_username" => "pmarquez_net",
             "picture" => "https://t.me/i/userpic/320/x.jpg"
           } = TelegramOidc.claims(auth)
  end

  test "still accepts a plain claims map" do
    auth = %Auth{
      provider: "telegram",
      uid: "42",
      info: %Info{},
      extra: %Extra{raw_info: %{"id" => 42, "name" => "Ada"}}
    }

    assert %{"id" => 42, "name" => "Ada", "preferred_username" => nil} =
             TelegramOidc.claims(auth)
  end

  test "falls back to info and uid when claims lack a field" do
    auth = %Auth{
      provider: "telegram",
      uid: "5513",
      info: %Info{name: "From Info", nickname: "nick"},
      extra: %Extra{raw_info: %RawInfo{claims: %{}}}
    }

    assert %{"id" => 5513, "name" => "From Info", "preferred_username" => "nick"} =
             TelegramOidc.claims(auth)
  end
end
