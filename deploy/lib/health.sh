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

# alert <p0|warn> <key> <text>: through the database when it can, so that SMS and
# email go out too; straight to the webhook when it can't. It never fails, so
# that a broken alert channel can't stop the health check; ALERT_FAILED says so.
ALERT_FAILED=''
alert() {
  local severity=$1 key=$2 text=$3 stamp
  printf 'mila health: %s: %s\n' "$severity" "$text" >&2
  if [ -n "$(container_of db)" ] && [ "$(sql_value "select count(*) from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname = 'raise_alert'" 2>/dev/null)" = 1 ]; then
    db_psql -q -v "severity=$severity" -v "key=host:$key" -v "text=$text" -f - >/dev/null <<'SQL' && return 0
select public.raise_alert('host', :'severity', :'key', :'text', '{}');
SQL
  fi
  stamp="$MILA_DATA/state/alert-$key"
  if [ -f "$stamp" ] && [ $(($(date +%s) - $(cat "$stamp"))) -lt 21600 ]; then return 0; fi
  if send_webhook "$text"; then
    date +%s >"$stamp"
  else
    ALERT_FAILED=1
    warn "the alert could not be sent: check ALERT_WEBHOOK_URL"
  fi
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

# Status code Caddy gives for a path on the API name, as a member would get it.
proxy_status() {
  local method=$1 path=$2 ip host port url args
  ip=$(caddy_address) || return 1
  host=$(cfg MILA_API_DOMAIN)
  case $(cfg MILA_MODE) in
    tunnel) port=$(cfg MILA_HTTP_PORT) url="http://$host:$port$path" args=() ;;
    internal) port=$(cfg MILA_HTTPS_PORT) url="https://$host:$port$path" args=(--cacert "$MILA_DATA/state/test-ca.crt") ;;
    *) port=$(cfg MILA_HTTPS_PORT) url="https://$host:$port$path" args=() ;;
  esac
  curl -s -o /dev/null -w '%{http_code}' -m 10 --noproxy '*' --path-as-is \
    --resolve "$host:$port:$ip" -X "$method" "${args[@]}" "$url"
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
    ! grep -qE '^(ALLOW_STAND_INS|STAND_IN_[A-Z]+|SMS_DRY_RUN)=(yes|true)$' <<<"$env"
}

# The edge functions work as service_role.
tables_closed_to_server() {
  sql_value "select string_agg(c.relname, ', ') from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind in ('r', 'p')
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
  provider=${provider:-manual}
  if release_reads "name === \"$provider\""; then
    pass "identity checks are configured ($provider)"
  else
    note "identity checks: this release has no '$provider' provider (members can't finish signing up)"
  fi
  vendor "email" "no sign-in mail for staff and partners" SMTP_HOST SMTP_ADMIN_EMAIL
  vendor "answer embeddings" "written answers don't count in matching" OPENAI_API_KEY
  vendor "introduction notes" "notes come from the template" ANTHROPIC_API_KEY NOTE_MODEL
  vendor "payments" "the date pass can't be sold" RAZORPAY_KEY_ID RAZORPAY_KEY_SECRET RAZORPAY_WEBHOOK_SECRET
  vendor "push notifications" "members get no push" FCM_SERVICE_ACCOUNT
  vendor "alerts" "nobody is told when something breaks" ALERT_WEBHOOK_URL
  vendor "off-site backup" "losing this PC loses everything" BACKUP_OFFSITE
  vendor "contact information" "members must see it before launch" SUPPORT_EMAIL PRIVACY_EMAIL GRIEVANCE_EMAIL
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
  check "the proxy refuses everything it should" "see deploy/caddy/Caddyfile" closed_paths_answer_404
  if [ -n "$(container_of db)" ]; then
    compare_migrations
    check "database migrations are up to date" "run: mila migrate" \
      test $((${#PENDING[@]} + ${#CHANGED[@]})) = 0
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

cmd_doctor() {
  local last failed_jobs free send_alert=
  DOCTOR_FAILED=0
  if [ "${1:-}" = --release ]; then
    check_release release
    [ "$DOCTOR_FAILED" = 0 ]
    return
  fi
  if [ "${1:-}" = --alert ]; then send_alert=1; fi

  check_release
  check "the settings file is private" "chmod 600 $MILA_ENV_FILE" \
    test "$(stat -c %a "$MILA_ENV_FILE")" = 600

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
  if [ "$(age_of "$MILA_DATA/state/last-drill")" -gt 1209600 ]; then
    note "no restore drill in two weeks: run mila restore drill"
  else
    pass "a backup was restore-tested within two weeks"
  fi
  free=$(disk_used_percent)
  check "disk has room" "$free% used" test "$free" -lt 85
  if command -v timedatectl >/dev/null &&
    [ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" = no ]; then
    fail "the clock is not synchronised"
  fi
  doctor_vendors
  if [ -n "$send_alert" ]; then
    rm -f "$MILA_DATA/state/alert-test"
    alert warn test "this is a test alert from mila doctor"
    if [ -n "$ALERT_FAILED" ]; then fail "the test alert could not be sent"; else say "Test alert sent: check that it arrived."; fi
  fi
  [ "$DOCTOR_FAILED" = 0 ]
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

cmd_health() {
  local service id state used available days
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
      running/ | running/healthy | running/starting) ;;
      *) restart_unhealthy "$service" ;;
    esac
  done

  if ! sql_value 'select 1' >/dev/null 2>&1; then
    alert p0 database "the database does not answer"
    return 0
  fi
  used=$(disk_used_percent)
  [ "$used" -lt 85 ] || alert p0 disk "the disk is $used% full"
  available=$(awk '/^MemTotal:/ {total = $2} /^MemAvailable:/ {free = $2} END {print int(free * 100 / total)}' /proc/meminfo)
  [ "$available" -ge 5 ] || alert warn memory "only $available% of memory is available"
  if [ -f "$MILA_DATA/state/last-backup" ] && [ "$(age_of "$MILA_DATA/state/last-backup")" -gt 10800 ]; then
    alert p0 backup "no backup has succeeded for over 3 hours"
  fi
  if [ "$(cfg MILA_MODE)" = public ] && days=$(certificate_days_left) && [ "$days" -lt 14 ]; then
    alert p0 certificate "the TLS certificate expires in $days days"
  fi
}
