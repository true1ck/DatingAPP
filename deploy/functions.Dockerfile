# The edge functions in the official runtime, behind the official router, with
# every dependency fetched now: a restart never depends on npm or jsr being up.
# supabase/functions/deno.lock says which versions, and the build fails if one
# isn't what it records. Nothing here runs as root.
# Build context: the repository root. Stand-ins under tools/ are never copied.
# `mila` passes the pinned images from versions.lock.
ARG EDGE_RUNTIME_IMAGE=supabase/edge-runtime:v1.82.0
FROM ${EDGE_RUNTIME_IMAGE}
# Where the runtime keeps what the functions import.
ENV DENO_DIR=/home/deno/cache
WORKDIR /home/deno/functions
COPY deploy/supabase/volumes/functions/main ./main
COPY supabase/functions ./
COPY deploy/functions /tmp/extra

# deploy/functions holds what only self-hosting needs; the app's own function of
# the same name wins. The router reads deno.jsonc.
RUN for d in /tmp/extra/*/; do n=$(basename "$d"); [ -e "./$n" ] || cp -r "$d" "./$n"; done \
 && rm -rf /tmp/extra && cp deno.json deno.jsonc \
 && chmod -R a+rX . && mkdir "$DENO_DIR" && chown 65534:65534 "$DENO_DIR"
USER 65534:65534

RUN for f in */index.ts; do d=${f%/index.ts}; [ "$d" = main ] && continue; \
      edge-runtime bundle --quiet --entrypoint "$PWD/$d/index.ts" --output /tmp/f.eszip --timeout 600 \
      && rm /tmp/f.eszip || exit 1; \
    done

# The router itself has to be started once: it loads jsr packages of its own.
RUN ["bash", "-c", "edge-runtime start -p 9999 --main-service /home/deno/functions/main --event-worker /home/deno/functions/main/events >/tmp/warm.log 2>&1 & pid=$!; ok=; for i in $(seq 180); do if { exec 3<>/dev/tcp/127.0.0.1/9999; } 2>/dev/null; then printf 'GET /main HTTP/1.1\\r\\nHost: warm\\r\\nConnection: close\\r\\n\\r\\n' >&3; if timeout 120 head -n 1 <&3 | grep -q 404; then ok=1; fi; break; fi; kill -0 $pid || break; sleep 1; done; kill $pid 2>/dev/null; [ -n \"$ok\" ] || { cat /tmp/warm.log; exit 1; }"]
