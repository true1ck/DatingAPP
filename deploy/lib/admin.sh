# shellcheck shell=bash
# Staff accounts and test members.

STAFF_ROLES='owner reviewer safety support analyst'

# Runs a JavaScript file or expression in the web container, which has Node and
# supabase-js, with the service key passed by name (never on a command line).
in_web() {
  local args=()
  while [[ ${1:-} == -e ]]; do
    args+=(-e "$2")
    shift 2
  done
  MILA_SERVICE_KEY=$(cfg SUPABASE_SECRET_KEY) compose exec -T -e MILA_SERVICE_KEY "${args[@]}" web "$@"
}

auth_admin() {
  local path=$1 body=$2
  in_web -e "MILA_PATH=$path" -e "MILA_BODY=$body" node -e '
    fetch("http://api-gw:8000/auth/v1/admin/" + process.env.MILA_PATH, {
      method: "POST",
      headers: {
        apikey: process.env.MILA_SERVICE_KEY,
        authorization: "Bearer " + process.env.MILA_SERVICE_KEY,
        "content-type": "application/json",
      },
      body: process.env.MILA_BODY,
    }).then(async (response) => {
      const text = await response.text();
      if (!response.ok) { console.error(response.status, text); process.exit(1); }
      console.log(text);
    });'
}

user_id_for() {
  db_psql -At -v "email=$1" -f - <<'SQL'
select id from auth.users where lower(email) = lower(:'email');
SQL
}

staff_add() {
  local email=$1 role=$2 id
  valid_email "$email" || die "'$email' is not an email address"
  [[ " $STAFF_ROLES " == *" $role "* ]] || die "role must be one of: $STAFF_ROLES"
  # The sign-up check, once it exists, lets in only invited addresses.
  if has_relation public.invited_emails; then
    db_psql -q -v "email=$email" -f - >/dev/null <<'SQL' || warn "could not add to invited_emails"
insert into public.invited_emails (email) values (:'email') on conflict do nothing;
SQL
  fi
  id=$(user_id_for "$email")
  if [ -z "$id" ]; then
    auth_admin users "{\"email\":\"$email\",\"email_confirm\":true}" >/dev/null ||
      die "could not create the account"
    id=$(user_id_for "$email")
  fi
  db_psql -q -v "id=$id" -v "role=$role" -f - >/dev/null <<'SQL'
insert into public.staff_roles (user_id, role) values (:'id', :'role')
on conflict (user_id, role) do update set revoked_at = null;
select public.audit('system', 'staff_added', 'user', :'id', jsonb_build_object('role', :'role'));
SQL
  say "$email has the $role role."
}

# A sign-in link to hand over in person, for when no mail server is set up.
staff_link() {
  local email=$1 site hash
  valid_email "$email" || die "'$email' is not an email address"
  [ -n "$(user_id_for "$email")" ] || die "no account for $email: mila staff add $email <role>"
  site=$(cfg SITE_URL)
  hash=$(auth_admin generate_link "{\"type\":\"magiclink\",\"email\":\"$email\"}" |
    sed -n 's/.*"hashed_token":"\([^"]*\)".*/\1/p')
  [ -n "$hash" ] || die "could not make a link"
  say "Open within an hour, on the device that should be signed in. It works once:"
  say "  $site/auth/callback?token_hash=$hash&type=magiclink"
  if ! grep -q token_hash "$MILA_REPO/apps/web/app/auth/callback/route.ts" 2>/dev/null; then
    warn "this release's web app does not accept such links yet; use the email sign-in on $site/login"
  fi
}

# Asks Auth for a sign-in link to the owner, as the sign-in page does: a server
# that takes connections and still refuses to send (a wrong password, a sender
# it won't accept, no encryption) shows only when a mail is tried.
# 0: the mail server took it. 1: it did not go. 2: none could be tried now.
# MAIL_WRONG says why.
MAIL_WRONG=''
send_sign_in_mail() {
  local answer
  MAIL_WRONG=''
  answer=$(in_web -e "MILA_EMAIL=$(cfg OWNER_EMAIL)" node -e '
    fetch("http://api-gw:8000/auth/v1/otp", {
      method: "POST",
      headers: {
        apikey: process.env.MILA_SERVICE_KEY,
        authorization: "Bearer " + process.env.MILA_SERVICE_KEY,
        "content-type": "application/json",
      },
      body: JSON.stringify({ email: process.env.MILA_EMAIL, create_user: false }),
      signal: AbortSignal.timeout(40000),
    }).then(async (response) => console.log(response.status, await response.text()));' 2>/dev/null) ||
    answer=''
  case $answer in
    "200 "*) return 0 ;;
    "429 "*) MAIL_WRONG='one was asked for a moment ago, so none was tried now: run sudo mila doctor in a minute' ;;
    "422 "*) MAIL_WRONG="there is no account for $(cfg OWNER_EMAIL): sudo mila staff add $(cfg OWNER_EMAIL) owner" ;;
    "500 "*)
      MAIL_WRONG=$(mail_errors 2m | sed -n 's/.*"error":"\([^"]*\)".*/\1/p' | tail -n 1) || true
      MAIL_WRONG=${MAIL_WRONG:-see sudo mila logs auth}
      return 1
      ;;
    *) MAIL_WRONG='Auth could not be asked: see sudo mila status' ;;
  esac
  return 2
}

# What Auth logged, in the last so long, about email. A line about a text names
# a phone number, not an address.
mail_log() {
  compose logs --since "$1" auth 2>/dev/null | grep -E '"actor_username":"[^"]*@'
}

# The mail among it that could not be sent.
mail_errors() { mail_log "$1" | grep -F '"level":"error"' | grep -F '"status":500'; }

# Says at once whether the sign-in mail goes out with what was just typed.
try_sign_in_mail() {
  local status=0
  [ -n "$(cfg SMTP_HOST)" ] || return 0
  if ! mail_server_answers; then
    check_mail_server
    return 0
  fi
  # Still being typed in, one setting at a time.
  [ -n "$(cfg SMTP_ADMIN_EMAIL)" ] || return 0
  [ -z "$(cfg SMTP_USER)" ] || [ -n "$(cfg SMTP_PASS)" ] || return 0
  send_sign_in_mail || status=$?
  case $status in
    0) say "A sign-in link was just sent to $(cfg OWNER_EMAIL): the mail server took it." ;;
    1) warn "a test sign-in link to $(cfg OWNER_EMAIL) did not go out: $MAIL_WRONG" ;;
    *) say "No test mail: $MAIL_WRONG" ;;
  esac
}

cmd_staff() {
  case ${1:-} in
    add) staff_add "${2:?email}" "${3:?role}" ;;
    link) staff_link "${2:?email}" ;;
    *) die "usage: mila staff add <email> <role> | mila staff link <email>" ;;
  esac
}

TEST_NUMBER='^\+?(9100[0-9]{8})$'
# seed-test takes three; the rest are for whoever else needs one (a store's
# reviewer, say).
MAX_TEST_CODES=5

# Auth reads the list as number:code,number:code.
set_test_codes() {
  local codes=$1 days=$2
  env_set SMS_TEST_OTP "$codes"
  env_set SMS_TEST_OTP_VALID_UNTIL "$(date -u -d "+$days days" +%Y-%m-%dT%H:%M:%SZ)"
  compose up -d --no-deps --wait auth
}

new_code() { printf '%06d' $(($(od -An -N4 -tu4 /dev/urandom) % 1000000)); }

cmd_test_login() {
  local days number entry codes=() code
  case ${1:-} in
    off)
      set_test_codes "" 0
      say "Fixed sign-in codes removed."
      ;;
    add)
      [[ ${2:-} =~ $TEST_NUMBER ]] || die "test numbers are +9100 followed by 8 digits; no person holds one"
      number=${BASH_REMATCH[1]}
      days=${3:-7}
      [[ $days =~ ^[0-9]+$ ]] && [ "$days" -ge 1 ] && [ "$days" -le 60 ] || die "days: 1 to 60"
      for entry in ${CFG[SMS_TEST_OTP]//,/ }; do
        [ "${entry%%:*}" = "$number" ] || codes+=("$entry")
      done
      [ ${#codes[@]} -lt "$MAX_TEST_CODES" ] ||
        die "at most $MAX_TEST_CODES test numbers at once: mila test-login off removes them all"
      code=$(new_code)
      codes+=("$number:$code")
      set_test_codes "$(IFS=,; echo "${codes[*]}")" "$days"
      say "+$number signs in with code $code. Every fixed code now lasts $days day(s)."
      ;;
    *) die "usage: mila test-login add <+9100number> [days] | mila test-login off" ;;
  esac
}

# Accounts on +9100 numbers, which no person holds, and whatever else the
# database marks as a test member.
test_member_ids() {
  local query="select id from auth.users where ltrim(phone, '+') like '9100%'"
  if has_column profiles is_test; then
    query+=" union select id from public.profiles where is_test"
  fi
  sql_value "$query"
}

unmarked_test_members() {
  sql_value "select count(*) from public.profiles p join auth.users u on u.id = p.id
    where ltrim(u.phone, '+') like '9100%' and not p.is_test"
}

cmd_seed_test() {
  local city=blr count=8 first made codes=() phone code line entry days=30
  while [ $# -gt 0 ]; do
    case $1 in
      --city)
        city=${2:?}
        shift
        ;;
      --count)
        count=${2:?}
        shift
        ;;
      *) die "usage: mila seed-test [--city blr] [--count 8]" ;;
    esac
    shift
  done
  [[ $city =~ ^[a-z]+$ ]] || die "a city code, like blr"
  [[ $count =~ ^[0-9]+$ ]] && [ "$count" -ge 1 ] && [ "$count" -le 100 ] || die "--count: 1 to 100"
  # Without this mark the database would introduce test members to real people.
  if ! has_column profiles is_test && ! internal_mode; then
    die "this release can't keep test members apart from real ones (no profiles.is_test column); nothing was added"
  fi
  first=$(sql_value "select coalesce(max(substr(ltrim(phone, '+'), 5)::bigint), 0) + 1
    from auth.users where ltrim(phone, '+') like '9100%'")
  say "Adding $count test members in $city"
  # shellcheck disable=SC2016  # the key is expanded inside the container
  made=$(in_web -e SEED_API_URL=http://api-gw:8000 -e "SEED_CITY=$city" -e "SEED_COUNT=$count" \
    -e "SEED_FIRST=$first" sh -c 'SEED_SERVICE_KEY=$MILA_SERVICE_KEY exec node --input-type=module -' \
    <"$MILA_DEPLOY/seed-test/members.mjs") || die "seeding stopped; mila purge-test removes what was added"
  while read -r line; do
    phone=$(sed -n 's/.*"phone":"+\([0-9]*\)".*/\1/p' <<<"$line")
    [ -n "$phone" ] || continue
    code=$(new_code)
    codes+=("$phone:$code")
    say "  +$phone  code $code"
    [ ${#codes[@]} -lt 3 ] || break
  done <<<"$(tr '}' '\n' <<<"$made")"
  if has_column profiles is_test && [ "$(unmarked_test_members)" != 0 ]; then
    die "the database did not mark them as test members: run mila purge-test now"
  fi
  # Codes added by hand stay, as far as there is room.
  for entry in ${CFG[SMS_TEST_OTP]//,/ }; do
    [ ${#codes[@]} -lt "$MAX_TEST_CODES" ] || break
    [[ " ${codes[*]} " == *" ${entry%%:*}:"* ]] || codes+=("$entry")
  done
  set_test_codes "$(IFS=,; echo "${codes[*]}")" "$days"
  say "The numbers above sign in with those codes for $days days. Remove everything: mila purge-test"
}

cmd_purge_test() {
  local ids count left list
  # shellcheck disable=SC2034  # read by confirm()
  if [ "${1:-}" = --yes ]; then ASSUME_YES=1; fi
  ids=$(test_member_ids)
  if [ -z "$ids" ]; then
    say "There are no test members."
  else
    count=$(wc -l <<<"$ids")
    confirm "Delete $count test member(s), their files, introductions and dates?" || die "stopped"
    list="'$(tr '\n' ' ' <<<"$ids" | sed "s/ *$//; s/ /','/g")'"
    # Files first, through Storage, so they leave the disk too.
    sql_value "select bucket_id || ' ' || name from storage.objects where split_part(name, '/', 1) in ($list)" |
      in_web -e SEED_API_URL=http://api-gw:8000 node -e '
        const { createClient } = require("@supabase/supabase-js");
        const db = createClient(process.env.SEED_API_URL, process.env.MILA_SERVICE_KEY);
        const buckets = {};
        require("fs").readFileSync(0, "utf8").split("\n").filter(Boolean).forEach((line) => {
          const [bucket, name] = line.split(" ");
          (buckets[bucket] ||= []).push(name);
        });
        (async () => {
          for (const [bucket, names] of Object.entries(buckets)) {
            for (let i = 0; i < names.length; i += 100) {
              const { error } = await db.storage.from(bucket).remove(names.slice(i, i + 100));
              if (error) { console.error(error.message); process.exit(1); }
            }
          }
        })();' || die "could not delete the files; nothing else was removed"
    db_psql -q -1 -f - >/dev/null <<SQL
delete from public.waitlist where phone_e164 like '+9100%';
delete from auth.users where id in ($list);
SQL
    left=$(test_member_ids | grep -c . || true)
    [ "$left" = 0 ] || die "$left test member(s) are still there"
    say "Deleted $count test member(s)."
  fi
  if [ -n "$(cfg SMS_TEST_OTP)" ]; then set_test_codes "" 0; fi
}

# One value for KEY, from the terminal (hidden if it is a secret) or standard
# input, into CLEANED. A value that can't be used is turned down at once.
read_setting() {
  local key=$1 value='' quiet=()
  if is_secret "$key"; then quiet=(-s); fi
  while :; do
    if [ -t 0 ] && [ "$key" = FCM_SERVICE_ACCOUNT ]; then
      read -r -p "Full path of the service account .json file (empty to clear): " value || die "nothing was changed"
    elif [ -t 0 ]; then
      read -r "${quiet[@]}" -p "$key (empty to clear): " value || die "nothing was changed"
      [ ${#quiet[@]} = 0 ] || echo
    else
      IFS= read -r value || true
    fi
    CLEANED=$value
    if [ "$key" = FCM_SERVICE_ACCOUNT ]; then
      [ -n "$value" ] || return 0
      if CLEANED=$(service_account_value "$value"); then return 0; fi
      WRONG=$(service_account_refusal "$value")
    elif clean_setting "$key" "$value" && check_place "$key" "$CLEANED"; then
      return 0
    fi
    [ -t 0 ] || die "$key was not changed: $WRONG"
    say "$WRONG (Ctrl-C leaves $key as it was)"
  done
}

# Puts a changed setting to work. A command of its own (mila config-apply), so
# that it stops at its first failure and `config set` can put the old value back.
cmd_config_apply() {
  # Some settings are compiled into an image.
  case $1 in
    APP_SENTRY_DSN) compose build caddy ;;
    LEGAL_* | GRIEVANCE_* | PRIVACY_EMAIL | SUPPORT_EMAIL)
      if publishes_legal_texts; then compose build web; fi
      ;;
  esac
  compose_up
  apply_app_config
  # Everything runs again, so the health check watches it again.
  rm -f "$MILA_DATA/state/stopped"
}

run_config_apply() { "$MILA_DEPLOY/mila" config-apply "$1"; }

# Says, before anything is saved, that KEY=VALUE makes every member agree to the
# privacy notice again, and does not save it without a yes.
before_asking_again() {
  local key=$1 value=$2 now later
  now=$(notice_version)
  later=$(CFG["$key"]=$value && notice_version_with_these_settings) || later=''
  if [ -z "$now" ] || [ -z "$later" ]; then
    warn "the database could not be asked: if this makes the privacy notice say more, every member is asked to agree to it again"
    return 0
  fi
  [ "$later" != "$now" ] || return 0
  warn "with this $key the privacy notice says more than it did: every member who has agreed is asked to agree again the next time they open the app, and gets no new introductions until they do. Nothing is sent to tell them, their safety screens stay open, and setting $key back does not undo it."
  confirm "Save it?" || die "$key was not changed"
}

# Changes one answer or vendor key without a secret showing on screen or in the
# shell history, then restarts what uses it.
cmd_config() {
  local key value old settable
  { [ "${1:-}" = set ] && [ -n "${2:-}" ]; } || die "usage: mila config set <KEY> [--yes]"
  key=$2
  # shellcheck disable=SC2034  # read by confirm()
  if [ "${3:-}" = --yes ]; then ASSUME_YES=1; fi
  settable=$(typed_settings)
  grep -qx -- "$key" <<<"$settable" || die "'$key' can't be set this way (see deploy/env.example)"
  case $key in
    MILA_DOMAIN | MILA_API_DOMAIN | MILA_MODE) die "edit $MILA_ENV_FILE, then run: sudo mila setup" ;;
    SMS_TEST_OTP*) die "use: mila test-login" ;;
  esac
  read_setting "$key"
  value=$CLEANED
  if [ -z "$value" ]; then
    case $key in
      OWNER_EMAIL) die "OWNER_EMAIL can't be empty; nothing was changed" ;;
      TUNNEL_TOKEN) [ "$(cfg MILA_MODE)" != tunnel ] || die "the tunnel needs its token; nothing was changed" ;;
      # Clearing one of these goes back to what a new install has.
      SMS_PROVIDER | MSG91_OTP_VAR | PHOTO_MODERATION | AWS_REGION | SMTP_PORT | SMTP_SENDER_NAME)
        value=$(default_setting "$key")
        ;;
    esac
  fi
  if publishes_legal_texts && [ -z "$value" ] && [ "$(cfg LEGAL_BLANKS)" != allow ] &&
    [[ " ${LEGAL_SETTINGS[*]} " == *" $key "* ]]; then
    die "the legal pages need $key"
  fi
  if [ "$key" = LEGAL_BLANKS ]; then
    if [ -n "$value" ]; then
      warn "THE LEGAL PAGES MAY NOW SHOW BLANKS: private testing only, never for real people"
    else
      [ -z "$(legal_missing)" ] || die "fill these first: $(legal_missing)"
    fi
  fi
  before_asking_again "$key" "$value"
  old=$(cfg "$key")
  env_set "$key" "$value"
  case $key in BACKUP_LOCAL | BACKUP_OFFSITE) forget_repository "$value" ;; esac
  export_derived
  if ! run_config_apply "$key"; then
    env_set "$key" "$old"
    export_derived
    warn "it did not start with the new value: putting the old one back"
    run_config_apply "$key" ||
      die "$key is back to what it was, but Mila still does not start: run sudo mila doctor"
    die "$key was NOT changed: Mila did not start with the new value. Check it and try again; sudo mila logs shows why."
  fi
  if [ -z "$value" ]; then clear_database_setting "$key"; fi
  case $key in
    SMTP_*) try_sign_in_mail ;;
  esac
  if [ -z "$value" ]; then
    say "$key cleared. Check with: mila doctor"
  elif is_secret "$key" || [ "$key" = FCM_SERVICE_ACCOUNT ]; then
    say "$key saved. Check with: mila doctor"
  else
    say "$key saved as '$value'. Check with: mila doctor"
  fi
}
