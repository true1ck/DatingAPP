#!/usr/bin/env bash
# Writes config/<env>.json, the build settings of a release, from environment
# variables of the same names (GitHub variables in CI), and refuses settings
# that would make a broken or unsafe app. Every value ends up inside the app,
# where anyone can read it.
#
#   tool/release_settings.sh prod|staging
set -euo pipefail
cd "$(dirname "$0")/.."

case "${1:-}" in
  prod | staging) env_name=$1 ;;
  *)
    echo "usage: $0 prod|staging" >&2
    exit 2
    ;;
esac

keys="SUPABASE_URL SUPABASE_PUBLISHABLE_KEY SENTRY_DSN LINK_HOST POSTHOG_KEY
POSTHOG_HOST FIREBASE_PROJECT_ID FIREBASE_SENDER_ID FIREBASE_ANDROID_API_KEY
FIREBASE_ANDROID_APP_ID FIREBASE_IOS_API_KEY FIREBASE_IOS_APP_ID"
file=config/$env_name.json

jq -n --arg name "$env_name" --arg keys "$keys" '
  {MILA_ENV: $name}
  + ([$keys | splits("[[:space:]]+") | select(. != "") | . as $key
      | {($key): (env[$key] // "" | gsub("^\\s+|\\s+$"; ""))}] | add)' > "$file"

fail() {
  rm -f "$file"
  echo "::error::$*" >&2
  exit 1
}
value() { jq -r --arg key "$1" '.[$key]' "$file"; }
# All of the named settings, or none of them.
together() {
  local set=0 unset=0 key
  for key in "$@"; do
    if [ -n "$(value "$key")" ]; then set=1; else unset=1; fi
  done
  [ "$set$unset" != 11 ] || fail "Set all of $*, or none of them."
}

case "$(value SUPABASE_URL)" in
  https://?*) ;;
  *) fail "SUPABASE_URL must be the server's https:// address." ;;
esac
key=$(value SUPABASE_PUBLISHABLE_KEY)
[ -n "$key" ] || fail "SUPABASE_PUBLISHABLE_KEY is not set."
role=$(jq -r '.SUPABASE_PUBLISHABLE_KEY
  | if startswith("eyJ") then
      split(".")[1] // "" | gsub("-"; "+") | gsub("_"; "/") | @base64d
      | fromjson | .role // ""
    else "" end' "$file") || fail "SUPABASE_PUBLISHABLE_KEY is not a readable key."
case "$key:$role" in
  sb_secret_*:* | *:service_role)
    fail "SUPABASE_PUBLISHABLE_KEY holds a SECRET key. Use the publishable (or anon) key, and replace the secret one."
    ;;
esac
host=$(value LINK_HOST)
case "$host" in
  *[!A-Za-z0-9.-]*) fail "LINK_HOST must be a bare host name such as app.example.com." ;;
esac
together FIREBASE_PROJECT_ID FIREBASE_SENDER_ID
together FIREBASE_ANDROID_API_KEY FIREBASE_ANDROID_APP_ID
together FIREBASE_IOS_API_KEY FIREBASE_IOS_APP_ID
if [ -n "$(value FIREBASE_ANDROID_APP_ID)$(value FIREBASE_IOS_APP_ID)" ]; then
  [ -n "$(value FIREBASE_PROJECT_ID)" ] ||
    fail "Firebase needs FIREBASE_PROJECT_ID and FIREBASE_SENDER_ID."
fi
together POSTHOG_KEY POSTHOG_HOST

echo "Wrote $file"
[ -n "$host" ] || echo "::warning::LINK_HOST is empty: web links will not open the app."
[ -n "$(value FIREBASE_PROJECT_ID)" ] ||
  echo "::warning::No Firebase settings: the app will get no push notifications."
