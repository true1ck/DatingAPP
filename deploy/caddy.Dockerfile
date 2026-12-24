# Caddy, plus the app's web client served at /app/ when apps/mobile has a web
# platform: `deploy/mila` picks APP=flutter then, and APP=none otherwise.
# Build context: the repository root.
# `mila` passes the pinned images from versions.lock.
ARG CADDY_IMAGE=caddy:2.11.9-alpine
ARG CADDY_BUILDER_IMAGE=caddy:2.11.9-builder-alpine
ARG FLUTTER_BASE_IMAGE=buildpack-deps:bookworm
ARG APP=none

# Caddy has no rate limiting of its own: this module, by Caddy's author, adds it.
# The two replaced libraries carry fixes that Caddy's release doesn't have yet;
# deploy/test/check.sh says when a newer Caddy has passed them.
FROM ${CADDY_BUILDER_IMAGE} AS caddy-build
ARG CADDY_RATELIMIT_VERSION=v0.1.0
RUN xcaddy build --with "github.com/mholt/caddy-ratelimit@${CADDY_RATELIMIT_VERSION}" \
      --replace golang.org/x/net=golang.org/x/net@v0.64.0 \
      --replace github.com/klauspost/compress=github.com/klauspost/compress@v1.20.2 \
      --output /usr/bin/caddy-mila

# The server alone, which deploy/test/check.sh validates the Caddyfile with.
FROM ${CADDY_IMAGE} AS server
COPY --from=caddy-build /usr/bin/caddy-mila /usr/bin/caddy

FROM ${CADDY_IMAGE} AS app-none
RUN mkdir /out

FROM ${FLUTTER_BASE_IMAGE} AS app-flutter
ARG FLUTTER_VERSION
ARG FLUTTER_COMMIT
# A tag can be moved, so the commit is checked before anything in it runs.
RUN git clone --quiet --depth 1 --branch "${FLUTTER_VERSION}" https://github.com/flutter/flutter.git /opt/flutter \
 && { [ "$(git -C /opt/flutter rev-parse HEAD)" = "${FLUTTER_COMMIT}" ] \
      || { echo "Flutter ${FLUTTER_VERSION} is not the commit versions.lock records" >&2; exit 1; }; } \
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
 && sh tool/gen.sh --enforce-lockfile \
 && flutter gen-l10n \
 && printf '{"MILA_ENV":"prod","SUPABASE_URL":"%s","SUPABASE_PUBLISHABLE_KEY":"%s","SENTRY_DSN":"%s","LINK_HOST":"%s"}' \
      "$SUPABASE_URL" "$SUPABASE_PUBLISHABLE_KEY" "$SENTRY_DSN" "$LINK_HOST" > /tmp/defines.json \
 && flutter build web --release --csp --no-web-resources-cdn --base-href /app/ --dart-define-from-file=/tmp/defines.json \
 && mv build/web /out

FROM app-${APP} AS app

FROM server
COPY --from=app /out /srv/app
COPY deploy/caddy/Caddyfile /etc/caddy/Caddyfile
