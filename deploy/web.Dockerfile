# The Next.js app (public pages, partner and staff pages).
# Build context: the repository root.
# `mila` passes the pinned images from versions.lock.
ARG NODE_IMAGE=node:22-slim
FROM ${NODE_IMAGE} AS deps
WORKDIR /app
COPY package.json package-lock.json ./
# Every shared package is a workspace of its own; the manifests are what count.
COPY packages packages
COPY apps/web/package.json apps/web/
RUN npm ci --ignore-scripts --no-audit --no-fund

FROM deps AS build
ENV NEXT_TELEMETRY_DISABLED=1
COPY apps/web apps/web
# The site uses the app's fonts.
COPY apps/mobile/assets/fonts apps/mobile/assets/fonts
# Public by design: they end up in the pages or the browser bundle.
ARG NEXT_PUBLIC_SUPABASE_URL
ARG NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY
ARG SITE_URL
ARG LEGAL_ENTITY_NAME
ARG LEGAL_ENTITY_ADDRESS
ARG LEGAL_COURT_CITY
ARG LEGAL_HOSTING
ARG LEGAL_IDENTITY_PROVIDER
ARG LEGAL_PHOTO_PROVIDER
ARG GRIEVANCE_OFFICER_NAME
ARG GRIEVANCE_OFFICER_EMAIL
ARG PRIVACY_CONTACT_EMAIL
ARG SUPPORT_EMAIL
ARG LEGAL_APPROVED
ARG LEGAL_BLANKS
RUN npm run build --workspace apps/web
# What runs: the standalone server where the app is built as one, else the app.
RUN if [ -d apps/web/.next/standalone ]; then \
      cp -a apps/web/.next/standalone /out \
      && mkdir -p /out/apps/web/.next && cp -a apps/web/.next/static /out/apps/web/.next/static \
      && if [ -d apps/web/public ]; then cp -a apps/web/public /out/apps/web/public; fi; \
    else \
      mkdir -p /out/apps && cp -a apps/web /out/apps/web && rm -rf /out/apps/web/.next/cache; \
    fi

# `mila seed-test` runs in this container, so the runtime dependencies stay.
FROM deps AS production
RUN npm prune --omit=dev --ignore-scripts --no-audit --no-fund

FROM ${NODE_IMAGE}
ENV NODE_ENV=production NEXT_TELEMETRY_DISABLED=1 HOSTNAME=0.0.0.0 PORT=3000
WORKDIR /app
COPY --from=production --chown=node:node /app ./
COPY --from=build --chown=node:node /out ./
USER node
WORKDIR /app/apps/web
CMD ["sh", "-c", "if [ -f server.js ]; then exec node server.js; else exec node /app/node_modules/next/dist/bin/next start -p 3000 -H 0.0.0.0; fi"]
