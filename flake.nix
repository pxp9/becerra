{
  description = "Development environment for Becerra";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { nixpkgs, ... }:
    let
      inherit (nixpkgs) lib;

      # .tool-versions is the single source of truth for Erlang/Elixir; the same
      # file is read by asdf/mise locally, by setup-beam in CI, and here.
      lines = lib.filter (line: lib.trim line != "")
        (lib.splitString "\n" (builtins.readFile ./.tool-versions));

      tools = lib.listToAttrs (map (line:
        let parts = lib.splitString " " (lib.trim line);
        in { name = builtins.elemAt parts 0; value = builtins.elemAt parts 1; })
        lines);

      otpMajor = lib.head (lib.splitString "." tools.erlang);
      elixirSeries = lib.concatStringsSep "." (lib.take 2 (lib.splitString "." tools.elixir));

      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];
    in
    {
      devShells = nixpkgs.lib.genAttrs systems (system:
        let
          pkgs = import nixpkgs { inherit system; };
          beam = lib.getAttrFromPath [ "beam" "packages" ("erlang_" + otpMajor) ] pkgs;
          elixir = lib.getAttrFromPath [ ("elixir_" + lib.replaceStrings ["."] ["_"] elixirSeries) ] beam;

        in
        {
          default = pkgs.mkShell {
            packages = [
              beam.erlang
              elixir
              pkgs.coreutils
              pkgs.postgresql
            ] ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [ pkgs.inotify-tools ];

            shellHook = ''
              partitions=$(( $(nproc) / 2 ))
              export MIX_OS_DEPS_COMPILE_PARTITION_COUNT=$(( partitions > 0 ? partitions : 1 ))
            '';
          };
        });
    };
}
