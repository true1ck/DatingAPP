# shellcheck shell=bash
# Installation: check the machine, ask, make the secrets, build, start. Safe to
# run again: it keeps every secret and answer it already has.

ASK_NOTHING=''

version_at_least() { [ "$(printf '%s\n' "$2" "${1#v}" | sort -V | head -n 1)" = "$2" ]; }

check_host() {
  local tool version ram_kb free_kb
  [ "$(uname -s)" = Linux ] || die "Linux only"
  for tool in docker git openssl curl; do
    command -v "$tool" >/dev/null || die "install $tool first"
  done
  docker info >/dev/null 2>&1 || die "Docker is not running, or you can't use it"
  version=$(docker compose version --short 2>/dev/null) || die "install the Docker Compose plugin"
  version_at_least "$version" 2.30.0 || die "Docker Compose 2.30 or newer is needed (found $version)"
  ram_kb=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)
  [ "$ram_kb" -ge 7000000 ] || warn "less than 8 GB of RAM: expect trouble"
  free_kb=$(df -Pk "$(dirname "$MILA_REPO")" | awk 'NR == 2 {print $4}')
  [ "$free_kb" -ge 20000000 ] || warn "less than 20 GB of disk free"
  if command -v timedatectl >/dev/null &&
    [ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" = no ]; then
    warn "the clock is not synchronised: sign-in codes and certificates depend on it"
  fi
}

# Creates the settings file, and adds keys a newer release has introduced.
prepare_env_file() {
  local line key
  if [ ! -f "$MILA_ENV_FILE" ]; then
    [ -d "$(dirname "$MILA_ENV_FILE")" ] || install -d -m 700 "$(dirname "$MILA_ENV_FILE")"
    install -m 600 "$MILA_DEPLOY/env.example" "$MILA_ENV_FILE"
  fi
  read_env_file "$MILA_ENV_FILE"
  while IFS= read -r line; do
    [[ $line =~ ^([A-Z][A-Z0-9_]*)= ]] || continue
    key=${BASH_REMATCH[1]}
    if [ -z "${CFG[$key]+set}" ]; then
      printf '%s\n' "$line" >>"$MILA_ENV_FILE"
      line=${line#*=}
      line=${line#"$QUOTE"}
      CFG["$key"]=${line%"$QUOTE"}
    fi
  done <"$MILA_DEPLOY/env.example"
}

apply_answers() {
  local file=$1 line key value
  [ -f "$file" ] || die "no answers file at $file"
  while IFS= read -r line || [ -n "$line" ]; do
    [[ $line =~ ^([A-Z][A-Z0-9_]*)=(.*)$ ]] || continue
    key=${BASH_REMATCH[1]} value=${BASH_REMATCH[2]}
    value=${value#"$QUOTE"}
    value=${value%"$QUOTE"}
    [ -n "${CFG[$key]+set}" ] || die "$file: unknown setting $key"
    env_set "$key" "$value"
  done <"$file"
}

# ask KEY "question" [default]: only when there is no answer yet. A key or
# token is not echoed.
ask() {
  local key=$1 question=$2 default=${3-} reply='' quiet=()
  [ -z "$(cfg "$key")" ] || return 0
  case $key in *_KEY | *_TOKEN | *_SECRET) quiet=(-s) ;; esac
  if [ -z "$ASK_NOTHING" ] && [ -t 0 ]; then
    read -r "${quiet[@]}" -p "$question${default:+ [$default]}: " reply
    [ ${#quiet[@]} = 0 ] || echo
  fi
  reply=${reply:-$default}
  if [ -n "$reply" ]; then env_set "$key" "$reply"; fi
}

# The answer is the path of the file Firebase gives you; it is kept as base64.
ask_service_account() {
  local reply
  [ -z "$(cfg FCM_SERVICE_ACCOUNT)" ] || return 0
  { [ -z "$ASK_NOTHING" ] && [ -t 0 ]; } || return 0
  while :; do
    read -r -p "Firebase service account file, for push notifications (full path): " reply
    [ -n "$reply" ] || return 0
    if reply=$(service_account_value "$reply"); then
      env_set FCM_SERVICE_ACCOUNT "$reply"
      return 0
    fi
    say "That is not a Firebase service account file."
  done
}

ask_questions() {
  step "A few questions (Enter skips the optional ones)"
  ask MILA_DOMAIN "Domain for the web app, for example mila.example.in (the API goes on api.<domain>)"
  ask MILA_MODE "How the internet reaches this PC: tunnel (Cloudflare Tunnel) or public (public IP)" tunnel
  if [ "$(cfg MILA_MODE)" = tunnel ]; then
    ask TUNNEL_TOKEN "Cloudflare tunnel token"
    [ -n "$(cfg TUNNEL_TOKEN)" ] || die "tunnel mode needs the tunnel token"
  fi
  ask OWNER_EMAIL "Your email address, for the owner account"
  ask ONCALL_PHONES "On-call phone numbers, +91..., comma separated"
  ask ONCALL_EMAILS "On-call email addresses, comma separated"
  ask ALERT_WEBHOOK_URL "Webhook for alerts (Slack, Telegram bridge and so on)"
  ask SUPPORT_EMAIL "Support email shown to members"
  ask PRIVACY_NAME "Privacy contact's name"
  ask PRIVACY_EMAIL "Privacy contact's email"
  ask GRIEVANCE_NAME "Grievance officer's name"
  ask GRIEVANCE_EMAIL "Grievance officer's email"
  ask BACKUP_OFFSITE "Off-site backup: a folder on another machine, or s3:https://endpoint/bucket"
  ask BACKUP_PING_URL "URL to ping after each backup"
  ask MSG91_AUTH_KEY "MSG91 auth key (sign-in codes by SMS)"
  ask MSG91_OTP_TEMPLATE_ID "MSG91 template id for sign-in codes"
  ask MSG91_ALERT_TEMPLATE_ID "MSG91 template id for on-call alerts"
  if [ -n "$(cfg MSG91_AUTH_KEY)" ]; then
    local kind
    say "Each kind of text message needs its own DLT template (the runbook has the wording):"
    for kind in $SMS_KINDS; do
      ask "SMS_TEMPLATE_${kind^^}" "MSG91 template id for $kind"
    done
  fi
  ask RESEND_API_KEY "Resend API key, for receipts and alert email"
  if [ -n "$(cfg RESEND_API_KEY)" ]; then
    ask EMAIL_FROM "Sender address for that email (on a domain verified in Resend)"
  fi
  ask_service_account
  ask RAZORPAY_KEY_ID "Razorpay key id, to sell the date pass (skip until you have the account)"
  if [ -n "$(cfg RAZORPAY_KEY_ID)" ]; then
    ask RAZORPAY_KEY_SECRET "Razorpay key secret"
    ask RAZORPAY_WEBHOOK_SECRET "Razorpay webhook secret (make one up; the dashboard's webhook gets the same)"
  fi
  [ -n "$(cfg MILA_DOMAIN)" ] || die "a domain is required"
  [ -n "$(cfg OWNER_EMAIL)" ] || die "the owner's email address is required"
}

# The website's legal texts have blanks; a release that publishes them needs
# every one filled.
ask_legal() {
  publishes_legal_texts || return 0
  say "These appear on the website's privacy and terms pages:"
  ask LEGAL_ENTITY_NAME "Legal name of the business that runs Mila"
  ask LEGAL_ENTITY_ADDRESS "Its registered address, on one line"
  ask LEGAL_COURT_CITY "City whose courts have jurisdiction"
  ask LEGAL_HOSTING "Where the data is kept, for example: our own server in Bengaluru, India"
  ask LEGAL_IDENTITY_PROVIDER "Who checks identities (the provider's name)"
  ask LEGAL_PHOTO_PROVIDER "Who checks photos (the provider's name, or: our own staff)"
}

# check_legal <1 to publish with blanks anyway>
check_legal() {
  local missing
  publishes_legal_texts || return 0
  missing=$(legal_missing)
  if [ -z "$missing" ]; then
    env_set LEGAL_BLANKS ''
    return 0
  fi
  if [ -n "$1" ]; then env_set LEGAL_BLANKS allow; fi
  [ "$(cfg LEGAL_BLANKS)" = allow ] ||
    die "the website's legal pages would have blanks. Still empty: $missing
      Run setup again to be asked, or put them in $MILA_ENV_FILE.
      For a private test only, never for real people: sudo mila setup --allow-legal-blanks"
  warn "############################################################"
  warn "PUBLISHING LEGAL PAGES WITH BLANKS. Private testing only."
  warn "Do not invite anyone until these are set: $missing"
  warn "############################################################"
}

derive_settings() {
  local mode domain api http https suffix=
  mode=$(cfg MILA_MODE)
  domain=$(cfg MILA_DOMAIN)
  [[ $domain =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$ ]] ||
    die "'$domain' is not a domain name (lower case, no https://)"
  api=$(cfg MILA_API_DOMAIN)
  api=${api:-api.$domain}
  env_set MILA_API_DOMAIN "$api"
  http=$(cfg MILA_HTTP_PORT)
  https=$(cfg MILA_HTTPS_PORT)
  case $mode in
    public)
      if [ "$http" = 8080 ]; then http=80; fi
      env_set MILA_HTTP_PORT "$http"
      env_set TRUSTED_PROXIES 127.0.0.1/32
      env_set TLS_DIRECTIVE ""
      env_set API_SITE "$api"
      env_set WEB_SITE "$domain"
      env_set ACME_EMAIL_DIRECTIVE "email $(cfg OWNER_EMAIL)"
      ;;
    tunnel)
      http=8080
      env_set MILA_HTTP_PORT "$http"
      env_set API_SITE "http://$api:$http"
      env_set WEB_SITE "http://$domain:$http"
      env_set TLS_DIRECTIVE ""
      env_set ACME_EMAIL_DIRECTIVE ""
      env_set TRUSTED_PROXIES "$(cfg MILA_CLOUDFLARED_IP)/32"
      ;;
    internal)
      [[ $domain == *.test && $api == *.test ]] || die "--internal-tls is only for .test names"
      if [ "$http" = 80 ]; then http=8080; fi
      if [ "$https" = 443 ]; then https=8443; fi
      env_set MILA_HTTP_PORT "$http"
      env_set MILA_HTTPS_PORT "$https"
      env_set MILA_BIND 127.0.0.1
      env_set TLS_DIRECTIVE "tls internal"
      env_set API_SITE "$api:$https"
      env_set WEB_SITE "$domain:$https"
      suffix=:$https
      ;;
    *) die "the mode is tunnel or public, not '$mode'" ;;
  esac
  env_set SITE_URL "https://$domain$suffix"
  env_set SUPABASE_PUBLIC_URL "https://$api$suffix"
  env_set API_EXTERNAL_URL "https://$api$suffix/auth/v1"
  env_set ADDITIONAL_REDIRECT_URLS "https://$domain$suffix/auth/callback,https://$domain$suffix/app/**"
}

size_for_host() {
  local ram_kb
  ram_kb=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)
  if [ "$ram_kb" -ge 14000000 ]; then
    env_set DB_MEM_LIMIT 6g
    env_set DB_SHARED_BUFFERS 1536MB
    env_set ENGINE_MEM_LIMIT 4g
  elif [ "$ram_kb" -ge 7000000 ]; then
    env_set DB_MEM_LIMIT 3g
    env_set DB_SHARED_BUFFERS 768MB
    env_set ENGINE_MEM_LIMIT 2g
  else
    env_set DB_MEM_LIMIT 2g
    env_set DB_SHARED_BUFFERS 384MB
    env_set ENGINE_MEM_LIMIT 1g
  fi
}

make_directories() {
  local dir
  for dir in db db-config storage caddy/data caddy/config backups state state/pgbackup state/snippets; do
    mkdir -p "$MILA_DATA/$dir"
  done
  chmod 700 "$MILA_DATA/state"
}

# The official scripts, run in a throwaway folder so the vendored files stay as
# they are; their output is read back into our settings file.
generate_supabase_keys() {
  local work key value
  work=$(mktemp -d)
  mkdir "$work/bin"
  cp "$MILA_DEPLOY/supabase/docker-compose.yml" "$work/"
  printf '%s=\n' JWT_SECRET ANON_KEY SERVICE_ROLE_KEY SECRET_KEY_BASE REALTIME_DB_ENC_KEY \
    VAULT_ENC_KEY PG_META_CRYPTO_KEY LOGFLARE_PUBLIC_ACCESS_TOKEN LOGFLARE_PRIVATE_ACCESS_TOKEN \
    S3_PROTOCOL_ACCESS_KEY_ID S3_PROTOCOL_ACCESS_KEY_SECRET MINIO_ROOT_PASSWORD \
    POSTGRES_PASSWORD DASHBOARD_PASSWORD >"$work/.env"
  # add-new-auth-keys.sh needs Node; use the pinned image rather than the host.
  printf '#!/bin/sh\nexec docker run --rm -i %s node "$@"\n' "$(locked NODE_IMAGE)" >"$work/bin/node"
  chmod +x "$work/bin/node"
  (
    cd "$work"
    sh "$MILA_DEPLOY/supabase/utils/generate-keys.sh" --update-env >/dev/null
    PATH="$work/bin:$PATH" sh "$MILA_DEPLOY/supabase/utils/add-new-auth-keys.sh" --update-env >/dev/null
  ) || die "could not generate the Supabase keys"
  for key in JWT_SECRET ANON_KEY SERVICE_ROLE_KEY ANON_KEY_ASYMMETRIC SERVICE_ROLE_KEY_ASYMMETRIC \
    SUPABASE_PUBLISHABLE_KEY SUPABASE_SECRET_KEY JWT_KEYS JWT_JWKS SECRET_KEY_BASE \
    REALTIME_DB_ENC_KEY VAULT_ENC_KEY PG_META_CRYPTO_KEY LOGFLARE_PUBLIC_ACCESS_TOKEN \
    LOGFLARE_PRIVATE_ACCESS_TOKEN S3_PROTOCOL_ACCESS_KEY_ID S3_PROTOCOL_ACCESS_KEY_SECRET \
    POSTGRES_PASSWORD DASHBOARD_PASSWORD; do
    value=$(sed -n "s/^$key=//p" "$work/.env")
    [ -n "$value" ] || die "the key scripts did not produce $key"
    env_set "$key" "$value"
  done
  rm -rf "$work"
}

generate_secrets() {
  local key
  if [ -z "$(cfg JWT_SECRET)" ] || [ -z "$(cfg JWT_KEYS)" ]; then
    [ ! -s "$MILA_DATA/db/PG_VERSION" ] ||
      die "a database exists but its keys are missing: restore $MILA_ENV_FILE from a backup"
    say "Generating the Supabase keys"
    generate_supabase_keys
  fi
  for key in CRON_SECRET ENGINE_SECRET PHONE_HASH_SECRET; do
    [ -n "$(cfg $key)" ] || env_set $key "$(openssl rand -hex 32)"
  done
  for key in ENGINE_DB_PASSWORD BACKUP_PASSWORD; do
    [ -n "$(cfg $key)" ] || env_set $key "$(openssl rand -hex 24)"
  done
  [ -n "$(cfg SEND_SMS_HOOK_SECRET)" ] ||
    env_set SEND_SMS_HOOK_SECRET "v1,whsec_$(openssl rand -base64 32)"
}

# Without this password the backups can't be opened, and it lives on this disk.
confirm_backup_password() {
  local password reply
  [ "$(cfg BACKUP_CONFIRMED)" != yes ] || return 0
  if internal_mode && [ -n "$ASK_NOTHING" ]; then return 0; fi
  [ -t 0 ] || die "run setup in a terminal once, to write down the backup password"
  password=$(cfg BACKUP_PASSWORD)
  step "Write this backup password down and keep it away from this PC"
  say "    $password"
  say "Without it no backup can be opened."
  while :; do
    read -r -p "Type its last six characters to continue: " reply
    [ "$reply" = "${password: -6}" ] && break
    say "That doesn't match."
  done
  env_set BACKUP_CONFIRMED yes
}

install_timers() {
  local unit
  command -v systemctl >/dev/null || {
    warn "no systemd: run 'mila backup' hourly and 'mila health' every minute yourself"
    return 0
  }
  for unit in "$MILA_DEPLOY"/systemd/*; do
    sed "s|@MILA@|$MILA_DEPLOY/mila|g; s|@ENV@|$MILA_ENV_FILE|g" "$unit" \
      >"/etc/systemd/system/$(basename "$unit")"
  done
  systemctl daemon-reload
  systemctl enable --now mila-backup.timer mila-health.timer mila-drill.timer
  ln -sf "$MILA_DEPLOY/mila" /usr/local/bin/mila
}

cmd_setup() {
  local answers='' internal='' blanks=''
  while [ $# -gt 0 ]; do
    case $1 in
      --answers)
        answers=${2:?--answers needs a file}
        shift 2
        ;;
      --internal-tls)
        internal=1
        shift
        ;;
      --allow-legal-blanks)
        blanks=1
        shift
        ;;
      *) die "unknown option $1" ;;
    esac
  done
  [ "$(id -u)" = 0 ] || die "run setup with sudo"

  step "Checking this machine"
  check_host
  prepare_env_file
  if [ -n "$answers" ]; then
    ASK_NOTHING=1
    apply_answers "$answers"
  fi
  if [ -n "$(cfg FCM_SERVICE_ACCOUNT)" ]; then
    local account
    account=$(service_account_value "$(cfg FCM_SERVICE_ACCOUNT)") ||
      die "FCM_SERVICE_ACCOUNT is not a Firebase service account (give the path of the .json file)"
    env_set FCM_SERVICE_ACCOUNT "$account"
  fi
  if [ -n "$internal" ]; then
    env_set MILA_MODE internal
  elif [ "$(cfg MILA_MODE)" = internal ]; then
    die "this is a test install: pass --internal-tls"
  fi
  refuse_stand_ins
  ask_questions
  ask_legal
  check_legal "$blanks"
  derive_settings
  export_derived
  make_directories
  size_for_host
  generate_secrets
  confirm_backup_password
  git_repo rev-parse --short=12 HEAD >"$MILA_DATA/state/version" 2>/dev/null ||
    echo local >"$MILA_DATA/state/version"
  export_derived

  step "Images (the first run takes a while)"
  compose pull --ignore-buildable --policy missing --quiet
  compose build

  step "Database"
  apply_database

  step "Starting every service"
  start_stack

  step "Owner account"
  staff_add "$(cfg OWNER_EMAIL)" owner

  if ! internal_mode; then
    step "Timers"
    install_timers
  fi

  step "First backup, and a check that it restores"
  cmd_backup --dump
  cmd_restore drill

  step "Checks"
  cmd_doctor || warn "fix the FAIL lines above, then run: mila doctor"

  step "Done"
  say "Web app:  $(cfg SITE_URL)"
  say "API:      $(cfg SUPABASE_PUBLIC_URL)"
  say "Settings: $MILA_ENV_FILE (keep a copy of the backup password off this PC)"
  case $(cfg MILA_MODE) in
    tunnel) say "In Cloudflare, point $(cfg MILA_DOMAIN) and $(cfg MILA_API_DOMAIN) to http://caddy:8080." ;;
    public) say "DNS needs A records for $(cfg MILA_DOMAIN) and $(cfg MILA_API_DOMAIN); ports 80 and 443 must reach this PC." ;;
  esac
}
