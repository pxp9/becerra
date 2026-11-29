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

          dialyzerIncremental = pkgs.writeShellApplication {
            name = "dialyzer-incremental";
            runtimeInputs = [ beam.erlang elixir ];
            text = ''
              export MIX_ENV="''${MIX_ENV:-dev}"
              mix compile

              project_build="$PWD/_build/$MIX_ENV"
              elixir_lib="$(elixir -e 'IO.write(Path.dirname(to_string(:code.lib_dir(:elixir))))')"
              export ERL_LIBS="$elixir_lib:$project_build/lib''${ERL_LIBS:+:$ERL_LIBS}"

              exec dialyzer --incremental \
                --plt "$project_build/dialyzer.iplt" \
                --metrics_file "$project_build/dialyzer-metrics.txt" \
                --apps erts kernel stdlib compiler crypto public_key ssl asn1 inets \
                  "$elixir_lib"/*/ebin "$project_build"/lib/*/ebin \
                --warning_apps "$project_build/lib/becerra/ebin"
            '';
          };
        in
        {
          default = pkgs.mkShell {
            packages = [
              beam.erlang
              elixir
              pkgs.coreutils
              pkgs.postgresql
              dialyzerIncremental
            ] ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [ pkgs.inotify-tools ];

            shellHook = ''
              partitions=$(( $(nproc) / 2 ))
              export MIX_OS_DEPS_COMPILE_PARTITION_COUNT=$(( partitions > 0 ? partitions : 1 ))
            '';
          };
        });
    };
}
