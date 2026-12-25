#!/usr/bin/env bash
# What `mila` does with what a person types, and with what goes wrong on the day:
# the real functions, with Docker and the database stood in for. Needs only bash.
#   deploy/test/settings.sh
# shellcheck disable=SC2329,SC2030,SC2031,SC2034,SC2317,SC1112,SC2088  # stand-ins, each case in a subshell, a ~ as typed
set -euo pipefail

MILA_DEPLOY=$(cd "$(dirname "$0")/.." && pwd)
MILA_REPO=$(dirname "$MILA_DEPLOY")
export MILA_DEPLOY MILA_REPO
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0
for part in common settings setup database stack backup health admin logs; do
  # shellcheck source=/dev/null
  . "$MILA_DEPLOY/lib/$part.sh"
done

# A settings file as setup makes it, with data in the work folder.
fresh() {
  MILA_ENV_FILE="$work/env"
  cp "$MILA_DEPLOY/env.example" "$MILA_ENV_FILE"
  CFG=()
  read_env_file "$MILA_ENV_FILE"
  MILA_DATA="$work/data"
  CFG[MILA_DATA]=$MILA_DATA
  rm -rf "$MILA_DATA"
  mkdir -p "$MILA_DATA/state"
  # Questions are answered from standard input.
  ASK_NOTHING=''
  can_ask() { [ -z "$ASK_NOTHING" ]; }
  check_mail_server() { :; }
  # No containers, unless a case puts some there.
  log_containers() { :; }
}

saved() { (CFG=() && read_env_file "$MILA_ENV_FILE" && cfg "$1"); }

# run <what> <case>: the case passes if it says nothing went wrong.
run() {
  if ("$2") >"$work/out" 2>&1; then
    printf 'ok    %s\n' "$1"
  else
    printf 'FAIL  %s\n' "$1"
    sed 's/^/      /' "$work/out"
    failed=1
  fi
}

is() {
  [ "$1" = "$2" ] || {
    echo "got '$1', expected '$2'"
    exit 1
  }
}

holds() {
  [[ $1 == *"$2"* ]] || {
    echo "'$2' is not in: $1"
    exit 1
  }
}

cleaned() {
  clean_setting "$1" "$2" || {
    echo "$1 '$2' was refused: $WRONG"
    exit 1
  }
  is "$CLEANED" "$3"
}

refused() {
  if clean_setting "$1" "$2"; then
    echo "$1 '$2' was accepted as '$CLEANED'"
    exit 1
  fi
  [ -n "$WRONG" ] || exit 1
}

values_are_checked() {
  fresh
  cleaned MILA_DOMAIN 'https://Mila.Inst.Test/' mila.inst.test
  refused MILA_DOMAIN 'mila inst'
  cleaned MILA_MODE Tunnel tunnel
  refused MILA_MODE tunel
  refused MILA_MODE internal
  refused OWNER_EMAIL owner@inst12
  cleaned ONCALL_PHONES '9812000001, +91 98120 00002,09812000003' +919812000001,+919812000002,+919812000003
  refused ONCALL_PHONES 98120
  refused ONCALL_PHONES +9112345
  refused SMTP_PORT 58O
  refused SMTP_PORT 70000
  cleaned SMTP_PORT ' 587 ' 587
  refused SMTP_HOST smtp.gmail.com:587
  cleaned TUNNEL_TOKEN 'sudo cloudflared service install eyJhIjoiMDEyMzQ1Njc4OWFiY2RlZiJ9' eyJhIjoiMDEyMzQ1Njc4OWFiY2RlZiJ9
  refused TUNNEL_TOKEN my-token
  cleaned LEGAL_ENTITY_NAME "D'Souza Dating" 'D’Souza Dating'
  refused BACKUP_OFFSITE backups
  refused RESEND_API_KEY abc
  cleaned SUPPORT_EMAIL '' ''
}

# Doctor checks saved values with the same rules, so what setup and the tests
# write must pass them unchanged.
own_values_pass() {
  fresh
  CFG[MILA_MODE]=internal
  local file key value
  for file in "$MILA_DEPLOY/env.example" "$MILA_DEPLOY/test/answers.example"; do
    while IFS= read -r line; do
      [[ $line =~ ^([A-Z][A-Z0-9_]*)=\'(.*)\'$ ]] || continue
      key=${BASH_REMATCH[1]} value=${BASH_REMATCH[2]}
      cleaned "$key" "$value" "$value"
    done <"$file"
  done
}

a_bad_answer_is_asked_again() {
  fresh
  ask OWNER_EMAIL 'Your email' '' required >"$work/said" <<<$'owner@inst12\n\nowner@example.in'
  is "$(saved OWNER_EMAIL)" owner@example.in
  holds "$(cat "$work/said")" "type an email address"
  holds "$(cat "$work/said")" "This one is needed"
}

a_bad_saved_answer_is_asked_again() {
  fresh
  env_set OWNER_EMAIL owner@inst12
  env_set MILA_MODE Tunnel
  ask MILA_MODE 'How' tunnel required </dev/null
  is "$(saved MILA_MODE)" tunnel
  ask OWNER_EMAIL 'Your email' '' required >"$work/said" <<<'owner@example.in'
  is "$(saved OWNER_EMAIL)" owner@example.in
  holds "$(cat "$work/said")" "can't be used"
  # With nobody to ask, the setting is named.
  env_set OWNER_EMAIL owner@inst12
  ASK_NOTHING=1
  local said
  said=$( (ask OWNER_EMAIL 'Your email') 2>&1) && exit 1
  holds "$said" OWNER_EMAIL
}

a_skipped_question_stays_skipped() {
  fresh
  ask ALERT_WEBHOOK_URL 'Webhook' <<<''
  ask ALERT_WEBHOOK_URL 'Webhook' <<<'https://hooks.example/x'
  is "$(saved ALERT_WEBHOOK_URL)" ''
  holds "$(saved SETUP_SKIPPED)" ALERT_WEBHOOK_URL
}

mail_is_asked_for() {
  fresh
  ask_mail >/dev/null <<<$'smtp.example.in\n58O\n2525\nme@example.in\napp password\nmila@example.in'
  is "$(saved SMTP_HOST) $(saved SMTP_PORT) $(saved SMTP_ADMIN_EMAIL)" 'smtp.example.in 2525 mila@example.in'
  is "$(saved SMTP_PASS)" 'app password'
}

config_set_keeps_the_old_value_if_mila_would_not_start() {
  fresh
  run_config_apply() {
    echo "apply $(saved SMTP_PORT)" >>"$work/applied"
    [ "$(saved SMTP_PORT)" != 2525 ]
  }
  : >"$work/applied"
  local said
  said=$( (cmd_config set SMTP_PORT <<<'58O') 2>&1) && exit 1
  holds "$said" "was not changed"
  is "$(cat "$work/applied")" ''
  said=$( (cmd_config set SMTP_PORT <<<'2525') 2>&1) && exit 1
  holds "$said" "NOT changed"
  is "$(saved SMTP_PORT)" 587
  is "$(cat "$work/applied")" $'apply 2525\napply 587'
}

config_set_clears_what_the_database_holds() {
  fresh
  run_config_apply() { :; }
  db_psql() {
    echo "$*" >>"$work/sql"
    cat >>"$work/sql"
  }
  : >"$work/sql"
  cmd_config set SMS_TEMPLATE_INTRO_WAITING <<<''
  holds "$(cat "$work/sql")" 'kind=intro_waiting'
  holds "$(cat "$work/sql")" 'set dlt_template_id = null'
  # And a cleared port is the usual one, not none.
  cmd_config set SMTP_PORT <<<''
  is "$(saved SMTP_PORT)" 587
}

a_missing_backup_disk_is_not_replaced() {
  fresh
  CFG[MILA_MODE]=internal
  CFG[BACKUP_OFFSITE]="$work/disk/copies"
  run_restic() {
    case $2 in
      init) : >"$1/config" ;;
      *) [ -f "$1/config" ] ;;
    esac
  }
  rm -rf "$work/disk"
  # Not mounted yet: nothing is made in its place.
  ! prepare_repository "$work/disk/copies" BACKUP_OFFSITE || exit 1
  [ ! -e "$work/disk" ] || exit 1
  mkdir -p "$work/disk/copies"
  prepare_repository "$work/disk/copies" BACKUP_OFFSITE
  # Unplugged, its mount point left empty.
  rm -rf "$work/disk" && mkdir -p "$work/disk/copies"
  local said
  said=$(prepare_repository "$work/disk/copies" BACKUP_OFFSITE 2>&1) && exit 1
  holds "$said" mounted
  [ ! -e "$work/disk/copies/config" ] || exit 1
  # Naming it again says to start new ones.
  forget_repository "$work/disk/copies"
  prepare_repository "$work/disk/copies" BACKUP_OFFSITE
}

# Docker, the database and restic stood in for, up to the backup at the end.
a_restore_can_back_up_what_it_restored() {
  fresh
  CFG[MILA_MODE]=internal
  CFG[BACKUP_LOCAL]="$work/restored"
  mkdir -p "$work/restored" "$work/child"
  : >"$work/restored/config"
  id() { echo 0; }
  fetch_snapshot() { mkdir -p "$3/mila/meta" && : >"$3/mila/meta/manifest"; }
  make_directories() { mkdir -p "$MILA_DATA/state"; }
  local stub
  for stub in compose lay_out_snapshot row_counts confirm apply_database replay_erasure_list start_stack \
    restore_logs; do
    eval "$stub() { :; }"
  done
  # The backup as a command of its own: it needs the lock for itself.
  printf '#!/bin/sh\nflock -n "%s" true && : >"%s"\n' "$MILA_DATA/state/backup.lock" "$work/child/done" \
    >"$work/child/mila"
  chmod +x "$work/child/mila"
  MILA_DEPLOY="$work/child"
  rm -f "$work/child/done"
  cmd_restore
  [ -f "$work/child/done" ]
}

restic_makes_no_folder() {
  fresh
  docker() { : >"$work/docker-ran"; }
  rm -f "$work/docker-ran"
  ! run_restic "$work/nowhere" cat config || exit 1
  [ ! -e "$work/nowhere" ] && [ ! -e "$work/docker-ran" ]
}

a_folder_on_the_same_disk_is_not_off_site() {
  fresh
  CFG[MILA_MODE]=tunnel
  mkdir -p "$work/here"
  ! check_place BACKUP_OFFSITE "$work/here" || exit 1
  holds "$WRONG" "own disk"
  ! check_place BACKUP_OFFSITE "$work/nowhere" || exit 1
  check_place BACKUP_OFFSITE s3:https://example.in/bucket
}

doctor_names_a_missing_certificate() {
  fresh
  CFG[MILA_API_DOMAIN]=api.mila.example.in
  proxy_status() { return 60; }
  ! proxy_serves api.mila.example.in || exit 1
  holds "$PROXY_WRONG" "no certificate for api.mila.example.in"
  holds "$PROXY_WRONG" "DNS"
}

doctor_checks_saved_values() {
  fresh
  env_set ONCALL_PHONES 9812000001
  env_set SMTP_PORT 58O
  local said
  said=$(doctor_settings)
  holds "$said" "FAIL  ONCALL_PHONES"
  holds "$said" "+919812000001"
  holds "$said" "FAIL  SMTP_PORT"
}

doctor_looks_for_an_open_city() {
  fresh
  sql_value() {
    case $1 in
      *"not is_open"*) echo "$closed_but_matching" ;;
      *) echo "$cities_open" ;;
    esac
  }
  local cities_open=0 closed_but_matching=Bengaluru
  holds "$(doctor_cities)" "FAIL  weekly introductions are on for a city that is not open (Bengaluru)"
  closed_but_matching=''
  holds "$(doctor_cities)" "WARN  no city is open"
  cities_open=1
  holds "$(doctor_cities)" "ok    a city is open"
}

a_test_number_can_be_added_after_seeding() {
  fresh
  CFG[SMS_TEST_OTP]=910000000001:111111,910000000002:222222,910000000003:333333
  set_test_codes() { echo "$1" >"$work/codes"; }
  cmd_test_login add +910000000099 >/dev/null
  holds "$(cat "$work/codes")" 910000000003:333333,910000000099:
}

seeding_keeps_a_code_given_by_hand() {
  fresh
  CFG[SMS_TEST_OTP]=910000000099:999999
  set_test_codes() { echo "$1" >"$work/codes"; }
  has_column() { return 0; }
  sql_value() { case $1 in *coalesce*) echo 1 ;; *) echo 0 ;; esac; }
  in_web() {
    printf '{"phone":"+910000000001"}{"phone":"+910000000002"}{"phone":"+910000000003"}{"phone":"+910000000004"}\n'
  }
  cmd_seed_test >/dev/null
  holds "$(cat "$work/codes")" 910000000099:999999
  holds "$(cat "$work/codes")" 910000000003:
}

old_images_are_removed() {
  fresh
  CFG[MILA_MODE]=tunnel
  docker() {
    case "$1 $2" in
      "image ls") printf 'mila/web:aaa\nmila/web:bbb\nmila/engine:ccc\n' ;;
      "image rm") echo "$3" >>"$work/removed" ;;
    esac
  }
  : >"$work/removed"
  prune_images ccc bbb
  is "$(cat "$work/removed")" mila/web:aaa
  CFG[MILA_MODE]=internal
  : >"$work/removed"
  prune_images ccc
  is "$(cat "$work/removed")" ''
}

# The messages say "run sudo mila setup", so the command is there by then.
setup_links_the_command_before_anything_can_stop_it() {
  fresh
  id() { echo 0; }
  ln() { echo "$*" >>"$work/linked"; }
  check_host() { die "no Docker here"; }
  : >"$work/linked"
  local said
  said=$( (cmd_setup) 2>&1) && exit 1
  holds "$said" "sudo mila setup"
  holds "$(cat "$work/linked")" "$MILA_DEPLOY/mila /usr/local/bin/mila"
  # A test install leaves the machine's command alone.
  : >"$work/linked"
  said=$( (cmd_setup --internal-tls) 2>&1) && exit 1
  is "$(cat "$work/linked")" ''
}

a_path_from_home_is_understood() {
  fresh
  HOME="$work/home" SUDO_USER=''
  mkdir -p "$HOME"
  printf '{"type": "service_account", "private_key": "x"}' >"$HOME/key.json"
  is "$(service_account_value '~/key.json')" "$(service_account_value "$HOME/key.json")"
  ask_service_account >"$work/said" <<<$'~/nope.json\n~/key.json'
  holds "$(cat "$work/said")" "There is no file at $HOME/nope.json"
  is "$(saved FCM_SERVICE_ACCOUNT)" "$(service_account_value "$HOME/key.json")"
  printf 'something else' >"$HOME/other.json"
  holds "$(service_account_refusal '~/other.json')" "not a Firebase service account"
}

# What introduces a set of questions is said only when one of them follows.
only_questions_that_follow_are_introduced() {
  fresh
  local key kind
  for key in "${LEGAL_SETTINGS[@]}"; do CFG["$key"]=someone@example.in; done
  is "$(ask_legal '' <<<'')" ''
  CFG[LEGAL_HOSTING]=''
  holds "$(ask_legal '' <<<'our server')" "privacy and terms pages"

  CFG[MILA_DOMAIN]=mila.example.in CFG[MILA_MODE]=public CFG[OWNER_EMAIL]=owner@example.in
  CFG[PRIVACY_NAME]=Asha CFG[GRIEVANCE_NAME]=Bala CFG[MSG91_AUTH_KEY]=abcdefgh12345678
  for kind in $SMS_KINDS; do CFG["SMS_TEMPLATE_${kind^^}"]=template123; done
  local said
  said=$(printf '\n%.0s' {1..40} | ask_questions '')
  [[ $said != *"DLT template"* ]] || { echo "introduced templates it did not ask for: $said"; exit 1; }
  CFG[SMS_TEMPLATE_DATE_SET]=''
  said=$(printf '\n%.0s' {1..40} | ask_questions '')
  holds "$said" "DLT template"
}

the_next_steps_are_those_left() {
  fresh
  CFG[MILA_MODE]=tunnel CFG[MILA_DOMAIN]=mila.example.in CFG[SITE_URL]=https://mila.example.in
  CFG[OWNER_EMAIL]=owner@example.in CFG[SMTP_HOST]=smtp.example.in CFG[SMTP_ADMIN_EMAIL]=mila@example.in
  CFG[MSG91_AUTH_KEY]=abcdefgh12345678
  local answer=f unnamed='DATE_SET, VERIFIED' said
  db_psql() { cat >/dev/null && echo "$answer"; }
  sms_templates_missing() { echo "$unnamed"; }
  said=$(next_steps)
  local line
  for line in Cloudflare 'Sign in:' authenticator 'DATE_SET, VERIFIED' SMS_TEMPLATE_ 'Add a café' \
    'Open your city' 'sudo mila doctor'; do
    holds "$said" "$line"
  done
  answer=t unnamed=''
  said=$(next_steps)
  for line in Cloudflare 'Sign in:' authenticator SMS_TEMPLATE_ 'Add a café' 'Open your city'; do
    [[ $said != *"$line"* ]] || { echo "'$line' is listed although done: $said"; exit 1; }
  done
  holds "$said" 'sudo mila doctor'
}

# Members with no push hear by text only, so none of them is left for later.
the_runbook_asks_for_every_text_before_inviting() {
  local asked kind
  asked=$(sed -n '/^\*\*Text messages\.\*\*/,/^Some templates have variables/p' \
    "$MILA_REPO/docs/runbooks/production.md" | sed -n '/before inviting anyone/,$p')
  for kind in $SMS_KINDS; do holds "$asked" "\`$kind\`"; done
}

receipts_name_the_business_setup_asked_for() {
  fresh
  CFG[LEGAL_ENTITY_NAME]='Mila Social Private Limited' CFG[LEGAL_ENTITY_ADDRESS]='1 Test Road, Bengaluru'
  db_psql() {
    printf '%s\n' "$@" >>"$work/sql"
    cat >>"$work/sql"
  }
  has_relation() { return 1; }
  : >"$work/sql"
  apply_app_config
  holds "$(cat "$work/sql")" 'seller=Mila Social Private Limited'
  holds "$(cat "$work/sql")" 'seller_address=1 Test Road, Bengaluru'
  holds "$(cat "$work/sql")" "('legal_entity_name'"
  holds "$(cat "$work/sql")" "('legal_entity_address'"
  sql_value() { echo 2; }
  holds "$(doctor_receipts)" "FAIL  the date pass is on"
  sql_value() { echo 0; }
  is "$(doctor_receipts)" ''
}

the_notice_is_told_what_the_server_uses() {
  fresh
  db_psql() {
    printf '%s\n' "$@" >>"$work/sql"
    cat >>"$work/sql"
  }
  has_relation() { return 1; }
  # The version before, then after: the database found something new to say.
  : >"$work/asked"
  sql_value() {
    echo x >>"$work/asked"
    echo "v$(($(grep -c x "$work/asked") + 1))"
  }
  CFG[MILA_MODE]=tunnel CFG[LEGAL_HOSTING]='our own server in Bengaluru, India'
  CFG[LEGAL_IDENTITY_PROVIDER]='our own staff' CFG[LEGAL_PHOTO_PROVIDER]='our own staff'
  CFG[MSG91_AUTH_KEY]=abcdefgh12345678 CFG[OPENAI_API_KEY]=sk-abcdefgh12345
  # A key alone, with no model named, sends nothing to it.
  CFG[ANTHROPIC_API_KEY]=sk-ant-abcdefgh12345
  : >"$work/sql"
  local said sql
  said=$(apply_app_config)
  holds "$said" "every member is asked to agree to it again"
  sql=$(cat "$work/sql")
  holds "$sql" 'hosting=our own server in Bengaluru, India'
  holds "$sql" 'identity=our own staff'
  holds "$sql" "('legal_hosting'"
  holds "$sql" 'services={"sms": "MSG91", "tunnel": true, "written_answers": true, "intro_notes": false, "chat_model": false, "push": false, "email": false, "error_reports": false, "offsite_backup": false, "photo_rekognition": false}'

  # Twilio, a public address, and everything else set up.
  CFG[MILA_MODE]=public CFG[SMS_PROVIDER]=twilio CFG[TWILIO_ACCOUNT_SID]=AC123
  CFG[NOTE_MODEL]=model CFG[CHAT_SCREEN_MODEL]=model CFG[FCM_SERVICE_ACCOUNT]=abc
  CFG[RESEND_API_KEY]=re_abc CFG[APP_SENTRY_DSN]=https://a@b.example/1
  CFG[BACKUP_OFFSITE]=s3:https://s3.example/bucket CFG[PHOTO_MODERATION]=rekognition
  is "$(host_services)" '{"sms": "Twilio", "tunnel": false, "written_answers": true, "intro_notes": true, "chat_model": true, "push": true, "email": true, "error_reports": true, "offsite_backup": true, "photo_rekognition": true}'
}

config_set_says_first_that_members_are_asked_again() {
  fresh
  CFG[MILA_MODE]=internal CFG[LEGAL_HOSTING]='a rented server'
  env_set LEGAL_HOSTING 'a rented server'
  run_config_apply() { echo applied >>"$work/applied"; }
  container_of() { echo running; }
  # The version now, and what the database answers when the change is tried.
  sql_value() { echo v2; }
  db_psql() {
    cat >>"$work/tried"
    echo "$tried_version"
  }
  confirm() {
    echo "$1" >>"$work/asked"
    [ "$agrees" = yes ]
  }
  local said tried_version=v3 agrees=no
  : >"$work/applied"
  : >"$work/asked"
  : >"$work/tried"
  said=$( (cmd_config set LEGAL_HOSTING <<<'our own server') 2>&1) && exit 1
  holds "$said" "asked to agree again"
  holds "$said" "told by push, or by text"
  holds "$said" "get no new introductions"
  holds "$said" "back does not undo it"
  holds "$said" "LEGAL_HOSTING was not changed"
  is "$(saved LEGAL_HOSTING)" 'a rented server'
  is "$(cat "$work/applied")" ''
  # Tried, and taken back.
  holds "$(cat "$work/tried")" 'begin;'
  holds "$(cat "$work/tried")" 'rollback;'
  agrees=yes
  said=$( (cmd_config set LEGAL_HOSTING <<<'our own server') 2>&1)
  holds "$said" "asked to agree again"
  is "$(saved LEGAL_HOSTING)" 'our own server'
  # Nothing is said, or asked, of a change members need not agree to.
  tried_version=v2
  : >"$work/asked"
  said=$( (cmd_config set LEGAL_HOSTING <<<'the same server') 2>&1)
  [[ $said != *"agree again"* ]] || { echo "warned for nothing: $said"; exit 1; }
  is "$(cat "$work/asked")" ''
  is "$(saved LEGAL_HOSTING)" 'the same server'
  # With the database away it can't be known, and that is said.
  container_of() { :; }
  said=$( (cmd_config set LEGAL_HOSTING <<<'another server') 2>&1)
  holds "$said" "the database could not be asked"
  is "$(saved LEGAL_HOSTING)" 'another server'
}

# With nobody at the keyboard it takes --yes.
a_change_that_asks_again_needs_a_yes() {
  fresh
  CFG[MILA_MODE]=internal
  run_config_apply() { :; }
  container_of() { echo running; }
  sql_value() { echo v2; }
  db_psql() {
    cat >/dev/null
    echo v3
  }
  local said
  said=$( (cmd_config set LEGAL_HOSTING <<<'our own server') 2>&1) && exit 1
  holds "$said" "pass --yes"
  is "$(saved LEGAL_HOSTING)" ''
  said=$( (cmd_config set LEGAL_HOSTING --yes <<<'our own server') 2>&1)
  holds "$said" "asked to agree again"
  is "$(saved LEGAL_HOSTING)" 'our own server'
}

# Auth's own words for a mail it could not send, and for a text.
auth_log() {
  cat <<'LOG'
auth-1  | {"auth_event":{"action":"user_recovery_requested","actor_username":"owner@example.in"},"component":"api","error":"unencrypted connection","level":"error","method":"POST","msg":"request completed","path":"/otp","status":500}
auth-1  | {"auth_event":{"action":"user_recovery_requested","actor_username":"919812345678"},"component":"api","error":"hook failed","level":"error","method":"POST","msg":"request completed","path":"/otp","status":500}
LOG
}

doctor_tries_the_sign_in_mail() {
  fresh
  CFG[MILA_MODE]=internal CFG[OWNER_EMAIL]=owner@example.in
  CFG[SMTP_HOST]=smtp.example.in CFG[SMTP_ADMIN_EMAIL]=mila@example.in
  container_of() { echo running; }
  compose() { auth_log; }
  local told='500 {"code":500,"msg":"Error sending magic link email"}' said
  in_web() { echo "$told"; }
  said=$(doctor_mail)
  holds "$said" "FAIL  sign-in email does not go out: unencrypted connection"
  told='200 {}'
  holds "$(doctor_mail)" "ok    sign-in email goes out"
  told='429 {"error_code":"over_email_send_rate_limit"}'
  holds "$(doctor_mail)" "WARN  sign-in email: one was asked for a moment ago"
  told=''
  holds "$(doctor_mail)" "WARN  sign-in email: Auth could not be asked"
  # And typing a new password tries it at once.
  run_config_apply() { :; }
  told='500 {}'
  said=$( (cmd_config set SMTP_PASS <<<'wrong') 2>&1)
  holds "$said" "did not go out: unencrypted connection"
}

health_raises_mail_that_did_not_go() {
  fresh
  CFG[SMTP_HOST]=smtp.example.in
  compose() { case $1 in logs) auth_log ;; esac; }
  sql_value() { echo 0; }
  has_relation() { return 1; }
  disk_used_percent() { echo 10; }
  alert() { echo "$2" >>"$work/raised"; }
  clear_alerts() { echo "$*" >>"$work/cleared"; }
  alert() { echo "$2 $3" >>"$work/raised"; }
  : >"$work/raised"
  : >"$work/cleared"
  cmd_health
  holds "$(cat "$work/raised")" "mail a sign-in email could not be sent in the last hour"
  # A text that did not go is not mail.
  compose() { case $1 in logs) auth_log | grep 919812345678 ;; esac; }
  : >"$work/raised"
  cmd_health
  [[ $(cat "$work/raised") != *mail* ]] || exit 1
  holds "$(cat "$work/cleared")" mail
  # It says when, and is over once a later mail went: doctor's own is one.
  local lost went
  lost='auth-1  | {"auth_event":{"actor_username":"owner@example.in"},"level":"error","path":"/otp","status":500,"time":"2026-12-25T00:48:00Z"}'
  went='auth-1  | {"auth_event":{"actor_username":"owner@example.in"},"level":"info","msg":"request completed","path":"/otp","status":200,"time":"2026-12-25T00:55:00Z"}'
  compose() { case $1 in logs) printf '%s\n' "$lost" ;; esac; }
  : >"$work/raised"
  cmd_health
  holds "$(cat "$work/raised")" "could not be sent at 06:18 India time"
  compose() { case $1 in logs) printf '%s\n%s\n' "$lost" "$went" ;; esac; }
  : >"$work/raised"
  : >"$work/cleared"
  cmd_health
  [[ $(cat "$work/raised") != *mail* ]] || exit 1
  holds "$(cat "$work/cleared")" mail
  # And one that fails after it is news again.
  compose() { case $1 in logs) printf '%s\n%s\n' "$went" "$lost" ;; esac; }
  cmd_health
  holds "$(cat "$work/raised")" mail
}

a_stopped_install_is_said_to_be_stopped() {
  fresh
  : >"$MILA_DATA/state/stopped"
  MILA_VERSION=abc
  container_of() { :; }
  compose() { :; }
  local said
  said=$(cmd_doctor) && exit 1
  holds "$said" "Mila is stopped"
  holds "$said" "sudo mila up"
  is "$(grep -c . <<<"$said")" 1
  holds "$(cmd_status)" "Mila is stopped"
  # Started again by some other road: it is looked at as usual.
  container_of() { echo running; }
  stopped_on_purpose && exit 1
  :
}

open_alerts_are_sent_to_the_staff_site() {
  fresh
  CFG[SITE_URL]=https://mila.example.in
  db_psql() { echo '0 0'; }
  sql_value() { echo 2; }
  holds "$(doctor_database_calls)" "https://mila.example.in/admin"
}

logs_are_kept_for_a_year() {
  fresh
  # shellcheck source=/dev/null
  . "$MILA_DEPLOY/lib/logs.sh"
  local dir="$MILA_DATA/logs" today yesterday
  today=$(date -u +%F)
  yesterday=$(date -u -d yesterday +%F)
  docker() {
    case $1 in
      ps) printf '%s\n' 'aaa functions' 'bbb caddy' ;;
      logs)
        echo "$*" >>"$work/asked"
        [ "${!#}" != bbb ] || [ ! -e "$work/broken" ] || return 1
        echo "a line of ${!#}"
        ;;
    esac
  }
  : >"$work/asked"
  rm -f "$work/broken"
  mkdir -p "$dir"
  echo 'first' | gzip >"$dir/web-$yesterday.log.gz"
  echo 'second' >"$dir/web-$yesterday.log"
  echo 'ancient' >"$dir/web-2020-01-01.log"
  echo 'ancient too' | gzip >"$dir/db-2020-01-01.log.gz"
  : >"$dir/.read-gone"
  archive_logs
  is "$(cat "$dir/functions-$today.log")" 'a line of aaa'
  is "$(cat "$dir/caddy-$today.log")" 'a line of bbb'
  # A day that is over is compressed, onto what was there; a year old goes.
  is "$(zcat "$dir/web-$yesterday.log.gz")" $'first\nsecond'
  [ ! -e "$dir/web-$yesterday.log" ] || exit 1
  [ -z "$(find "$dir" -name '*2020*')" ] || exit 1
  [ ! -e "$dir/.read-gone" ] || exit 1
  [ -s "$MILA_DATA/state/last-log-archive" ] || exit 1
  is "$(stat -c %a "$dir")" 700
  # The next time takes only what is new; one that can't be read is tried
  # again from the same place, and said.
  local read_to
  read_to=$(cat "$dir/.read-bbb")
  : >"$work/broken"
  : >"$work/asked"
  ! archive_logs || exit 1
  holds "$(cat "$work/asked")" "--since $(cat "$dir/.read-bbb")"
  is "$(cat "$dir/.read-bbb")" "$read_to"
  is "$(grep -c . "$dir/functions-$today.log")" 2
  is "$(grep -c . "$dir/caddy-$today.log")" 1
}

containers_are_copied_from_before_they_are_replaced() {
  fresh
  CFG[MILA_MODE]=internal
  MILA_VERSION=abc
  archive_logs() { echo copied >>"$work/order"; }
  docker() { echo "docker $*" >>"$work/order"; }
  : >"$work/order"
  compose ps -q
  compose exec -T web true
  compose logs auth
  is "$(grep -c copied "$work/order")" 0
  : >"$work/order"
  compose up -d db
  is "$(head -n 1 "$work/order")" copied
  compose --profile studio down
  compose rm -sf studio
  is "$(grep -c copied "$work/order")" 3
  # A test install's extra files are a comma list. The copy still reads the
  # containers one word at a time.
  CFG[MILA_EXTRA_COMPOSE]=$work/one.yml,$work/two.yml
  archive_logs() {
    local first second
    read -r first second <<<'aaa functions'
    printf '%s|%s\n' "$first" "$second" >>"$work/words"
  }
  : >"$work/order"
  : >"$work/words"
  compose up -d db
  is "$(cat "$work/words")" 'aaa|functions'
  holds "$(cat "$work/order")" "-f $work/one.yml -f $work/two.yml"
}

the_logs_are_backed_up_once_a_day() {
  fresh
  CFG[BACKUP_PASSWORD]=secret
  CFG[BACKUP_LOCAL]="$work/repo"
  MILA_VERSION=abc
  container_of() { echo db; }
  docker() { :; }
  row_counts() { echo '1 1 1'; }
  write_backup_meta() { :; }
  prepare_repository() { :; }
  run_restic() { echo "$*" >>"$work/restic"; }
  alert() { echo "$2" >>"$work/raised"; }
  clear_alerts() { :; }
  : >"$work/restic"
  : >"$work/raised"
  (cmd_backup)
  holds "$(cat "$work/restic")" '--host mila-logs --tag logs'
  # Done for the day: the next hour's backup leaves them.
  : >"$work/restic"
  (cmd_backup)
  [[ $(cat "$work/restic") != *mila-logs* ]] || exit 1
  # Logs that can't be copied don't fail the database's backup, and are said.
  rm "$MILA_DATA/state/last-dump"
  run_restic() {
    case "$*" in *'--host mila-logs'*) return 3 ;; esac
  }
  (cmd_backup)
  is "$(cat "$work/raised")" log-backup
}

# A clone of a release branch, as /opt/mila is.
an_update_says_when_it_changes_nothing() {
  fresh
  id() { echo 0; }
  local origin="$work/releases/origin" said
  rm -rf "$work/releases"
  g() { git -c user.name=test -c user.email=test@mila.test "$@"; }
  g init -q -b main "$origin"
  g -C "$origin" commit -q --allow-empty -m one
  g clone -q "$origin" "$work/releases/clone"
  MILA_REPO="$work/releases/clone"
  MILA_VERSION=$(g -C "$MILA_REPO" rev-parse --short=12 HEAD)
  cmd_backup() {
    echo "backup taken"
    exit 7
  }
  said=$(cmd_update 2>&1)
  holds "$said" "already up to date"
  g -C "$MILA_REPO" remote set-url origin "$work/releases/gone"
  said=$( (cmd_update) 2>&1) && exit 1
  holds "$said" "could not get the release"
  holds "$said" "Nothing was changed"
  said=$( (cmd_update v9.9) 2>&1) && exit 1
  holds "$said" "could not get the release 'v9.9'"
  g -C "$MILA_REPO" remote set-url origin "$origin"
  said=$( (cmd_update v9.9) 2>&1) && exit 1
  holds "$said" "there is no release 'v9.9'"
  # With something new it goes on, to the backup first.
  g -C "$origin" commit -q --allow-empty -m two
  said=$( (cmd_update) 2>&1) && exit 1
  holds "$said" "backup taken"
  is "$(g -C "$MILA_REPO" rev-parse --short=12 HEAD)" "$MILA_VERSION"
}

run "typed values are checked, and tidied" values_are_checked
run "setup's own values pass its checks" own_values_pass
run "a bad answer is asked again" a_bad_answer_is_asked_again
run "a bad saved answer is asked again" a_bad_saved_answer_is_asked_again
run "a skipped question stays skipped" a_skipped_question_stays_skipped
run "setup asks for the mail server" mail_is_asked_for
run "config set keeps the old value if Mila would not start" config_set_keeps_the_old_value_if_mila_would_not_start
run "config set clears what the database holds" config_set_clears_what_the_database_holds
run "a missing backup disk is not replaced" a_missing_backup_disk_is_not_replaced
run "a restore can back up what it restored" a_restore_can_back_up_what_it_restored
run "a backup never makes its folder by accident" restic_makes_no_folder
run "the off-site folder is on another disk" a_folder_on_the_same_disk_is_not_off_site
run "doctor names a missing certificate" doctor_names_a_missing_certificate
run "doctor checks what was typed" doctor_checks_saved_values
run "doctor looks for an open city" doctor_looks_for_an_open_city
run "a test number can be added after seeding" a_test_number_can_be_added_after_seeding
run "seeding keeps a code given by hand" seeding_keeps_a_code_given_by_hand
run "old releases' images are removed" old_images_are_removed
run "the mila command is there before setup can stop" setup_links_the_command_before_anything_can_stop_it
run "a path from home is understood" a_path_from_home_is_understood
run "only questions that follow are introduced" only_questions_that_follow_are_introduced
run "the next steps are those still to do" the_next_steps_are_those_left
run "the runbook asks for every text before inviting" the_runbook_asks_for_every_text_before_inviting
run "receipts name the business setup asked for" receipts_name_the_business_setup_asked_for
run "the notice is told what the server uses" the_notice_is_told_what_the_server_uses
run "config set says first that members are asked again" config_set_says_first_that_members_are_asked_again
run "a change that asks again needs a yes" a_change_that_asks_again_needs_a_yes
run "doctor tries the sign-in mail" doctor_tries_the_sign_in_mail
run "health raises a sign-in mail that did not go" health_raises_mail_that_did_not_go
run "a stopped install is said to be stopped" a_stopped_install_is_said_to_be_stopped
run "open alerts are read on the staff site" open_alerts_are_sent_to_the_staff_site
run "an update says when it changes nothing" an_update_says_when_it_changes_nothing
run "the services' logs are kept for a year" logs_are_kept_for_a_year
run "logs are copied out before containers are replaced" containers_are_copied_from_before_they_are_replaced
run "the logs are backed up once a day" the_logs_are_backed_up_once_a_day

exit $failed
