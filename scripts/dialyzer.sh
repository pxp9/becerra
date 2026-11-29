#!/usr/bin/env bash
# Incremental Dialyzer, without Dialyxir.
#
# Runs the same way inside `nix develop` and on CI (erlef/setup-beam): it only
# needs `dialyzer`, `elixir` and `mix` on PATH. The PLT and metrics file live in
# _build/<env>, so the CI cache and the dev shell reuse them.
#
#   scripts/dialyzer.sh
#   DIALYZER_MIX_ENV=prod scripts/dialyzer.sh
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

env="${DIALYZER_MIX_ENV:-dev}"
build="$PWD/_build/$env"

for tool in mix elixir dialyzer; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "scripts/dialyzer.sh: $tool not found in PATH (run inside nix develop?)" >&2
    exit 1
  fi
done

MIX_ENV="$env" mix compile

elixir_lib="$(elixir -e 'IO.write(Path.dirname(to_string(:code.lib_dir(:elixir))))')"
export ERL_LIBS="$elixir_lib:$build/lib${ERL_LIBS:+:$ERL_LIBS}"

echo "dialyzer: MIX_ENV=$env plt=$build/dialyzer.iplt"

exec dialyzer --incremental \
  --plt "$build/dialyzer.iplt" \
  --metrics_file "$build/dialyzer-metrics.txt" \
  --apps erts kernel stdlib compiler crypto public_key ssl asn1 inets \
    "$elixir_lib"/*/ebin "$build"/lib/*/ebin \
  --warning_apps "$build/lib/becerra/ebin"
