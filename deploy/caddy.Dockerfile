# Caddy, plus the app's web client served at /app/ when apps/mobile has a web
# platform: `deploy/mila` picks APP=flutter then, and APP=none otherwise.
# Build context: the repository root.
# `mila` passes the pinned images from versions.lock.
ARG CADDY_IMAGE=caddy:2.11.9-alpine
ARG FLUTTER_BASE_IMAGE=buildpack-deps:bookworm
ARG APP=none

FROM ${CADDY_IMAGE} AS app-none
RUN mkdir /out

FROM ${FLUTTER_BASE_IMAGE} AS app-flutter
ARG FLUTTER_VERSION
RUN git clone --quiet --depth 1 --branch "${FLUTTER_VERSION}" https://github.com/flutter/flutter.git /opt/flutter \
 && /opt/flutter/bin/flutter config --no-analytics >/dev/null \
 && /opt/flutter/bin/flutter precache --web
WORKDIR /src
COPY apps/mobile ./
# Public by design: they end up in the browser bundle.
ARG SUPABASE_URL
ARG SUPABASE_PUBLISHABLE_KEY
ARG SENTRY_DSN
ARG LINK_HOST
RUN export PATH="/opt/flutter/bin:$PATH" \
 && flutter pub get --enforce-lockfile \
 && if [ -f tool/gen.sh ]; then bash tool/gen.sh; fi \
 && printf '{"MILA_ENV":"prod","SUPABASE_URL":"%s","SUPABASE_PUBLISHABLE_KEY":"%s","SENTRY_DSN":"%s","LINK_HOST":"%s"}' \
      "$SUPABASE_URL" "$SUPABASE_PUBLISHABLE_KEY" "$SENTRY_DSN" "$LINK_HOST" > /tmp/defines.json \
 && flutter build web --release --csp --no-web-resources-cdn --base-href /app/ --dart-define-from-file=/tmp/defines.json \
 && mv build/web /out

FROM app-${APP} AS app

FROM ${CADDY_IMAGE}
COPY --from=app /out /srv/app
COPY deploy/caddy/Caddyfile /etc/caddy/Caddyfile
