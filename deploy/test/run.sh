#!/usr/bin/env bash
# The whole proof on a throwaway install (project mila-ci), as CI runs it:
# set up from nothing, database tests, the public door, the end-to-end scripts,
# back up, destroy, restore, and the same images without any stand-in.
#
#   sudo deploy/test/run.sh <empty work folder>
#
# Needs Docker, the repository's npm packages (npm ci) with Playwright's
# Chromium, certutil, and ENGINE_PYTHON (a Python with services/engine
# installed). It adds app.mila.test and api.mila.test to /etc/hosts and trusts
# the install's own certificate authority, and undoes both at the end.
# MILA_CI_EXTRA_COMPOSE adds Compose files (e.g. a build mirror); KEEP=1 leaves
# the install running.
set -euo pipefail

test_dir=$(cd "$(dirname "$0")" && pwd)
deploy=$(dirname "$test_dir")
repo=$(dirname "$deploy")
work=${1:?usage: run.sh <work folder>}
mkdir -p "$work"
work=$(cd "$work" && pwd)
project=mila-ci
export MILA_ENV_FILE="$work/mila.env"
export SUPABASE_TELEMETRY_DISABLED=1 DO_NOT_TRACK=1 NEXT_TELEMETRY_DISABLED=1
# Where compose.ci.yml publishes the vendor stand-ins.
export FAKES_PORT=${FAKES_PORT:-58200}
nss="sql:$HOME/.pki/nssdb"
hosts_line='127.0.0.1 app.mila.test api.mila.test # mila-deploy-test'

mila() { "$deploy/mila" "$@"; }
step() { printf '\n######## %s\n' "$*"; }
value() { sed -n "s/^$1='\(.*\)'$/\1/p" "$MILA_ENV_FILE"; }
extra() { sed -i "s|^MILA_EXTRA_COMPOSE=.*|MILA_EXTRA_COMPOSE='$1'|" "$MILA_ENV_FILE"; }
db() { docker exec "$project-db-1" psql -U postgres -h 127.0.0.1 -v ON_ERROR_STOP=1 -At -c "$1"; }
counts() {
  db "select (select count(*) from auth.users) || ' users, ' || (select count(*) from public.profiles)
    || ' profiles, ' || (select count(*) from storage.objects) || ' files, '
    || (select count(*) from public.staff_roles) || ' staff'"
}
# What the stand-in webhook has received, within two and a half minutes.
webhook_got() {
  local i sent
  for ((i = 0; i < 150; i += 3)); do
    sent=$(curl -fsS --noproxy '*' "http://127.0.0.1:$FAKES_PORT/sent?channel=webhook")
    grep -qF -- "$1" <<<"$sent" && return 0
    sleep 3
  done
  echo "the webhook never received: $1" >&2
  return 1
}
# The faults doctor reported. The free space of the machine running the test says
# nothing about the install, so a full build machine is not one.
faults() { grep '^FAIL' "$work/doctor.log" | grep -v 'disk has room'; }
# Doctor's exit status covers that too, so it is its report that is judged: it
# must have run to its last check.
doctor_report() {
  mila doctor >"$work/doctor.log" || true
  cat "$work/doctor.log"
  grep -q 'contact information' "$work/doctor.log"
}
trust_ca() {
  export NODE_EXTRA_CA_CERTS="$work/data/state/test-ca.crt"
  mkdir -p "$HOME/.pki/nssdb"
  certutil -L -d "$nss" >/dev/null 2>&1 || certutil -N -d "$nss" --empty-password
  certutil -D -d "$nss" -n mila-deploy-test >/dev/null 2>&1 || true
  certutil -A -d "$nss" -t "C,," -n mila-deploy-test -i "$NODE_EXTRA_CA_CERTS"
}

[ "$(id -u)" = 0 ] || { echo "run with sudo" >&2; exit 1; }
if [ ! -f "$MILA_ENV_FILE" ] && [ -n "$(docker ps -aq --filter "label=com.docker.compose.project=$project")" ]; then
  echo "a $project install from another folder exists; remove it first" >&2
  exit 1
fi

added_hosts=
finish() {
  local status=$?
  if [ $status != 0 ] && [ -f "$MILA_ENV_FILE" ]; then
    mila status || true
    for service in functions auth web caddy; do
      echo "--- $service"
      docker logs --tail 40 "$project-$service-1" 2>&1 || true
    done
  fi
  if [ -z "${KEEP:-}" ]; then
    if [ -f "$MILA_ENV_FILE" ]; then mila down -v >/dev/null 2>&1 || true; fi
    rm -rf "$work/data" "$work/backups" "$work/mila.env" "$work/written-down" "$work/firebase.json" \
      "$work/answers-blank" "$work/release"
    certutil -D -d "$nss" -n mila-deploy-test >/dev/null 2>&1 || true
    if [ -n "$added_hosts" ]; then sed -i '/# mila-deploy-test$/d' /etc/hosts; fi
  fi
  exit $status
}
trap finish EXIT

export no_proxy="${no_proxy:+$no_proxy,}app.mila.test,api.mila.test"
export NO_PROXY="$no_proxy"
if ! getent hosts app.mila.test >/dev/null; then
  echo "$hosts_line" >>/etc/hosts
  added_hosts=1
fi

step "Static checks"
"$test_dir/check.sh"

overlays="$test_dir/compose.ci.yml${MILA_CI_EXTRA_COMPOSE:+,$MILA_CI_EXTRA_COMPOSE}"
sed -e "s|^MILA_DATA=.*|MILA_DATA='$work/data'|" \
  -e "s|^BACKUP_LOCAL=.*|BACKUP_LOCAL='$work/backups'|" \
  -e "s|^MILA_EXTRA_COMPOSE=.*|MILA_EXTRA_COMPOSE='$overlays'|" \
  "$test_dir/answers.example" >"$work/answers"
# A throwaway Firebase account that only the push stand-in accepts, given to
# setup as a file, the way the owner gives the real one.
node "$repo/tools/fakes/fcm-account.mjs" | cut -d= -f2- | base64 -d >"$work/firebase.json"
printf "FCM_SERVICE_ACCOUNT='%s'\n" "$work/firebase.json" >>"$work/answers"
if [ -d "$repo/packages/copy" ]; then
  step "Setup refuses to publish blank legal texts"
  grep -v '^LEGAL_ENTITY_NAME=' "$work/answers" >"$work/answers-blank"
  if mila setup --answers "$work/answers-blank" --internal-tls >"$work/blank.log" 2>&1; then
    cat "$work/blank.log"
    exit 1
  fi
  grep -q 'legal pages would have blanks. Still empty: LEGAL_ENTITY_NAME' "$work/blank.log" ||
    { cat "$work/blank.log"; exit 1; }
  rm -f "$MILA_ENV_FILE"
fi

step "Set up from nothing"
mila setup --answers "$work/answers" --internal-tls
trust_ca
# Every kind of text message has its own setting for a DLT template id.
for kind in $(db "select kind from public.notification_templates where channel = 'sms'"); do
  grep -q "^SMS_TEMPLATE_${kind^^}=" "$deploy/env.example" ||
    { echo "no setting for the '$kind' text message" >&2; exit 1; }
done
# Links to public files are built from the API's public address.
[ "$(db "select value #>> '{}' from public.app_config where key = 'api_url'")" = "$(value SUPABASE_PUBLIC_URL)" ]
# Receipts name the business setup asked for.
[ "$(db "select value #>> '{}' from public.app_config where key = 'legal_entity_name'")" = "$(value LEGAL_ENTITY_NAME)" ]
step "Setup again changes nothing"
before=$(sha256sum "$MILA_ENV_FILE")
mila setup --answers "$work/answers" --internal-tls >"$work/setup-again.log" 2>&1 ||
  { cat "$work/setup-again.log"; exit 1; }
[ "$(sha256sum "$MILA_ENV_FILE")" = "$before" ] || { echo "setup changed the settings" >&2; exit 1; }
grep -q ' 0 migration(s) applied' "$work/setup-again.log"
trust_ca
doctor_report
# The only fault a test install may have is its stand-ins.
if faults | grep -v 'no stand-ins'; then exit 1; fi

step "An alert from this machine reaches the webhook through the database"
mila doctor --alert >"$work/doctor-alert.log" 2>&1 || true
webhook_got 'test alert from mila doctor' || { cat "$work/doctor-alert.log"; exit 1; }

step "A service that dies is restarted and reported, then closed"
docker kill "$project-engine-1" >/dev/null
mila health
[ "$(docker inspect -f '{{.State.Running}}' "$project-engine-1")" = true ]
webhook_got 'engine was unhealthy and has been restarted'
open_alerts="select count(*) from public.ops_alerts where dedupe_key = 'host:engine' and resolved_at is null"
for ((i = 0; i < 90; i += 5)); do
  mila health
  [ "$(db "$open_alerts")" != 0 ] || break
  sleep 5
done
[ "$(db "$open_alerts")" = 0 ]

step "The host tells the database about its disk and backups"
mila health
[ "$(db "select count(*) from public.host_health
  where reported_at > now() - interval '5 minutes' and last_backup_at > now() - interval '1 hour'")" = 1 ]

step "Database tests on the production database image"
# They assume a fresh database, without what setup tells it about this host.
# (`mila migrate` puts both back.)
db "delete from vault.secrets where name in ('project_url', 'cron_secret')" >/dev/null
db "update public.app_config set value = 'null' where key = 'api_url'" >/dev/null
db "delete from public.host_health" >/dev/null
(cd "$repo" && SEND_SMS_HOOK_SECRET=$(value SEND_SMS_HOOK_SECRET) npx supabase test db \
  --db-url "postgresql://postgres:$(value POSTGRES_PASSWORD)@127.0.0.1:55422/postgres?sslmode=disable")
mila migrate

step "The public door"
node "$test_dir/check.mjs"
step "Guessed codes and made-up addresses"
node "$test_dir/lock.mjs"
if [ -f "$repo/apps/mobile/web/index.html" ]; then
  step "The app in a browser"
  (cd "$repo" && node "$test_dir/app.mjs")
fi

step "A sign-in link from mila staff link"
(cd "$repo" && node "$test_dir/staff-link.mjs")

step "End-to-end scripts"
"$test_dir/e2e.sh" phone_sign_in onboarding matching intros date payment event chat safety verification privacy ops
"$test_dir/e2e.sh" web_sign_in
for check in pages ops safety verification payments partner; do
  if [ -f "$repo/scripts/e2e/web/$check.mjs" ]; then "$test_dir/e2e.sh" "web/$check"; fi
done
for check in onboarding mutual_yes book_and_chat safety_and_you events; do
  if [ -f "$repo/scripts/e2e/app/$check.mjs" ]; then "$test_dir/e2e.sh" "app/$check"; fi
done

step "An update to a new release, and one that can't be applied"
# Releases are made in a throwaway clone, which then updates the install.
release="$work/release"
rm -rf "$release"
git clone -q "$repo" "$release"
in_release() { git -C "$release" -c user.name=test -c user.email=test@mila.test "$@"; }
installed=$(in_release rev-parse HEAD)
in_release commit -q --allow-empty -m "a new release"
good=$(in_release rev-parse HEAD)
echo 'select 1 / 0;' >"$release/supabase/migrations/9999_broken.sql"
in_release add -A
in_release commit -q -m "a release whose migration fails"
broken=$(in_release rev-parse HEAD)
in_release checkout -q --detach "$installed"
version() { cat "$work/data/state/version"; }
"$release/deploy/mila" update "$good"
[ "$(version)" = "$(in_release rev-parse --short=12 "$good")" ]
if "$release/deploy/mila" update "$broken" >"$work/update-broken.log" 2>&1; then
  cat "$work/update-broken.log"
  exit 1
fi
grep -q 'rolled back to' "$work/update-broken.log" || { cat "$work/update-broken.log"; exit 1; }
[ "$(version)" = "$(in_release rev-parse --short=12 "$good")" ]
[ "$(in_release rev-parse HEAD)" = "$good" ]
[ "$(db "select value #>> '{}' from public.app_config where key = 'maintenance'")" = false ]
[ "$(curl -s -o /dev/null -w '%{http_code}' --noproxy '*' --cacert "$NODE_EXTRA_CA_CERTS" \
  "$(value SITE_URL)/login")" = 200 ]
echo "ok    updated, and rolled back from the release that failed"
# The containers go back to this checkout's files.
mila up
rm -rf "$release"

step "Test members"
mila seed-test --count 4
member=$(node "$test_dir/production.mjs" member)
echo "$member"
step "A matching run through the stack's own engine"
node "$test_dir/engine.mjs"
rows=$(counts)

step "Back up, destroy, restore"
mila backup --dump
value BACKUP_PASSWORD >"$work/written-down"
chmod 600 "$work/written-down"
# The plain dump went into its snapshot and not one copy stayed on disk.
[ ! -e "$work/data/state/pgbackup/mila.dump" ]
RESTIC_PASSWORD=$(cat "$work/written-down") docker run --rm -e RESTIC_PASSWORD -v "$work/backups:/repo" \
  "$(sed -n 's/^RESTIC_IMAGE=//p' "$deploy/versions.lock")" -r /repo ls --tag dump latest |
  grep -x /mila/db/mila.dump >/dev/null
echo "ok    the dump is in the snapshot and not on disk"
# The year's logs, in a snapshot of their own.
logs_in_backup=$(RESTIC_PASSWORD=$(cat "$work/written-down") docker run --rm -e RESTIC_PASSWORD \
  -v "$work/backups:/repo" "$(sed -n 's/^RESTIC_IMAGE=//p' "$deploy/versions.lock")" \
  -r /repo ls --host mila-logs latest)
grep -q '^/mila-logs/services/functions-' <<<"$logs_in_backup"
grep -qx /mila-logs/access/access.log <<<"$logs_in_backup"
echo "ok    the services' and the proxy's logs are backed up"
mila down -v
rm -rf "$work/data" "$MILA_ENV_FILE"
RESTIC_PASSWORD=$(cat "$work/written-down") "$deploy/mila" restore --from "$work/backups" --yes
trust_ca
[ "$(counts)" = "$rows" ] || { echo "rows differ: before '$rows', after '$(counts)'" >&2; exit 1; }
[ "$(node "$test_dir/production.mjs" member)" = "$member" ] ||
  { echo "the test member's data differs after the restore" >&2; exit 1; }
echo "ok    restored: $rows; the test member's photo is byte for byte the same"
compgen -G "$work/data/logs/functions-*.log*" >/dev/null
[ -s "$work/data/caddy/data/log/access.log" ]
echo "ok    and the logs came with them"
mila restore drill
node "$test_dir/check.mjs"

step "A restore brings back nobody who has since been erased"
# seed-test gave three of its members a sign-in code; the first is the one
# checked above, so the other two are erased.
IFS=, read -r _ one two <<<"$(value SMS_TEST_OTP)"
first=$(db "select id from auth.users where phone = '${one%%:*}'")
second=$(db "select id from auth.users where phone = '${two%%:*}'")
accounts="select count(*) from auth.users where id in ('$first', '$second')"
closed="select count(*) from public.profiles where id in ('$first', '$second')
  and onboarding_state = 'deleted' and erasing_at = 'epoch'"
[ "$(db "$accounts")" = 2 ]
# The nightly erasure, run now until the account is gone.
erase_due() {
  local i
  for ((i = 0; i < 120; i += 5)); do
    db "select public.invoke_edge_function('hard-delete')" >/dev/null
    sleep 5
    [ "$(db "select count(*) from auth.users where id = '$1'")" != 0 ] || return 0
  done
  echo "the account was not erased" >&2
  return 1
}
erase() {
  db "select public.schedule_erasure('$1', now())" >/dev/null
  erase_due "$1"
}
newest() { mila restore --list | grep -oE '^[0-9a-f]{8}' | tail -n 1; }
# A snapshot from before both erasures. A newer one in the same hour would
# replace it, so it is given an old date.
before=$(newest)
RESTIC_PASSWORD=$(value BACKUP_PASSWORD) docker run --rm -e RESTIC_PASSWORD -v "$work/backups:/repo" \
  "$(sed -n 's/^RESTIC_IMAGE=//p' "$deploy/versions.lock")" -r /repo rewrite --quiet --forget \
  --new-time '2020-01-01 00:00:00' "$before"
before=$(mila restore --list | grep ' 2020-01-01 ' | grep -oE '^[0-9a-f]{8}' | tail -n 1)
erase "$first"
mila backup # the first erasure is now on record in the newest backup,
erase "$second" # the second only in the database about to be replaced
mila restore "$before" --replace --yes
trust_ca
[ "$(db "$accounts")" = 2 ]
[ "$(db "$closed")" = 2 ]
echo "ok    both came back from the old snapshot, closed"
# The same after losing the database: only the newest backup knows.
mila down
rm -rf "$work/data/db" "$work/data/db-config" "$work/data/storage"
mila restore "$before" --yes
trust_ca
[ "$(db "$closed")" = 2 ]
erase_due "$first"
erase_due "$second"
[ "$(db "$accounts")" = 0 ]
echo "ok    and again with the database lost; the nightly erasure removed them"

step "The same images without stand-ins"
extra "${MILA_CI_EXTRA_COMPOSE:-}"
# The throwaway push account means nothing to the real Google, and the mail
# catcher goes with the stand-ins.
sed -i "s|^FCM_SERVICE_ACCOUNT=.*|FCM_SERVICE_ACCOUNT=''|;s|^SMTP_HOST=.*|SMTP_HOST=''|" "$MILA_ENV_FILE"
mila up
[ -z "$(docker ps -q --filter "name=$project-fakes-")" ]
doctor_report
if faults; then exit 1; fi
node "$test_dir/production.mjs" member refuses
# (A pipe into grep -q would fail under pipefail once grep stops reading.)
logs=$(docker logs "$project-functions-1" 2>&1)
grep -q sms_failed <<<"$logs"

step "Remove the test members"
mila purge-test --yes
[ "$(db "select count(*) from auth.users where phone like '9100%'")" = 0 ]

step "All checks passed"
