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

valid_email() { [[ $1 =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]]; }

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

cmd_staff() {
  case ${1:-} in
    add) staff_add "${2:?email}" "${3:?role}" ;;
    link) staff_link "${2:?email}" ;;
    *) die "usage: mila staff add <email> <role> | mila staff link <email>" ;;
  esac
}

TEST_NUMBER='^\+?(9100[0-9]{8})$'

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
      [ ${#codes[@]} -lt 3 ] || die "at most three test numbers: mila test-login off"
      code=$(new_code)
      codes+=("$number:$code")
      set_test_codes "$(IFS=,; echo "${codes[*]}")" "$days"
      say "+$number signs in with code $code for $days day(s)."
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
  local city=blr count=8 first made codes=() phone code line days=30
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

# Changes one answer or vendor key without it showing on screen or in the shell
# history, then restarts what uses it.
cmd_config() {
  local key value settable
  { [ "${1:-}" = set ] && [ -n "${2:-}" ]; } || die "usage: mila config set <KEY>"
  key=$2
  settable=$(sed -n '/^# -- Your answers/,/^# -- Generated/s/^\([A-Z0-9_]*\)=.*/\1/p' "$MILA_DEPLOY/env.example")
  grep -qx -- "$key" <<<"$settable" || die "'$key' can't be set this way (see deploy/env.example)"
  case $key in
    MILA_DOMAIN | MILA_API_DOMAIN | MILA_MODE) die "edit $MILA_ENV_FILE, then run: sudo mila setup" ;;
    SMS_TEST_OTP*) die "use: mila test-login" ;;
  esac
  if [ -t 0 ] && [ "$key" = FCM_SERVICE_ACCOUNT ]; then
    read -r -p "Full path of the service account .json file (empty to clear): " value
  elif [ -t 0 ]; then
    read -r -s -p "$key (empty to clear): " value
    echo
  else
    IFS= read -r value || true
  fi
  if [ "$key" = FCM_SERVICE_ACCOUNT ] && [ -n "$value" ]; then
    value=$(service_account_value "$value") ||
      die "that is not a Firebase service account (give the full path of the .json file)"
  fi
  if publishes_legal_texts && [ -z "$value" ] && [ "$(cfg LEGAL_BLANKS)" != allow ] &&
    [[ " ${LEGAL_SETTINGS[*]} " == *" $key "* ]]; then
    die "the legal pages need $key"
  fi
  if [ "$key" = LEGAL_BLANKS ]; then
    case $value in
      allow) warn "THE LEGAL PAGES MAY NOW SHOW BLANKS: private testing only, never for real people" ;;
      '') [ -z "$(legal_missing)" ] || die "fill these first: $(legal_missing)" ;;
      *) die "LEGAL_BLANKS is 'allow' or empty" ;;
    esac
  fi
  env_set "$key" "$value"
  export_derived
  # Some settings are compiled into an image.
  case $key in
    APP_SENTRY_DSN) compose build caddy ;;
    LEGAL_* | GRIEVANCE_* | PRIVACY_EMAIL | SUPPORT_EMAIL)
      if publishes_legal_texts; then compose build web; fi
      ;;
  esac
  compose_up
  apply_app_config
  say "$key saved. Check with: mila doctor"
}
