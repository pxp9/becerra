# syntax=docker/dockerfile:1.7
#
# Elixir and Erlang are pinned in .tool-versions. Pass the matching official
# image, which is the only thing Docker needs from that file:
#
#     ELIXIR_IMAGE="elixir:$(awk '$1=="elixir"{print $2}' .tool-versions)-slim"
#     docker build --build-arg ELIXIR_IMAGE="$ELIXIR_IMAGE" -t ghcr.io/pxp9/becerra:0.1.0 .
ARG ELIXIR_IMAGE

FROM ${ELIXIR_IMAGE} AS build

ENV MIX_ENV=prod \
    LANG=C.UTF-8

RUN apt-get update \
 && apt-get install -y --no-install-recommends build-essential git ca-certificates \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /app

RUN mix local.hex --force && mix local.rebar --force

COPY mix.exs mix.lock ./
RUN mix deps.get --only prod && mix deps.compile

COPY config ./config
COPY priv ./priv
COPY lib ./lib
COPY assets ./assets

RUN mix compile
RUN mix assets.deploy
RUN mix release

FROM ${ELIXIR_IMAGE} AS app

# The slim image has no CA bundle: OTP's :public_key.cacerts_get() fails with
# {:failed_load_cacerts, :no_cacerts_found}, which takes the OIDC issuer worker
# (and the whole release) down, and breaks every HTTPS call.
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates openssl tzdata \
 && rm -rf /var/lib/apt/lists/*

ENV LANG=C.UTF-8 \
    MIX_ENV=prod \
    PHX_SERVER=true \
    RELEASE_DISTRIBUTION=none

WORKDIR /app

COPY --from=build /app/_build/prod/rel/becerra ./

EXPOSE 4000

CMD ["/app/bin/becerra", "start"]
