# shellcheck shell=bash
# Settings, output and the one place that knows how to call Docker Compose.

say() { printf '%s\n' "$*"; }
step() { printf '\n== %s\n' "$*"; }
warn() { printf 'mila: warning: %s\n' "$*" >&2; }
die() { printf 'mila: %s\n' "$*" >&2; exit 1; }

declare -A CFG=()
QUOTE="'"

# Reads KEY='value' lines without running anything.
read_env_file() {
  local file=$1 line key value
  [ -f "$file" ] || die "no settings at $file (run: mila setup)"
  while IFS= read -r line || [ -n "$line" ]; do
    [[ $line =~ ^([A-Z][A-Z0-9_]*)=(.*)$ ]] || continue
    key=${BASH_REMATCH[1]} value=${BASH_REMATCH[2]}
    if [[ $value == "$QUOTE"*"$QUOTE" && ${#value} -ge 2 ]]; then
      value=${value:1:${#value}-2}
    fi
    CFG[$key]=$value
  done <"$file"
}

cfg() { printf '%s' "${CFG[$1]-}"; }

# Writes one value back to the settings file, keeping its place.
env_set() {
  local key=$1 value=$2 tmp line found=
  case $value in *"$QUOTE"* | *$'\n'*) die "$key can't contain ' (write ’) or a line break" ;; esac
  CFG[$key]=$value
  tmp=$(mktemp "$MILA_ENV_FILE.XXXXXX")
  while IFS= read -r line || [ -n "$line" ]; do
    if [[ $line == "$key="* ]]; then
      printf "%s='%s'\n" "$key" "$value"
      found=1
    else
      printf '%s\n' "$line"
    fi
  done <"$MILA_ENV_FILE" >"$tmp"
  [ -n "$found" ] || printf "%s='%s'\n" "$key" "$value" >>"$tmp"
  chmod 600 "$tmp"
  mv "$tmp" "$MILA_ENV_FILE"
}

# A pinned image reference; the environment wins, for mirrors and tests.
locked() {
  local key=$1
  if [ -n "${!key:-}" ]; then
    printf '%s' "${!key}"
  else
    sed -n "s/^$key=//p" "$MILA_DEPLOY/versions.lock"
  fi
}

git_repo() { git -c safe.directory="$MILA_REPO" -C "$MILA_REPO" "$@"; }

# What this checkout needs from Compose besides the settings file.
export_derived() {
  export MILA_DATA MILA_VERSION MILA_APP_BUILD
  MILA_DATA=$(cfg MILA_DATA)
  MILA_DATA=${MILA_DATA:-/srv/mila}
  if [ -s "$MILA_DATA/state/version" ]; then
    MILA_VERSION=$(cat "$MILA_DATA/state/version")
  else
    MILA_VERSION=$(git_repo rev-parse --short=12 HEAD 2>/dev/null || echo local)
  fi
  # The app is built in once it has a web platform.
  MILA_APP_BUILD=none
  if [ -f "$MILA_REPO/apps/mobile/web/index.html" ]; then MILA_APP_BUILD=flutter; fi
  # The website offers the browser version once the proxy serves it.
  export WEB_APP_URL=''
  if [ "$MILA_APP_BUILD" = flutter ]; then WEB_APP_URL=/app/; fi
  # The web client's live updates: the API's address, port and all, as a socket.
  local api
  api=$(cfg SUPABASE_PUBLIC_URL)
  export API_WS_ORIGIN=wss${api#https}
  # Where the web client may send crash reports, if a Sentry address is set.
  export APP_SENTRY_ORIGIN='' APP_SENTRY_SCRIPT=''
  if [[ $(cfg APP_SENTRY_DSN) =~ ^https://([^@/]+@)?([A-Za-z0-9.-]+(:[0-9]+)?)/ ]]; then
    APP_SENTRY_ORIGIN=https://${BASH_REMATCH[2]}
    APP_SENTRY_SCRIPT=https://browser.sentry-cdn.com
  fi
}

load_config() {
  read_env_file "$MILA_ENV_FILE"
  export_derived
}

internal_mode() { [ "$(cfg MILA_MODE)" = internal ]; }

# Vendor stand-ins are for test installs (test/compose.ci.yml). A live one that
# names any was made from a test's settings: say so rather than ignore it.
refuse_stand_ins() {
  local key found=''
  if internal_mode; then return 0; fi
  for key in "${!CFG[@]}"; do
    case $key in
      ALLOW_STAND_INS | STAND_IN_* | *_BASE_URL) [ -z "${CFG[$key]}" ] || found+=" $key" ;;
    esac
  done
  [ -z "$found" ] || die "vendor stand-ins are for test installs only: remove$found from $MILA_ENV_FILE"
}

compose() {
  local mode file files extra
  mode=$(cfg MILA_MODE)
  files=(-f "$MILA_DEPLOY/supabase/docker-compose.yml" -f "$MILA_DEPLOY/compose.yml")
  case $mode in
    public) files+=(-f "$MILA_DEPLOY/compose.public.yml") ;;
    tunnel) files+=(-f "$MILA_DEPLOY/compose.tunnel.yml") ;;
    internal) files+=(-f "$MILA_DEPLOY/compose.public.yml" -f "$MILA_DEPLOY/compose.internal.yml") ;;
    *) die "MILA_MODE in $MILA_ENV_FILE must be public or tunnel" ;;
  esac
  extra=$(cfg MILA_EXTRA_COMPOSE)
  if [ -n "$extra" ]; then
    # Extra files can switch stand-ins on, so they are for test installs only.
    internal_mode || die "MILA_EXTRA_COMPOSE is only allowed with --internal-tls"
    # The commas split this list only: a changed IFS would reach archive_logs.
    local extras=()
    IFS=, read -r -a extras <<<"$extra"
    for file in "${extras[@]}"; do files+=(-f "$file"); done
  fi
  if [ -n "${MILA_RESTORE:-}" ]; then files+=(-f "$MILA_DEPLOY/compose.restore.yml"); fi
  # Replacing or removing a container drops its logs: they are copied out first.
  case $(compose_command "$@") in
    up | down | rm) archive_logs || warn "the services' logs could not be copied to the archive first" ;;
  esac
  docker compose --env-file "$MILA_ENV_FILE" --env-file "$MILA_DEPLOY/versions.lock" \
    -p "$(cfg MILA_PROJECT)" "${files[@]}" "$@"
}

# Which Compose command some arguments are for.
compose_command() {
  while [ $# -gt 0 ]; do
    case $1 in
      --profile) shift 2 ;;
      -*) shift ;;
      *)
        printf '%s' "$1"
        return 0
        ;;
    esac
  done
}

# `up --wait` gives up as soon as one service reports unhealthy, which a service
# does while its database is being replaced under it. Give it time and retry.
# The text messages that each need a DLT template of their own (the 'sms' rows of
# notification_templates); the id of each is the setting SMS_TEMPLATE_<KIND>.
# shellcheck disable=SC2034  # read by setup.sh and database.sh
SMS_KINDS="account_closed_age account_erase_notice action_needed booking_due breach_notice call_missed
  checkin_due checkin_followup date_answer date_cancelled date_changed date_review date_set
  event_cancelled intro_waiting message_waiting pick_time profile_approved signup_refused_age
  verification_failed verified waitlist_admitted"

compose_up() {
  local attempt
  for attempt in 1 2; do
    compose up -d --wait --wait-timeout 300 "$@" && return 0
    warn "not every service is healthy yet (attempt $attempt): waiting, then trying again"
    sleep 30
  done
  compose up -d --wait --wait-timeout 300 "$@"
}

# What the blanks in the legal texts (packages/copy) are filled from.
LEGAL_SETTINGS=(LEGAL_ENTITY_NAME LEGAL_ENTITY_ADDRESS LEGAL_COURT_CITY LEGAL_HOSTING
  LEGAL_IDENTITY_PROVIDER LEGAL_PHOTO_PROVIDER GRIEVANCE_NAME GRIEVANCE_EMAIL PRIVACY_EMAIL
  SUPPORT_EMAIL)

# A release whose website publishes those texts.
publishes_legal_texts() { [ -d "$MILA_REPO/packages/copy" ]; }

# The settings among them that are still empty, space separated.
legal_missing() {
  local key missing=''
  for key in "${LEGAL_SETTINGS[@]}"; do
    [ -n "$(cfg "$key")" ] || missing+=" $key"
  done
  printf '%s' "${missing# }"
}

# A ~ typed at a prompt arrives as it is. Under sudo it means the home of
# whoever ran it, not root's.
# shellcheck disable=SC2088  # the ~ as it was typed, which nothing has expanded
expand_home() {
  local path=$1 name rest home other='^~[a-z_][a-z0-9_-]*(/|$)'
  if [[ $path != '~' && $path != '~/'* && ! $path =~ $other ]]; then
    printf '%s' "$path"
    return 0
  fi
  name=${path%%/*}
  name=${name#'~'}
  rest=${path#"~$name"}
  name=${name:-${SUDO_USER:-}}
  home=$HOME
  [ -z "$name" ] || home=$(getent passwd "$name" | cut -d: -f6)
  printf '%s' "${home:-$HOME}$rest"
}

# The Firebase service account as one line of base64, from the path of the
# downloaded file, its contents, or base64 already. Fails if it is neither.
service_account_value() {
  local value=$1 json file
  file=$(expand_home "$value")
  if [ -f "$file" ]; then
    json=$(cat -- "$file")
  elif [[ $value == "{"* ]]; then
    json=$value
  else
    json=$(base64 -d <<<"$value" 2>/dev/null) || return 1
  fi
  grep -q '"type"[[:space:]]*:[[:space:]]*"service_account"' <<<"$json" || return 1
  grep -q '"private_key"' <<<"$json" || return 1
  printf '%s' "$json" | base64 | tr -d '\n'
}

# Why service_account_value turned down what was typed.
service_account_refusal() {
  local value=$1 file
  file=$(expand_home "$value")
  if [[ $value == [/~.]* || $value == *.json ]] && [ ! -f "$file" ]; then
    printf 'there is no file at %s: give the full path of the .json file you downloaded' "$file"
  else
    printf 'that is not a Firebase service account file: give the full path of the .json file you downloaded'
  fi
}

container_of() { compose ps -a -q "$1" 2>/dev/null | head -n 1; }

# Waits until a service is running and, if it has a health check, healthy.
wait_healthy() {
  local service=$1 limit=${2:-180} id state i
  for ((i = 0; i < limit; i += 2)); do
    id=$(container_of "$service")
    if [ -n "$id" ]; then
      state=$(docker inspect -f '{{.State.Status}}/{{if .State.Health}}{{.State.Health.Status}}{{end}}' "$id")
      case $state in running/ | running/healthy) return 0 ;; esac
    fi
    sleep 2
  done
  compose logs --tail 40 "$service" >&2 || true
  die "$service did not become healthy in ${limit}s"
}
