#!/usr/bin/env bash
# Runs the repository's end-to-end scripts against a test install.
#   MILA_ENV_FILE=... deploy/test/e2e.sh [phone_sign_in onboarding matching web_sign_in]
# web_sign_in also needs app.mila.test and api.mila.test in /etc/hosts and Caddy's
# test certificate trusted by the browser (see .github/workflows/prod-stack.yml).
set -euo pipefail

test_dir=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$test_dir/../.." && pwd)
env_file=${MILA_ENV_FILE:?set MILA_ENV_FILE to the test install\'s settings}
value() { sed -n "s/^$1='\(.*\)'$/\1/p" "$env_file"; }
# shellcheck disable=SC2329  # run by the trap below
mila() { "$repo/deploy/mila" "$@"; }

[ "$(value MILA_MODE)" = internal ] || {
  echo "only against a test install (--internal-tls)" >&2
  exit 1
}

export MILA_SHIM_DIR="$test_dir/shim"
export MILA_SHIM_PROJECT MILA_SHIM_PUBLISHABLE_KEY MILA_SHIM_SECRET_KEY MILA_SHIM_DB_PASSWORD
MILA_SHIM_PROJECT=$(value MILA_PROJECT)
MILA_SHIM_PUBLISHABLE_KEY=$(value SUPABASE_PUBLISHABLE_KEY)
MILA_SHIM_SECRET_KEY=$(value SUPABASE_SECRET_KEY)
MILA_SHIM_DB_PASSWORD=$(value POSTGRES_PASSWORD)

# The scripts read the functions' secrets from this file, as with the CLI stack.
functions_env="$repo/supabase/functions/.env"
[ ! -e "$functions_env" ] || {
  echo "$functions_env exists; move it away so that it isn't overwritten" >&2
  exit 1
}
# shellcheck disable=SC2329  # run by the trap below
cleanup() {
  rm -f "$functions_env"
  mila up >/dev/null 2>&1 || true
  # The scripts remove the Vault secrets they set; put ours back.
  mila migrate >/dev/null
}
trap cleanup EXIT
(
  umask 077
  printf 'CRON_SECRET=%s\nSANDBOX_WEBHOOK_SECRET=%s\nENGINE_SECRET=%s\n' \
    "$(value CRON_SECRET)" "$(value CRON_SECRET)" "$(value ENGINE_SECRET)" >"$functions_env"
)

[ $# -gt 0 ] || set -- phone_sign_in onboarding matching
failed=0
for script in "$@"; do
  echo "== $script"
  if [ "$script" = web_sign_in ]; then
    # One of its checks expects the matching engine to be down.
    docker compose -p "$MILA_SHIM_PROJECT" stop engine >/dev/null
    export WEB_URL
    WEB_URL=$(value SITE_URL)
  fi
  (cd "$repo" && PATH="$MILA_SHIM_DIR:$PATH" node "scripts/e2e/$script.mjs") || failed=1
done
exit $failed
