# shellcheck shell=bash
# `mila doctor` reports on the whole install; `mila health` runs every minute,
# restarts what is unhealthy and raises alerts.

DOCTOR_FAILED=0
pass() { printf 'ok    %s\n' "$*"; }
note() { printf 'WARN  %s\n' "$*"; }
fail() {
  printf 'FAIL  %s\n' "$*"
  DOCTOR_FAILED=1
}

# check "description" "what to do" command...
check() {
  local what=$1 hint=$2
  shift 2
  if "$@"; then pass "$what"; else fail "$what: $hint"; fi
}

json_escape() {
  local text=${1//\\/\\\\}
  text=${text//\"/\\\"}
  printf '%s' "${text//$'\n'/ }"
}

send_webhook() {
  local url
  url=$(cfg ALERT_WEBHOOK_URL)
  [ -n "$url" ] || return 1
  printf '{"text":"%s"}' "$(json_escape "Mila $(cfg MILA_DOMAIN): $1")" |
    curl -fsS -m 10 -H 'content-type: application/json' --data-binary @- "$url" >/dev/null
}

# alert <p0|warn> <key> <text>: kept in the database, from where the ops-alert
# function sends it by webhook, SMS and email. When that path is down, straight
# to the webhook. It never fails, so that a broken channel can't stop the health
# check; ALERT_FAILED says so.
ALERT_FAILED=''
alert() {
  local severity=$1 key=$2 text=$3
  printf 'mila health: %s: %s\n' "$severity" "$text" >&2
  if raise_in_database "$severity" "$key" "$text" && sender_up; then return 0; fi
  alert_webhook "$key" "$text"
}

# At most one message in six hours for the same thing.
alert_webhook() {
  local stamp="$MILA_DATA/state/alert-$1"
  if [ -f "$stamp" ] && [ $(($(date +%s) - $(cat "$stamp"))) -lt 21600 ]; then return 0; fi
  if send_webhook "$2"; then
    date +%s >"$stamp"
  else
    ALERT_FAILED=1
    warn "the alert could not be sent: check ALERT_WEBHOOK_URL"
  fi
}

raise_in_database() {
  [ -n "$(container_of db)" ] || return 1
  db_psql -q -v "severity=$1" -v "key=host:$2" -v "text=$3" -f - >/dev/null 2>&1 <<'SQL'
select public.raise_alert('host', :'severity', :'key', :'text', '{}');
SQL
}

# The sender is a function that the database calls every minute.
sender_up() {
  local service id
  for service in db api-gw functions; do
    id=$(container_of "$service")
    [ -n "$id" ] || return 1
    [ "$(docker inspect -f '{{.State.Health.Status}}' "$id" 2>/dev/null)" = healthy ] || return 1
  done
}

# The condition is over, so the next time is a new alert. One that hasn't been
# sent yet is left for the sender.
clear_alerts() {
  local key keys=
  for key; do
    rm -f "$MILA_DATA/state/alert-$key"
    keys+="${keys:+,}host:$key"
  done
  db_psql -q -v "keys=$keys" -f - >/dev/null 2>&1 <<'SQL' || true
select public.resolve_alert(dedupe_key) from public.ops_alerts
where resolved_at is null
  and (dedupe_key = any (string_to_array(:'keys', ',')) or dedupe_key like 'host:test-%')
  and (sent_count > 0 or created_at < now() - interval '15 minutes');
SQL
}

age_of() { echo $(($(date +%s) - $(cat "$1" 2>/dev/null || echo 0))); }

disk_used_percent() { df -P "$MILA_DATA" | awk 'NR == 2 {sub("%", "", $5); print $5}'; }

# Where Caddy can be reached from this machine, whatever the mode.
caddy_address() {
  local id
  id=$(container_of caddy)
  [ -n "$id" ] || return 1
  docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$id"
}

# Status code Caddy gives for a path on a name (the API's, unless another is
# given), as a member would get it. Fails with curl's own error if it can't.
proxy_status() {
  local method=$1 path=$2 ip host port url args
  ip=$(caddy_address) || return 1
  host=${3:-$(cfg MILA_API_DOMAIN)}
  case $(cfg MILA_MODE) in
    tunnel) port=$(cfg MILA_HTTP_PORT) url="http://$host:$port$path" args=() ;;
    internal) port=$(cfg MILA_HTTPS_PORT) url="https://$host:$port$path" args=(--cacert "$MILA_DATA/state/test-ca.crt") ;;
    *) port=$(cfg MILA_HTTPS_PORT) url="https://$host:$port$path" args=() ;;
  esac
  curl -s -o /dev/null -w '%{http_code}' -m 10 --noproxy '*' --path-as-is \
    --resolve "$host:$port:$ip" -X "$method" "${args[@]}" "$url"
}

# Whether the proxy serves a name at all; if not, PROXY_WRONG says what to do.
PROXY_WRONG=''
proxy_serves() {
  local host=$1 status=0
  proxy_status GET / "$host" >/dev/null || status=$?
  case $status in
    0) return 0 ;;
    35 | 51 | 58 | 60)
      PROXY_WRONG="no certificate for $host: check that its DNS record points to this PC and that ports 80 and 443 reach it (sudo mila logs caddy)"
      ;;
    *) PROXY_WRONG="the proxy does not answer for $host: see sudo mila logs caddy" ;;
  esac
  return 1
}

closed_paths_answer_404() {
  local method path code
  while read -r method path; do
    code=$(proxy_status "$method" "$path") || return 1
    [ "$code" = 404 ] || {
      say "      $method $path answered $code"
      return 1
    }
  done <<'PATHS'
GET /auth/v1/admin/users
POST /auth/v1/signup
GET /rest/v1/
GET /pg/
GET /storage/v1/s3
GET /storage/v1/bucket
POST /functions/v1/auth-send-sms
POST /functions/v1/push-send
POST /functions/v1/purge-files
POST /functions/v1/ops-alert
POST /functions/v1/email-send
POST /functions/v1/chat-screen
POST /functions/v1/member-access
POST /functions/v1/travel-times
POST /functions/v1/banned-faces
GET /
PATHS
}

services_healthy() {
  local service id state bad=0
  for service in $(compose config --services); do
    id=$(container_of "$service")
    state=missing
    if [ -n "$id" ]; then
      state=$(docker inspect -f '{{.State.Status}}/{{if .State.Health}}{{.State.Health.Status}}{{end}}' "$id")
    fi
    case $state in
      running/ | running/healthy) ;;
      *)
        say "      $service is $state"
        bad=1
        ;;
    esac
  done
  [ $bad = 0 ]
}

# Only Caddy may be reachable from outside this machine, and only in public mode.
only_expected_ports() {
  local line service bad=0
  while read -r line; do
    service=${line%% *}
    case $line in
      *"0.0.0.0:"* | *"[::]:"* | *":::"*)
        [ "$service" = caddy ] && [ "$(cfg MILA_MODE)" = public ] && continue
        say "      $line"
        bad=1
        ;;
    esac
  done <<<"$(docker ps --filter "label=com.docker.compose.project=$(cfg MILA_PROJECT)" \
    --format '{{.Label "com.docker.compose.service"}} {{.Ports}}')"
  [ $bad = 0 ]
}

functions_env() {
  docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$(container_of functions)"
}

production_functions() {
  local env
  env=$(functions_env)
  grep -qx 'MILA_ENV=production' <<<"$env" &&
    ! grep -qE '^(ALLOW_STAND_INS|STAND_IN_[A-Z]+)=(yes|true)$|^[A-Z0-9_]+_BASE_URL=.' <<<"$env"
}

# The edge functions work as service_role.
# server_secrets holds keys that never leave the database, so it is closed on
# purpose (supabase/migrations/0026_privacy.sql).
tables_closed_to_server() {
  sql_value "select string_agg(c.relname, ', ') from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind in ('r', 'p') and c.relname <> 'server_secrets'
      and not has_table_privilege('service_role', c.oid, 'select, insert')"
}

tables_without_rls() {
  sql_value "select string_agg(c.relname, ', ') from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind in ('r', 'p') and not c.relrowsecurity"
}

test_codes_only_for_test_numbers() {
  local entry
  for entry in ${CFG[SMS_TEST_OTP]//,/ }; do
    [[ $entry =~ ^9100[0-9]{8}:[0-9]{6}$ ]] || return 1
  done
}

vendor() {
  local what=$1 effect=$2 key missing=
  shift 2
  for key in "$@"; do
    [ -n "$(cfg "$key")" ] || missing+=" $key"
  done
  if [ -z "$missing" ]; then pass "$what is configured"; else note "$what: set$missing ($effect)"; fi
}

# Whether this release's functions read a setting at all.
release_reads() { grep -rqsF -- "$1" "$MILA_REPO/supabase/functions"; }

doctor_legal() {
  local missing
  publishes_legal_texts || return 0
  missing=$(legal_missing)
  if [ -n "$missing" ]; then
    fail "the legal pages have blanks (private testing only): set $missing"
  elif [ "$(cfg LEGAL_APPROVED)" != yes ]; then
    note "legal pages are marked Draft: after a lawyer approves them, mila config set LEGAL_APPROVED (yes)"
  else
    pass "the legal pages are filled and approved"
  fi
}

# Text messages about a date or a safety check need a template id approved by
# the SMS vendor, stored in the database.
doctor_sms_templates() {
  local missing
  missing=$(sms_templates_missing)
  if [ -n "$missing" ]; then
    note "notification SMS: no DLT id for $missing: those texts are not sent (mila config set SMS_TEMPLATE_<kind>)"
  fi
}

doctor_vendors() {
  local provider
  if [ "$(cfg SMS_PROVIDER)" != twilio ]; then
    vendor "SMS (MSG91)" "nobody can sign in" MSG91_AUTH_KEY MSG91_OTP_TEMPLATE_ID
  elif release_reads TWILIO_ACCOUNT_SID; then
    vendor "SMS (Twilio)" "nobody can sign in" TWILIO_ACCOUNT_SID TWILIO_AUTH_TOKEN TWILIO_MESSAGING_SERVICE_SID
  else
    note "SMS: this release sends only through MSG91: set SMS_PROVIDER to msg91 (nobody can sign in)"
  fi
  provider=$(cfg VERIFICATION_PROVIDER)
  # Left empty, the database says (set on this host, or since by staff).
  [ -n "$provider" ] || provider=$(sql_value "select value #>> '{}' from public.app_config
    where key = 'verification_mode'" 2>/dev/null) || provider=''
  case ${provider:-manual} in
    manual) pass "identity checks: a selfie, then a video call by your staff" ;;
    cashfree) vendor "identity checks (Cashfree)" "members can't finish signing up" \
      CASHFREE_CLIENT_ID CASHFREE_CLIENT_SECRET ;;
    *) note "identity checks: a live server has no '$provider' provider (members can't finish signing up)" ;;
  esac
  doctor_mail
  vendor "app email (Resend)" "no receipts and no alert email" RESEND_API_KEY
  if [ -n "$(cfg RESEND_API_KEY)" ] && [ -z "$(cfg EMAIL_FROM)$(cfg SMTP_ADMIN_EMAIL)" ]; then
    note "app email (Resend): no sender address: set EMAIL_FROM"
  fi
  vendor "on-call SMS" "alerts don't reach a phone" ONCALL_PHONES MSG91_ALERT_TEMPLATE_ID MSG91_AUTH_KEY
  doctor_sms_templates
  vendor "answer embeddings" "written answers don't count in matching" OPENAI_API_KEY
  vendor "introduction notes" "notes come from the template" ANTHROPIC_API_KEY NOTE_MODEL
  vendor "payments" "the date pass can't be sold" RAZORPAY_KEY_ID RAZORPAY_KEY_SECRET RAZORPAY_WEBHOOK_SECRET
  if [ -n "$(cfg GOOGLE_ROUTES_API_KEY)$(cfg OLA_MAPS_API_KEY)" ]; then
    pass "travel times are configured"
  else
    note "travel times: set GOOGLE_ROUTES_API_KEY or OLA_MAPS_API_KEY (matching uses straight-line guesses)"
  fi
  vendor "push notifications" "members get no push" FCM_SERVICE_ACCOUNT
  vendor "alerts" "nobody is told when something breaks" ALERT_WEBHOOK_URL
  vendor "off-site backup" "losing this PC loses everything" BACKUP_OFFSITE
  vendor "contact information" "members must see it before launch" SUPPORT_EMAIL PRIVACY_EMAIL GRIEVANCE_EMAIL
}

# Set is not the same as sending, so one mail is tried.
doctor_mail() {
  local status=0
  if [ -z "$(cfg SMTP_HOST)" ] || [ -z "$(cfg SMTP_ADMIN_EMAIL)" ]; then
    vendor "sign-in email" "no sign-in mail for staff and partners" SMTP_HOST SMTP_ADMIN_EMAIL
    return 0
  fi
  if ! mail_server_answers; then
    fail "sign-in email: nothing answers at $(cfg SMTP_HOST) port $(cfg SMTP_PORT): check SMTP_HOST and SMTP_PORT"
    return 0
  fi
  if [ -z "$(container_of web)" ] || [ -z "$(container_of auth)" ]; then
    note "sign-in email: not tried, as the website or sign-in is not running"
    return 0
  fi
  send_sign_in_mail || status=$?
  case $status in
    0) pass "sign-in email goes out: a sign-in link was just sent to $(cfg OWNER_EMAIL)" ;;
    1) fail "sign-in email does not go out: $MAIL_WRONG (check the SMTP_* settings: sudo mila config set SMTP_PASS, and so on)" ;;
    *) note "sign-in email: $MAIL_WRONG" ;;
  esac
}

# Receipts keep the seller as it was when the money was taken.
doctor_receipts() {
  local blank
  blank=$(sql_value "select count(*) from public.app_config s, public.app_config on_
    where on_.key = 'payments_enabled' and on_.value = 'true'::jsonb
      and s.key in ('legal_entity_name', 'legal_entity_address')
      and coalesce(s.value #>> '{}', '') = ''" 2>/dev/null) || return 0
  if [ "$blank" != 0 ]; then
    fail "the date pass is on and receipts would have no business name or address: sudo mila config set LEGAL_ENTITY_NAME, then LEGAL_ENTITY_ADDRESS"
  fi
}

# What a release can get wrong. `mila update` goes back if one of these fails.
check_release() {
  local rls

  check "every service is running and healthy" "see: mila status, mila logs" services_healthy
  check "nothing but the proxy is reachable from outside" "remove the published port" only_expected_ports
  # A test install has stand-ins on purpose; only the full report says so.
  if [ -z "${1:-}" ] || [ -z "$(cfg MILA_EXTRA_COMPOSE)" ]; then
    check "functions run as production, with no stand-ins" "remove MILA_EXTRA_COMPOSE and run mila up" production_functions
  fi
  # A missing certificate is not the Caddyfile's doing, so it is said apart.
  if proxy_serves "$(cfg MILA_API_DOMAIN)"; then
    check "the proxy refuses everything it should" "see deploy/caddy/Caddyfile" closed_paths_answer_404
  else
    fail "$PROXY_WRONG"
  fi
  if [ -n "$(container_of db)" ]; then
    compare_migrations
    check "database migrations are up to date" "run: mila migrate" \
      test $((${#PENDING[@]} + ${#CHANGED[@]})) = 0
    if [ "$(sql_value "select count(*) from pg_proc where proname = 'is_production'")" != 0 ]; then
      check "the database is in production mode" "alter database postgres reset mila.env" \
        test "$(sql_value 'select public.is_production()')" = t
    fi
    rls=$(tables_without_rls)
    check "every table has row-level security" "missing on: $rls" test -z "$rls"
    rls=$(tables_closed_to_server)
    check "the edge functions can use the tables" "service_role has no grant on: $rls" test -z "$rls"
    check "the database can call the functions" "run: mila migrate" \
      test "$(sql_value "select count(*) from vault.secrets where name in ('project_url', 'cron_secret')")" = 2
  else
    fail "the database is not running"
  fi
}

# What only the database knows: its calls to the functions, and alerts nobody
# has dealt with. Tables a release doesn't have yet are skipped.
doctor_database_calls() {
  local answered failed open
  read -r answered failed < <(db_psql -At -F ' ' -c "select
    count(*) filter (where status_code between 200 and 299),
    count(*) filter (where status_code is null or status_code >= 300)
    from net._http_response where created > now() - interval '1 hour'") || true
  if [ "${failed:-0}" = 0 ]; then
    pass "calls from the database to the functions work"
  elif [ "$answered" = 0 ]; then
    fail "every scheduled call to the functions failed in the last hour: see net._http_response"
  else
    note "$failed scheduled call(s) to the functions failed in the last hour: see net._http_response"
  fi
  open=$(sql_value "select count(*) from public.ops_alerts
    where resolved_at is null and acked_at is null" 2>/dev/null) || return 0
  if [ "$open" != 0 ]; then
    note "$open alert(s) not acknowledged: read them and press Acknowledge on $(cfg SITE_URL)/admin"
  fi
}

# Values typed by hand that a service could not use.
doctor_settings() {
  local key saved how
  while read -r key; do
    saved=$(cfg "$key")
    case $key in FCM_SERVICE_ACCOUNT | SMS_TEST_OTP*) continue ;; esac
    [ -n "$saved" ] || continue
    how="sudo mila config set $key"
    case $key in MILA_DOMAIN | MILA_API_DOMAIN | MILA_MODE) how="edit $MILA_ENV_FILE, then sudo mila setup" ;; esac
    if ! clean_setting "$key" "$saved"; then
      fail "$key can't be used: $WRONG ($how)"
    elif [ "$CLEANED" != "$saved" ]; then
      is_secret "$key" || how+=", and type $CLEANED"
      fail "$key is not written the way it is used: $how"
    fi
  done <<<"$(typed_settings)"
}

doctor_cities() {
  local open broken
  open=$(sql_value "select count(*) from public.cities where is_open") || return 0
  broken=$(sql_value "select string_agg(name, ', ' order by name) from public.cities
    where weekly_matching_open and not is_open")
  if [ -n "$broken" ]; then
    fail "weekly introductions are on for a city that is not open ($broken), so nobody can join there: on the staff site, /admin/config, Change the city, tick Open to members"
  elif [ "$open" = 0 ]; then
    note "no city is open, so everyone waits: on the staff site, /admin/config, Change the city, tick Open to members"
  else
    pass "a city is open"
  fi
}

doctor_backup_folders() {
  local key repo
  for key in BACKUP_LOCAL BACKUP_OFFSITE; do
    repo=$(cfg "$key")
    [[ -n $repo && $repo != s3:* ]] || continue
    if knows_repository "$repo" && [ ! -f "$repo/config" ]; then
      fail "the backups in $repo ($key) are not there: is its disk or share plugged in and mounted?"
    elif [ "$key" = BACKUP_OFFSITE ] && ! internal_mode && [ -d "$repo" ] && same_disk "$repo"; then
      fail "BACKUP_OFFSITE ($repo) is on this PC's own disk, so it is lost with it: use another disk or a network share"
    fi
  done
}

cmd_doctor() {
  local last failed_jobs free send_alert=
  DOCTOR_FAILED=0
  if [ "${1:-}" = --release ]; then
    check_release release
    [ "$DOCTOR_FAILED" = 0 ]
    return
  fi
  if [ "${1:-}" = --alert ]; then send_alert=1; fi

  if stopped_on_purpose; then
    fail "Mila is stopped (sudo mila down), so nothing was checked: start it with sudo mila up"
    return 1
  fi
  check_release
  # The website's own name needs its certificate too.
  if [ "$(cfg MILA_MODE)" != tunnel ] && ! proxy_serves "$(cfg MILA_DOMAIN)"; then fail "$PROXY_WRONG"; fi
  check "the settings file is private" "chmod 600 $MILA_ENV_FILE" \
    test "$(stat -c %a "$MILA_ENV_FILE")" = 600
  doctor_settings

  if [ -n "$(container_of db)" ]; then
    failed_jobs=$(sql_value "select count(*) from cron.job_run_details
      where status = 'failed' and start_time > now() - interval '24 hours'")
    last=$(sql_value "select coalesce(round(extract(epoch from now() - max(start_time)))::int, -1)
      from cron.job_run_details")
    if [ "$failed_jobs" != 0 ]; then
      note "$failed_jobs scheduled job run(s) failed in the last day: select * from cron.job_run_details"
    elif [ "$last" = -1 ] || [ "$last" -gt 4000 ]; then
      note "no scheduled job has run lately (normal in the first hour)"
    else
      pass "scheduled jobs are running"
    fi
    doctor_database_calls
    doctor_cities
    doctor_receipts
    if [ "$(cfg HOOK_BEFORE_USER_CREATED)" != true ]; then
      note "anyone can create an email account through the API: the sign-up check arrives with a later migration"
    fi
    if [ "$(sql_value "select count(*) from pg_roles where rolname = 'mila_engine'")" = 0 ]; then
      note "no mila_engine role: matching runs can't reach the database"
    fi
  fi

  check "fixed sign-in codes are for +9100 test numbers only" "run: mila test-login off" \
    test_codes_only_for_test_numbers
  last=$(age_of "$MILA_DATA/state/last-backup")
  if [ "$last" -lt 10800 ]; then
    pass "a backup was taken within 3 hours"
  else
    fail "no recent backup: run mila backup and check the timers"
  fi
  doctor_backup_folders
  if [ "$(age_of "$MILA_DATA/state/last-drill")" -gt 1209600 ]; then
    note "no restore drill in two weeks: run mila restore drill"
  else
    pass "a backup was restore-tested within two weeks"
  fi
  doctor_logs
  free=$(disk_used_percent)
  check "disk has room" "$free% used" test "$free" -lt 85
  if command -v timedatectl >/dev/null &&
    [ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" = no ]; then
    fail "the clock is not synchronised"
  fi
  doctor_legal
  doctor_vendors
  if [ -n "$send_alert" ]; then
    alert warn "test-$(date +%s)" "this is a test alert from mila doctor"
    if [ -n "$ALERT_FAILED" ]; then
      fail "the test alert could not be sent"
    else
      say "Test alert sent or queued: check that it arrives within two minutes."
    fi
  fi
  [ "$DOCTOR_FAILED" = 0 ]
}

# Kept for a year (deploy/lib/logs.sh): how much that takes, and whether the
# copies are being made.
doctor_logs() {
  local dirs=() dir size
  for dir in "$(logs_dir)" "$(access_logs_dir)"; do
    [ ! -d "$dir" ] || dirs+=("$dir")
  done
  size=0
  [ ${#dirs[@]} = 0 ] || size=$(du -shc "${dirs[@]}" 2>/dev/null | tail -n 1 | cut -f1) || size='?'
  if [ "$(age_of "$MILA_DATA/state/last-log-archive")" -gt 900 ]; then
    note "the services' logs have not been copied for 15 minutes: check the timers, or run sudo mila logs archive"
  else
    pass "logs are kept for $LOG_KEEP_DAYS days (they take $size so far)"
  fi
}

# Stopped with `mila down` and not started since.
stopped_on_purpose() { [ -e "$MILA_DATA/state/stopped" ] && [ -z "$(container_of db)" ]; }

# When the last sign-in mail of the past hour did not go: whoever asked was told
# it was on its way. A later one that went ends it, doctor's own included.
mail_failed_at() {
  local last
  [ -n "$(cfg SMTP_HOST)" ] || return 1
  last=$(mail_log 60m |
    grep -E '"level":"error".*"status":500|"path":"/(otp|magiclink|recover)".*"status":200' |
    tail -n 1) || true
  [[ $last == *'"level":"error"'* ]] || return 1
  sed -n 's/.*"time":"\([^"]*\)".*/\1/p' <<<"$last"
}

# Restarts an unhealthy service, at most three times an hour.
restart_unhealthy() {
  local service=$1 log="$MILA_DATA/state/restarts-$1" now recent
  now=$(date +%s)
  recent=$(awk -v since=$((now - 3600)) '$1 > since' "$log" 2>/dev/null || true)
  if [ "$(grep -c . <<<"$recent")" -ge 3 ]; then
    alert p0 "$service" "$service keeps failing and is no longer restarted automatically"
    return 0
  fi
  printf '%s\n%s\n' "$recent" "$now" | grep . >"$log"
  compose up -d --no-deps "$service" >/dev/null 2>&1 || true
  compose restart "$service" >/dev/null 2>&1 || true
  alert warn "$service" "$service was unhealthy and has been restarted"
}

certificate_days_left() {
  local ip host end
  ip=$(caddy_address) || return 1
  host=$(cfg MILA_API_DOMAIN)
  end=$(openssl s_client -connect "$ip:$(cfg MILA_HTTPS_PORT)" -servername "$host" </dev/null 2>/dev/null |
    openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2)
  [ -n "$end" ] || return 1
  echo $((($(date -d "$end" +%s) - $(date +%s)) / 86400))
}

# The disk and the last finished backup, for the database's health watch. Nothing
# is said before the first backup: there is nothing to be late yet.
report_host_health() {
  local last
  last=$(cat "$MILA_DATA/state/last-backup" 2>/dev/null) || last=''
  db_psql -q -v "used=$1" -v "last=$last" -f - >/dev/null 2>&1 <<'SQL' || warn "could not report to the database"
select public.report_host_health(:'used'::int, to_timestamp(nullif(:'last', '')::double precision))
where :'last' <> '' or exists (select 1 from public.host_health);
SQL
}

cmd_health() {
  local service id state used available days stuck fine=() archived=1
  # The year's logs, first and whatever else is going on.
  archive_logs || archived=''
  # Nothing is restarted after `mila down`, during a restore, or during an
  # update (a flag older than an hour is a leftover).
  if [ -e "$MILA_DATA/state/stopped" ] || [ -e "$MILA_DATA/state/restoring" ]; then return 0; fi
  if [ -n "$(find "$MILA_DATA/state/updating" -mmin -60 2>/dev/null)" ]; then return 0; fi

  for service in $(compose config --services); do
    id=$(container_of "$service")
    state=missing
    if [ -n "$id" ]; then
      state=$(docker inspect -f '{{.State.Status}}/{{if .State.Health}}{{.State.Health.Status}}{{end}}' "$id")
    fi
    case $state in
      running/ | running/healthy) fine+=("$service") ;;
      running/starting) ;;
      *) restart_unhealthy "$service" ;;
    esac
  done

  if ! sql_value 'select 1' >/dev/null 2>&1; then
    alert p0 database "the database does not answer"
    return 0
  fi
  fine+=(database)
  if [ -n "$archived" ]; then
    fine+=(logs)
  else
    alert warn logs "the services' logs could not be copied to the year's archive: run sudo mila logs archive"
  fi
  used=$(disk_used_percent)
  # Where the database watches the host it raises the disk alert itself, and
  # notices if these reports stop. Until the first backup it has no report to go
  # by (see report_host_health), so the alert is raised from here.
  local watched=
  if has_relation public.host_health; then
    report_host_health "$used"
    [ ! -f "$MILA_DATA/state/last-backup" ] || watched=1
  fi
  if [ "$used" -ge 85 ] && [ -z "$watched" ]; then
    alert p0 disk "the disk is $used% full"
  else
    fine+=(disk)
  fi
  available=$(awk '/^MemTotal:/ {total = $2} /^MemAvailable:/ {free = $2} END {print int(free * 100 / total)}' /proc/meminfo)
  if [ "$available" -lt 5 ]; then
    alert warn memory "only $available% of memory is available"
  else
    fine+=(memory)
  fi
  if [ -f "$MILA_DATA/state/last-backup" ] && [ "$(age_of "$MILA_DATA/state/last-backup")" -gt 10800 ]; then
    alert p0 backup "no backup has succeeded for over 3 hours"
  else
    fine+=(backup)
  fi
  local mail_at when
  if mail_at=$(mail_failed_at); then
    when='in the last hour'
    [ -z "$mail_at" ] || when="at $(TZ=Asia/Kolkata date -d "$mail_at" '+%H:%M India time')"
    alert warn mail "a sign-in email could not be sent $when: run sudo mila doctor"
  else
    fine+=(mail)
  fi
  if [ "$(cfg MILA_MODE)" = public ] && days=$(certificate_days_left); then
    if [ "$days" -lt 14 ]; then
      alert p0 certificate "the TLS certificate expires in $days days"
    else
      fine+=(certificate)
    fi
  fi
  clear_alerts "${fine[@]}"
  # A backstop: the database's own sender has had ten minutes and failed.
  stuck=$(sql_value "select count(*) from public.ops_alerts where resolved_at is null
    and acked_at is null and sent_count = 0 and created_at < now() - interval '10 minutes'" 2>/dev/null) || stuck=0
  if [ "$stuck" != 0 ]; then
    alert_webhook undelivered "$stuck alert(s) could not be delivered: run mila doctor"
  fi
  service_report
}
