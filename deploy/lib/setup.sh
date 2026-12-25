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
    clean_setting "$key" "$value" || die "$file: $key: $WRONG"
    env_set "$key" "$CLEANED"
  done <"$file"
}

can_ask() { [ -z "$ASK_NOTHING" ] && [ -t 0 ]; }

# Optional questions answered with Enter are not asked again.
skipped() { [[ " $(cfg SETUP_SKIPPED) " == *" $1 "* ]]; }

skip() {
  local list
  list=$(cfg SETUP_SKIPPED)
  skipped "$1" || env_set SETUP_SKIPPED "${list:+$list }$1"
}

stopped() { die "stopped: run 'sudo mila setup' again, it keeps your answers"; }

# Whether ask would put the question, so that what introduces it is only said
# then. A usable answer is not asked about again, nor a skipped optional one.
will_ask() {
  local key=$1 required=${2-} saved
  can_ask || return 1
  saved=$(cfg "$key")
  if [ -n "$saved" ]; then
    ! clean_setting "$key" "$saved"
    return
  fi
  [ -n "$required" ] || ! skipped "$key"
}

# The command every message names. Linked before anything can go wrong, so that
# "run 'sudo mila setup' again" works as it is typed. Test installs share their
# machine, and leave it alone.
install_command() {
  ln -sf "$MILA_DEPLOY/mila" /usr/local/bin/mila ||
    warn "could not link /usr/local/bin/mila: type $MILA_DEPLOY/mila where this says mila"
}

# ask KEY "question" [default] [required]: only when there is no usable answer
# yet. Each answer is checked as it is typed, and asked again until it can be
# used. A key or password is not echoed.
ask() {
  local key=$1 question=$2 default=${3-} required=${4-} saved reply quiet=()
  saved=$(cfg "$key")
  if [ -n "$saved" ]; then
    if clean_setting "$key" "$saved"; then
      if [ "$CLEANED" != "$saved" ]; then env_set "$key" "$CLEANED"; fi
      return 0
    fi
    can_ask || die "$key in $MILA_ENV_FILE can't be used: $WRONG"
    say "The saved $key can't be used: $WRONG"
  elif ! can_ask; then
    if [ -n "$default" ]; then env_set "$key" "$default"; fi
    return 0
  elif [ -z "$required" ] && skipped "$key"; then
    return 0
  fi
  if is_secret "$key"; then quiet=(-s); fi
  while :; do
    read -r "${quiet[@]}" -p "$question${default:+ [$default]}: " reply || stopped
    [ ${#quiet[@]} = 0 ] || echo
    reply=${reply:-$default}
    if [ -z "$reply" ]; then
      [ -n "$required" ] || break
      say "  This one is needed. (Ctrl-C stops; your answers so far are kept.)"
    elif clean_setting "$key" "$reply" && check_place "$key" "$CLEANED"; then
      env_set "$key" "$CLEANED"
      return 0
    else
      say "  $WRONG"
    fi
  done
  # A saved value that can't be used does not stay.
  if [ -n "$saved" ]; then env_set "$key" ''; fi
  skip "$key"
}

# The answer is the path of the file Firebase gives you; it is kept as base64.
ask_service_account() {
  local reply
  [ -z "$(cfg FCM_SERVICE_ACCOUNT)" ] || return 0
  can_ask || return 0
  ! skipped FCM_SERVICE_ACCOUNT || return 0
  while :; do
    read -r -p "Firebase service account file, for push notifications (full path): " reply || stopped
    [ -n "$reply" ] || break
    local value
    if value=$(service_account_value "$reply"); then
      env_set FCM_SERVICE_ACCOUNT "$value"
      return 0
    fi
    value=$(service_account_refusal "$reply")
    say "  ${value^}"
  done
  skip FCM_SERVICE_ACCOUNT
}

# Staff and partners sign in by a link sent by email.
ask_mail() {
  local had port
  had=$(cfg SMTP_HOST)
  ask SMTP_HOST "Mail server (SMTP) for sign-in mail, for example smtp.gmail.com"
  [ -n "$(cfg SMTP_HOST)" ] || return 0
  if can_ask && { [ -z "$had" ] || [ -z "$(cfg SMTP_PORT)" ]; }; then
    port=$(cfg SMTP_PORT)
    env_set SMTP_PORT ''
    ask SMTP_PORT "The mail server's port" "${port:-587}" required
  fi
  ask SMTP_USER "User name for the mail server (often your email address)"
  ask SMTP_PASS "Password for the mail server (for Gmail, an app password)"
  ask SMTP_ADMIN_EMAIL "Email address the sign-in mail comes from" '' required
  [ -n "$had" ] || check_mail_server
}

# ask_questions <1 to publish with blanks anyway>
ask_questions() {
  local legal=''
  if publishes_legal_texts && [ -z "${1:-}" ] && [ "$(cfg LEGAL_BLANKS)" != allow ]; then legal=required; fi
  step "A few questions (Enter skips the optional ones)"
  if can_ask && [ -n "$(cfg SETUP_SKIPPED)" ]; then
    say "What you skipped before is not asked again. Set it any time: sudo mila config set <KEY>"
  fi
  ask MILA_DOMAIN "Domain for the web app, for example mila.example.in (the API goes on api.<domain>)" '' required
  ask MILA_MODE "How the internet reaches this PC: tunnel (Cloudflare Tunnel) or public (public IP)" tunnel required
  if [ "$(cfg MILA_MODE)" = tunnel ]; then
    ask TUNNEL_TOKEN "Cloudflare tunnel token" '' required
    [ -n "$(cfg TUNNEL_TOKEN)" ] || die "tunnel mode needs the tunnel token"
  fi
  ask OWNER_EMAIL "Your email address, for the owner account" '' required
  ask_mail
  ask ONCALL_PHONES "On-call mobile numbers, like +919812345678, comma separated"
  ask ONCALL_EMAILS "On-call email addresses, comma separated"
  ask ALERT_WEBHOOK_URL "Webhook for alerts (Slack, Telegram bridge and so on)"
  ask SUPPORT_EMAIL "Support email shown to members" '' "$legal"
  ask PRIVACY_NAME "Privacy contact's name"
  ask PRIVACY_EMAIL "Privacy contact's email" '' "$legal"
  ask GRIEVANCE_NAME "Grievance officer's name" '' "$legal"
  ask GRIEVANCE_EMAIL "Grievance officer's email" '' "$legal"
  ask BACKUP_OFFSITE "Off-site backup: a folder on another disk or machine, or s3:https://endpoint/bucket"
  if [[ $(cfg BACKUP_OFFSITE) == s3:* ]]; then
    ask BACKUP_S3_ACCESS_KEY_ID "Access key id for the bucket"
    ask BACKUP_S3_SECRET_ACCESS_KEY "Secret access key for the bucket"
  fi
  ask BACKUP_PING_URL "URL to ping after each backup"
  ask MSG91_AUTH_KEY "MSG91 auth key (sign-in codes by SMS)"
  ask MSG91_OTP_TEMPLATE_ID "MSG91 template id for sign-in codes"
  ask MSG91_ALERT_TEMPLATE_ID "MSG91 template id for on-call alerts"
  if [ -n "$(cfg MSG91_AUTH_KEY)" ]; then
    local kind said=''
    for kind in $SMS_KINDS; do
      if [ -z "$said" ] && will_ask "SMS_TEMPLATE_${kind^^}"; then
        say "Each kind of text message needs its own DLT template (the runbook has the wording):"
        said=1
      fi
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
  local need=required
  publishes_legal_texts || return 0
  if [ -n "${1:-}" ] || [ "$(cfg LEGAL_BLANKS)" = allow ]; then need=''; fi
  local key
  for key in LEGAL_ENTITY_NAME LEGAL_ENTITY_ADDRESS LEGAL_COURT_CITY LEGAL_HOSTING \
    LEGAL_IDENTITY_PROVIDER LEGAL_PHOTO_PROVIDER; do
    if will_ask "$key" "$need"; then
      say "These appear on the website's privacy and terms pages, and in the notice members agree to:"
      break
    fi
  done
  ask LEGAL_ENTITY_NAME "Legal name of the business that runs Mila" '' "$need"
  ask LEGAL_ENTITY_ADDRESS "Its registered address, on one line" '' "$need"
  ask LEGAL_COURT_CITY "City whose courts have jurisdiction" '' "$need"
  ask LEGAL_HOSTING "Where the data is kept, for example: our own server in Bengaluru, India" '' "$need"
  ask LEGAL_IDENTITY_PROVIDER "Who checks identities (the provider's name, or: our own staff)" '' "$need"
  ask LEGAL_PHOTO_PROVIDER "Who checks photos (the provider's name, or: our own staff)" '' "$need"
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
  for dir in db db-config storage caddy/data caddy/data/log caddy/config logs backups state \
    state/pgbackup state/snippets; do
    mkdir -p "$MILA_DATA/$dir"
  done
  chmod 700 "$MILA_DATA/state" "$MILA_DATA/logs"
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

# Whether the database already has what a step would add. When it can't be
# asked, the step is listed.
done_already() {
  [ "$(db_psql -At -v "email=$(cfg OWNER_EMAIL)" -f - 2>/dev/null <<<"select exists ($1);")" = t ]
}

# What is left for the owner to do, at the end of setup.
next_steps() {
  local site owner signed_in='' missing
  site=$(cfg SITE_URL)
  owner=$(cfg OWNER_EMAIL)
  if done_already "select 1 from auth.users
      where lower(email) = lower(:'email') and last_sign_in_at is not null"; then signed_in=1; fi
  say ""
  say "Next, in order (docs/runbooks/production.md, \"The first day\", has each step):"
  # Someone who has signed in has reached the site, so it is pointed at this PC.
  if [ -z "$signed_in" ]; then
    case $(cfg MILA_MODE) in
      tunnel) say "  - In Cloudflare, point $(cfg MILA_DOMAIN) and $(cfg MILA_API_DOMAIN) to http://caddy:8080." ;;
      public) say "  - DNS needs A records for $(cfg MILA_DOMAIN) and $(cfg MILA_API_DOMAIN); ports 80 and 443 must reach this PC." ;;
    esac
    if [ -n "$(cfg SMTP_HOST)" ] && [ -n "$(cfg SMTP_ADMIN_EMAIL)" ]; then
      say "  - Sign in: open $site/login, type $owner, and open the link that arrives by mail."
    else
      say "  - No mail server is set, so $site/login can't send you a link. Get a one-time link here:"
      say "        sudo mila staff link $owner"
      say "    or set mail up: sudo mila config set SMTP_HOST, then SMTP_PORT, SMTP_USER, SMTP_PASS and SMTP_ADMIN_EMAIL."
    fi
  fi
  if ! internal_mode && ! done_already "select 1 from auth.mfa_factors f join auth.users u on u.id = f.user_id
      where lower(u.email) = lower(:'email') and f.status = 'verified'"; then
    say "  - Add an authenticator app at $site/admin/mfa: the staff site does nothing without it."
  fi
  [ -n "$(cfg MSG91_AUTH_KEY)" ] ||
    say "  - Nobody can get a sign-in code until MSG91 is set: sudo mila config set MSG91_AUTH_KEY"
  missing=$(sms_templates_missing)
  if [ -n "$missing" ]; then
    say "  - Give the ids of your text message templates; these have none, so they are not sent:"
    say "        $missing"
    say "    Each with: sudo mila config set SMS_TEMPLATE_<KIND> (the runbook, \"Text messages\", has the wording)."
  fi
  done_already "select 1 from public.venue_slots where starts_at > now()" ||
    say "  - Add a café and its times at $site/admin/venues"
  done_already "select 1 from public.cities where is_open" ||
    say "  - Open your city at $site/admin/config"
  say "  - Check everything: sudo mila doctor"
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
}

setup_stopped() {
  [ $? = 0 ] ||
    printf 'mila: setup did not finish. Put right what is said above, then run: sudo mila setup (your answers are kept)\n' >&2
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
  [ -n "$internal" ] || install_command
  # Whatever stops it, say how to carry on.
  trap setup_stopped EXIT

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
  ask_questions "$blanks"
  ask_legal "$blanks"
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
  compose pull --ignore-buildable --policy missing --quiet ||
    die "downloading failed (see above; often the network or a full disk)"
  compose build || die "building failed (see above; often the network or a full disk)"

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
  # Each as a command of its own: a disk that can't be written must not hide
  # what comes after, and a subshell here would not stop at its first failure.
  "$MILA_DEPLOY/mila" backup --dump ||
    warn "the first backup did not work: see above, then run: sudo mila backup --dump"
  "$MILA_DEPLOY/mila" restore drill ||
    warn "the restore check did not pass: see above, then run: sudo mila restore drill"

  step "Checks"
  cmd_doctor || warn "fix the FAIL lines above, then run: mila doctor"

  step "Done"
  say "Web app:  $(cfg SITE_URL)"
  say "API:      $(cfg SUPABASE_PUBLIC_URL)"
  say "Settings: $MILA_ENV_FILE (keep a copy of the backup password off this PC)"
  next_steps
  trap - EXIT
}
