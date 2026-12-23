#!/usr/bin/env bash
# Static checks of deploy/: no install and no secrets needed, only Docker.
set -euo pipefail

MILA_DEPLOY=$(cd "$(dirname "$0")/.." && pwd)
MILA_REPO=$(dirname "$MILA_DEPLOY")
export MILA_DEPLOY MILA_REPO
# Never pulled by an install; only for these checks.
SHELLCHECK_IMAGE=koalaman/shellcheck:v0.11.0

# shellcheck source=lib/common.sh
. "$MILA_DEPLOY/lib/common.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0
problem() {
  printf 'FAIL  %s\n' "$*"
  failed=1
}
passed() { printf 'ok    %s\n' "$*"; }

if (cd "$MILA_DEPLOY/supabase" && grep -E '^[0-9a-f]{64}  ' UPSTREAM | sha256sum -c --quiet); then
  passed "the vendored Supabase files are unmodified"
else
  problem "deploy/supabase differs from its checksums in UPSTREAM"
fi

# Every edge function is either published by the proxy or internal. auth-verify
# is published as /auth/v1/verify.
internal=' auth-send-sms auth-verify embed-answers export-build purge-files push-send '
listed=$(grep -oE '/functions/v1/[a-z0-9-]+' "$MILA_DEPLOY/caddy/Caddyfile" | sed 's|.*/||' | sort -u)
unsorted=
for dir in "$MILA_REPO"/supabase/functions/*/ "$MILA_DEPLOY"/functions/*/; do
  name=$(basename "$dir")
  [[ $name == _* || $name == tests ]] && continue
  if grep -qx "$name" <<<"$listed"; then
    [[ $internal != *" $name "* ]] || unsorted+=" $name(internal,but-published)"
  else
    [[ $internal == *" $name "* ]] || unsorted+=" $name"
  fi
done
if [ -z "$unsorted" ]; then
  passed "every edge function is published or internal on purpose"
else
  problem "add to the Caddyfile allowlist, or to the internal list in deploy/test/check.sh:$unsorted"
fi

if docker run --rm -v "$MILA_DEPLOY:/mnt:ro" -w /mnt "$SHELLCHECK_IMAGE" -x \
  mila lib/common.sh lib/setup.sh lib/database.sh lib/stack.sh lib/backup.sh lib/health.sh \
  lib/admin.sh test/check.sh test/e2e.sh test/run.sh test/shim/npx test/shim/docker; then
  passed "shellcheck"
else
  problem "shellcheck"
fi

# The Compose files and the Caddyfile, as each mode would use them.
for mode in public tunnel internal; do
  MILA_ENV_FILE="$work/$mode.env"
  export MILA_ENV_FILE
  sed -e "s|^MILA_MODE=.*|MILA_MODE='$mode'|" \
    -e "s|^MILA_DATA=.*|MILA_DATA='$work/data'|" \
    -e "s|^MILA_DOMAIN=.*|MILA_DOMAIN='app.mila.test'|" \
    -e "s|^MILA_API_DOMAIN=.*|MILA_API_DOMAIN='api.mila.test'|" \
    "$MILA_DEPLOY/env.example" >"$MILA_ENV_FILE"
  # shellcheck disable=SC2034  # load_config fills it again
  CFG=()
  load_config
  if compose config --quiet 2>"$work/err"; then
    passed "compose files, $mode mode"
  else
    problem "compose files, $mode mode: $(cat "$work/err")"
  fi

  case $mode in
    public) site=(-e API_SITE=api.mila.test -e WEB_SITE=app.mila.test -e TLS_DIRECTIVE= -e "ACME_EMAIL_DIRECTIVE=email a@mila.test") ;;
    tunnel) site=(-e API_SITE=http://api.mila.test:8080 -e WEB_SITE=http://app.mila.test:8080 -e TLS_DIRECTIVE= -e ACME_EMAIL_DIRECTIVE=) ;;
    internal) site=(-e API_SITE=api.mila.test:8443 -e WEB_SITE=app.mila.test:8443 -e "TLS_DIRECTIVE=tls internal" -e ACME_EMAIL_DIRECTIVE=) ;;
  esac
  if docker run --rm --network none -v "$MILA_DEPLOY/caddy/Caddyfile:/etc/caddy/Caddyfile:ro" \
    "${site[@]}" -e MILA_HTTP_PORT=8080 -e MILA_HTTPS_PORT=8443 -e API_ORIGIN=https://api.mila.test \
    -e API_HOST=api.mila.test -e VERIFY_PATH=/auth/v1/verify -e TRUSTED_PROXIES=127.0.0.1/32 \
    "$(locked CADDY_IMAGE)" caddy validate --adapter caddyfile --config /etc/caddy/Caddyfile >"$work/err" 2>&1; then
    passed "Caddyfile, $mode mode"
  else
    problem "Caddyfile, $mode mode: $(tail -n 3 "$work/err")"
  fi
done

exit $failed
