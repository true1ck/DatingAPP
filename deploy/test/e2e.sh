#!/usr/bin/env bash
# Runs the repository's end-to-end scripts against a test install.
#   MILA_ENV_FILE=... deploy/test/e2e.sh [phone_sign_in ... ops web_sign_in web/pages app/onboarding]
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
# Where compose.ci.yml publishes the vendor stand-ins.
export FAKES_PORT=${FAKES_PORT:-58200}
export MILA_SHIM_PROJECT MILA_SHIM_PUBLISHABLE_KEY MILA_SHIM_SECRET_KEY MILA_SHIM_DB_PASSWORD
export MILA_SHIM_ANON_KEY MILA_SHIM_JWT_SECRET
MILA_SHIM_ANON_KEY=$(value ANON_KEY)
MILA_SHIM_JWT_SECRET=$(value JWT_SECRET)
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
# The web checks read what the stack offers from a CLI config file: give them one
# that says what this stack's sign-in service is really set to.
web_stack=$(mktemp -d)
mkdir "$web_stack/supabase"
printf 'project_id = "mila"\n\n[auth.mfa.totp]\nverify_enabled = %s\n' \
  "$(docker exec "$MILA_SHIM_PROJECT-auth-1" printenv GOTRUE_MFA_TOTP_VERIFY_ENABLED || echo false)" \
  >"$web_stack/supabase/config.toml"
# shellcheck disable=SC2329  # run by the trap below
cleanup() {
  rm -rf "$functions_env" "$web_stack"
  mila up >/dev/null 2>&1 || true
  # The scripts remove the Vault secrets they set; put ours back.
  mila migrate >/dev/null
}
trap cleanup EXIT
(
  umask 077
  {
    printf 'CRON_SECRET=%s\nSANDBOX_WEBHOOK_SECRET=%s\nENGINE_SECRET=%s\nFCM_SERVICE_ACCOUNT=%s\n' \
      "$(value CRON_SECRET)" "$(value CRON_SECRET)" "$(value ENGINE_SECRET)" \
      "$(value FCM_SERVICE_ACCOUNT)"
    # The safety check expects the on-call SMS at one of these.
    echo 'ONCALL_PHONES=+910000000009'
    # The chat check asks the model only where a stand-in for it is set.
    printf 'ANTHROPIC_BASE_URL=http://fakes:8200/anthropic\nCHAT_SCREEN_MODEL=local-stand-in-model\n'
    # The stand-in's Razorpay account, as compose.ci.yml gives it to the functions.
    printf 'RAZORPAY_KEY_ID=rzp_test_local_only\nRAZORPAY_WEBHOOK_SECRET=local-only-razorpay-webhook-secret\n'
  } >"$functions_env"
)

[ $# -gt 0 ] || set -- phone_sign_in onboarding matching intros date payment event chat safety verification privacy ops
failed=0
public_url=$(value SUPABASE_PUBLIC_URL)
api_url_is() {
  docker exec "$MILA_SHIM_PROJECT-db-1" psql -U postgres -h 127.0.0.1 -v ON_ERROR_STOP=1 -qc \
    "update public.app_config set value = to_jsonb('$1'::text) where key = 'api_url'" >/dev/null
}
for script in "$@"; do
  echo "== $script"
  # The scripts reach the gateway directly, and this one checks that a download
  # link is on the public address: for it, that is the gateway's.
  if [ "$script" = privacy ]; then api_url_is http://127.0.0.1:55421; else api_url_is "$public_url"; fi
  # One of its checks expects the matching engine to be down.
  if [ "$script" = web_sign_in ]; then
    docker compose -p "$MILA_SHIM_PROJECT" stop engine >/dev/null
  fi
  case $script in
    web*)
      export WEB_URL SUPABASE_WORKDIR=$web_stack
      WEB_URL=$(value SITE_URL)
      ;;
  esac
  # These start an engine of their own, as the database role whose password they
  # change; the functions call that one meanwhile. engine.mjs tests ours.
  case $script in
    matching | event) env MILA_CI_ENGINE_URL=http://hostgw:8100 "$repo/deploy/mila" up >/dev/null ;;
  esac
  served=()
  # The app's checks run against the client this install serves.
  case $script in app/*) served=(--import "$test_dir/app-served.mjs") ;; esac
  (cd "$repo" && PATH="$MILA_SHIM_DIR:$PATH" node "${served[@]}" "scripts/e2e/$script.mjs") || failed=1
  case $script in matching | event) mila up >/dev/null ;; esac
done
exit $failed
