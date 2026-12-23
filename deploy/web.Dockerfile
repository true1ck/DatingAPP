# The Next.js app (partner and staff pages, public links).
# Build context: the repository root.
# `mila` passes the pinned images from versions.lock.
ARG NODE_IMAGE=node:22-slim
FROM ${NODE_IMAGE} AS build
ENV NEXT_TELEMETRY_DISABLED=1
WORKDIR /app
COPY package.json package-lock.json ./
COPY apps/web/package.json apps/web/
COPY packages/db-types/package.json packages/db-types/
RUN npm ci --ignore-scripts --no-audit --no-fund
COPY packages packages
COPY apps/web apps/web
# Public by design: they end up in the browser bundle.
ARG NEXT_PUBLIC_SUPABASE_URL
ARG NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY
RUN npm run build --workspace apps/web

FROM ${NODE_IMAGE}
ENV NODE_ENV=production NEXT_TELEMETRY_DISABLED=1
WORKDIR /app
COPY --from=build --chown=node:node /app ./
USER node
WORKDIR /app/apps/web
CMD ["node", "/app/node_modules/next/dist/bin/next", "start", "-p", "3000", "-H", "0.0.0.0"]
