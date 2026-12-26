# shellcheck shell=bash
# Migrations, reference data and the settings the database needs from the host.

db_psql() {
  local id
  id=$(container_of db)
  [ -n "$id" ] || die "the database is not running (run: mila up)"
  docker exec -i "$id" psql -U postgres -h 127.0.0.1 -d postgres -v ON_ERROR_STOP=1 "$@"
}

sql_value() { db_psql -At -c "$1"; }

has_column() {
  [ "$(sql_value "select count(*) from information_schema.columns
    where table_schema = 'public' and table_name = '$1' and column_name = '$2'")" != 0 ]
}

has_relation() { [ "$(sql_value "select to_regclass('$1') is not null")" = t ]; }

migration_files() { find "$MILA_REPO/supabase/migrations" -maxdepth 1 -name '*.sql' | LC_ALL=C sort; }

# Prints "version checksum" for what has been applied.
applied_migrations() {
  has_relation supabase_migrations.schema_migrations || return 0
  if has_column_in supabase_migrations schema_migrations checksum; then
    sql_value "select version || ' ' || coalesce(checksum, '-') from supabase_migrations.schema_migrations"
  else
    sql_value "select version || ' -' from supabase_migrations.schema_migrations"
  fi
}

has_column_in() {
  [ "$(sql_value "select count(*) from information_schema.columns
    where table_schema = '$1' and table_name = '$2' and column_name = '$3'")" != 0 ]
}

# Sets PENDING (files not applied) and CHANGED (applied, then edited).
compare_migrations() {
  local version sum file base
  declare -A applied=()
  while read -r version sum; do
    [ -n "$version" ] && applied[$version]=$sum
  done <<<"$(applied_migrations)"
  PENDING=() CHANGED=()
  while IFS= read -r file; do
    base=$(basename "$file" .sql)
    version=${base%%_*}
    sum=${applied[$version]-}
    if [ -z "$sum" ]; then
      PENDING+=("$file")
    elif [ "$sum" != - ] && [ "$sum" != "$(sha256sum "$file" | cut -d' ' -f1)" ]; then
      CHANGED+=("$base")
    fi
  done <<<"$(migration_files)"
}

apply_migrations() {
  local file base version name sum
  # The table the Supabase CLI keeps, plus a checksum.
  db_psql -q >/dev/null <<'SQL'
set client_min_messages = warning;
create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations
  (version text primary key, statements text[], name text);
alter table supabase_migrations.schema_migrations add column if not exists checksum text;
SQL
  compare_migrations
  [ ${#CHANGED[@]} -eq 0 ] ||
    die "applied migrations have changed since: ${CHANGED[*]}. Never edit an applied migration."
  for file in "${PENDING[@]}"; do
    base=$(basename "$file" .sql)
    version=${base%%_*}
    name=${base#*_}
    sum=$(sha256sum "$file" | cut -d' ' -f1)
    say "  applying $base"
    # One transaction per file, record included.
    {
      cat "$file"
      printf "\n;\ninsert into supabase_migrations.schema_migrations (version, name, checksum)\n"
      printf "values ('%s', '%s', '%s');\n" "$version" "$name" "$sum"
    } | db_psql -q -1 -f - >/dev/null
  done
  say "  ${#PENDING[@]} migration(s) applied"
}

apply_seed() {
  say "  reference data"
  db_psql -q -1 -f - <"$MILA_REPO/supabase/seed/seed.sql" >/dev/null
}

apply_engine_role() {
  if [ "$(sql_value "select count(*) from pg_roles where rolname = 'mila_engine'")" = 1 ]; then
    db_psql -q -v "password=$(cfg ENGINE_DB_PASSWORD)" -f - <<'SQL'
alter role mila_engine with login password :'password';
SQL
    env_set ENGINE_DB_USER mila_engine
  elif internal_mode; then
    warn "no mila_engine role yet: this test install runs the engine as postgres"
    env_set ENGINE_DB_USER postgres
    env_set ENGINE_DB_PASSWORD "$(cfg POSTGRES_PASSWORD)"
  else
    warn "no mila_engine role in the database: the engine can't connect until a migration adds it"
  fi
}

# Secrets the database's scheduled jobs use to call the functions.
apply_vault() {
  db_psql -q -v "url=http://api-gw:8000" -v "secret=$(cfg CRON_SECRET)" -f - >/dev/null <<'SQL'
select vault.create_secret(:'url', 'project_url')
where not exists (select 1 from vault.secrets where name = 'project_url');
select vault.update_secret(id, :'url') from vault.secrets where name = 'project_url';
select vault.create_secret(:'secret', 'cron_secret')
where not exists (select 1 from vault.secrets where name = 'cron_secret');
select vault.update_secret(id, :'secret') from vault.secrets where name = 'cron_secret';
SQL
}

# true when every one of the settings named is filled in.
all_filled() {
  local key
  for key; do
    [ -n "$(cfg "$key")" ] || { printf false; return 0; }
  done
  printf true
}

# The outside services this install is set up to use, as JSON. The notice members
# agree to names them, so a new one asks every member to agree again.
host_services() {
  local sms='' tunnel=false reports=false offsite=false rekognition=false
  case $(cfg SMS_PROVIDER) in
    twilio) [ -z "$(cfg TWILIO_ACCOUNT_SID)" ] || sms=Twilio ;;
    *) [ -z "$(cfg MSG91_AUTH_KEY)" ] || sms=MSG91 ;;
  esac
  if [ "$(cfg MILA_MODE)" = tunnel ]; then tunnel=true; fi
  if [ -n "$(cfg SENTRY_DSN)$(cfg APP_SENTRY_DSN)" ]; then reports=true; fi
  if [[ $(cfg BACKUP_OFFSITE) == s3:* ]]; then offsite=true; fi
  if [ "$(cfg PHOTO_MODERATION)" = rekognition ]; then rekognition=true; fi
  printf '{"sms": "%s", "tunnel": %s, "written_answers": %s, "intro_notes": %s, "chat_model": %s' \
    "$sms" "$tunnel" "$(all_filled OPENAI_API_KEY)" \
    "$(all_filled ANTHROPIC_API_KEY NOTE_MODEL)" "$(all_filled ANTHROPIC_API_KEY CHAT_SCREEN_MODEL)"
  printf ', "push": %s, "email": %s, "error_reports": %s, "offsite_backup": %s, "photo_rekognition": %s}' \
    "$(all_filled FCM_SERVICE_ACCOUNT)" "$(all_filled RESEND_API_KEY)" "$reports" "$offsite" \
    "$rekognition"
}

notice_version() {
  sql_value "select value #>> '{}' from public.app_config where key = 'consent_notice_version'" \
    </dev/null 2>/dev/null || true
}

# psql's arguments for app_config_sql, from the settings as they are now.
app_config_args() {
  local mfa=true check
  if internal_mode; then mfa=false; fi
  # The apps read the database's answer, and the functions the settings file's
  # if it names a provider, else the database's. Writing a named one into the
  # database keeps the two from disagreeing; empty leaves the database's choice.
  check=$(cfg VERIFICATION_PROVIDER)
  APP_CONFIG_ARGS=(-v "site=$(cfg SITE_URL)" -v "api=$(cfg SUPABASE_PUBLIC_URL)"
    -v "check=$check" -v "mfa=$mfa" -v "support=$(cfg SUPPORT_EMAIL)"
    -v "privacy_name=$(cfg PRIVACY_NAME)" -v "privacy_email=$(cfg PRIVACY_EMAIL)"
    -v "grievance_name=$(cfg GRIEVANCE_NAME)" -v "grievance_email=$(cfg GRIEVANCE_EMAIL)"
    -v "seller=$(cfg LEGAL_ENTITY_NAME)" -v "seller_address=$(cfg LEGAL_ENTITY_ADDRESS)"
    -v "hosting=$(cfg LEGAL_HOSTING)" -v "identity=$(cfg LEGAL_IDENTITY_PROVIDER)"
    -v "photo=$(cfg LEGAL_PHOTO_PROVIDER)" -v "services=$(host_services)")
}

app_config_sql() {
  cat <<'SQL'
-- What the host decides. Everything the owner changes later is only inserted.
insert into public.app_config (key, value, is_public)
select v.key, v.value, v.is_public
from (values
  ('site_url', to_jsonb(:'site'::text), true),
  -- Links to public files (café photos) are built from this.
  ('api_url', to_jsonb(:'api'::text), false),
  ('staff_mfa_required', to_jsonb(:'mfa'::boolean), false),
  ('verification_mode', case when :'check' <> '' then to_jsonb(:'check'::text) end, true),
  ('support_email', case when :'support' <> '' then to_jsonb(:'support'::text) end, true),
  ('privacy_contact', case when :'privacy_email' <> '' then
     jsonb_build_object('name', :'privacy_name', 'email', :'privacy_email') end, true),
  ('grievance_officer', case when :'grievance_email' <> '' then
     jsonb_build_object('name', :'grievance_name', 'email', :'grievance_email') end, true),
  -- Who a receipt says was paid: the business the legal pages name.
  ('legal_entity_name', case when :'seller' <> '' then to_jsonb(:'seller'::text) end, false),
  ('legal_entity_address',
     case when :'seller_address' <> '' then to_jsonb(:'seller_address'::text) end, false),
  -- What the notice names, empty included: the settings file is what is true.
  ('legal_hosting', to_jsonb(:'hosting'::text), false),
  ('legal_identity_provider', to_jsonb(:'identity'::text), false),
  ('legal_photo_provider', to_jsonb(:'photo'::text), false),
  ('host_services', :'services'::jsonb, false)
) v(key, value, is_public)
where v.value is not null
on conflict (key) do update set value = excluded.value, is_public = excluded.is_public;

insert into public.app_config (key, value, is_public) values
  ('payments_enabled', 'false', true),
  ('verification_mode', '"manual"', true),
  ('maintenance', 'false', true)
on conflict (key) do nothing;
SQL
}

# The notice version members would be asked for, were the settings as they are
# now put into the database: they are written and then taken back, so that the
# database's own rule answers. Fails when it can't be asked.
notice_version_with_these_settings() {
  [ -n "$(container_of db </dev/null 2>/dev/null)" ] || return 1
  app_config_args
  {
    echo 'begin;'
    app_config_sql
    echo "select value #>> '{}' from public.app_config where key = 'consent_notice_version';"
    echo 'rollback;'
  } | db_psql -qAt "${APP_CONFIG_ARGS[@]}" -f - 2>/dev/null
}

apply_app_config() {
  local notice
  notice=$(notice_version)
  app_config_args
  app_config_sql | db_psql -q "${APP_CONFIG_ARGS[@]}" -f - >/dev/null
  apply_sms_templates
  if [ "$(notice_version)" != "$notice" ]; then
    say "The privacy notice now says more than it did: every member is asked to agree to it again."
  fi
}

# Template ids from the settings, where the database's sender looks for them. An
# empty setting leaves what is there (clear_database_setting removes it).
apply_sms_templates() {
  local kind id
  has_relation public.notification_templates || return 0
  for kind in $SMS_KINDS; do
    id=$(cfg "SMS_TEMPLATE_${kind^^}")
    [ -n "$id" ] || continue
    db_psql -q -v "id=$id" -v "kind=$kind" -f - >/dev/null <<'SQL'
update public.notification_templates set dlt_template_id = :'id'
where channel = 'sms' and kind = :'kind';
SQL
  done
}

# What `mila` wrote into the database for a setting that has been cleared. An
# empty setting otherwise leaves what staff set, so this is for `config set` only.
clear_database_setting() {
  local key=$1 kind
  case $key in
    SMS_TEMPLATE_*)
      kind=${key#SMS_TEMPLATE_}
      db_psql -q -v "kind=${kind,,}" -f - >/dev/null <<'SQL'
update public.notification_templates set dlt_template_id = null
where channel = 'sms' and kind = :'kind';
SQL
      ;;
    SUPPORT_EMAIL) set_app_config support_email '""' ;;
    PRIVACY_EMAIL) set_app_config privacy_contact '{"name": "", "email": ""}' ;;
    GRIEVANCE_EMAIL) set_app_config grievance_officer '{"name": "", "email": ""}' ;;
    VERIFICATION_PROVIDER) set_app_config verification_mode '"manual"' ;;
    LEGAL_ENTITY_NAME) set_app_config legal_entity_name '""' ;;
    LEGAL_ENTITY_ADDRESS) set_app_config legal_entity_address '""' ;;
  esac
}

set_app_config() {
  db_psql -q -v "key=$1" -v "value=$2" -f - >/dev/null <<'SQL'
update public.app_config set value = :'value'::jsonb where key = :'key';
SQL
}

# Auth gets the sign-up hook only once the function exists, or every sign-up fails.
apply_auth_hook() {
  local found=false
  if [ "$(sql_value "select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname = 'hook_before_user_created'")" != 0 ]; then
    found=true
  fi
  if [ "$found" != "$(cfg HOOK_BEFORE_USER_CREATED)" ]; then
    env_set HOOK_BEFORE_USER_CREATED "$found"
    compose up -d --no-deps --wait auth
  fi
}

# Realtime may report healthy a moment before its tables are there.
wait_for_live_tables() {
  local i
  for ((i = 0; i < 60; i++)); do
    [ "$(sql_value "select to_regclass('realtime.messages') is not null
      and to_regprocedure('realtime.send(jsonb,text,text,boolean)') is not null")" != t ] || return 0
    sleep 2
  done
  die "the live-update service has not made its tables: see sudo mila logs realtime"
}

apply_database() {
  # Auth, Storage and Realtime create their own tables first; ours refer to them.
  compose_up db rest auth storage realtime
  wait_for_live_tables
  apply_migrations
  apply_seed
  apply_engine_role
  apply_vault
  apply_app_config
  apply_auth_hook
  sql_value "select pg_notify('pgrst', 'reload schema')" >/dev/null
}

# The kinds of text message with no template id yet, which are not sent.
sms_templates_missing() {
  [ -n "$(container_of db)" ] || return 0
  sql_value "select string_agg(upper(kind), ', ' order by kind) from public.notification_templates
    where channel = 'sms' and coalesce(dlt_template_id, '') = ''" 2>/dev/null || true
}

cmd_migrate() { apply_database; }
