# shellcheck shell=bash
# Starting, stopping, looking at and updating the services.

# Caddy's own certificate authority, so that test installs verify TLS too.
publish_test_ca() {
  local root="$MILA_DATA/caddy/data/caddy/pki/authorities/local/root.crt" i
  : >>"$MILA_DATA/state/test-ca.crt"
  compose up -d --no-deps caddy
  for ((i = 0; i < 60; i++)); do
    [ -s "$root" ] && break
    sleep 1
  done
  [ -s "$root" ] || die "Caddy did not create its test certificate authority"
  cat "$root" >"$MILA_DATA/state/test-ca.crt"
  chmod 644 "$MILA_DATA/state/test-ca.crt"
}

start_stack() {
  if internal_mode; then publish_test_ca; fi
  compose up -d --wait --wait-timeout 300 --remove-orphans
  rm -f "$MILA_DATA/state/stopped" "$MILA_DATA/state/restoring"
}

cmd_up() {
  if [ "${1:-}" = --build ]; then compose build; fi
  start_stack
}

cmd_down() {
  # Tells the health timer this was meant.
  mkdir -p "$MILA_DATA/state"
  : >"$MILA_DATA/state/stopped"
  compose --profile studio down "$@"
}

cmd_status() {
  say "Version $MILA_VERSION, project $(cfg MILA_PROJECT), mode $(cfg MILA_MODE)"
  compose ps --format 'table {{.Service}}\t{{.Status}}\t{{.Ports}}'
  if [ -n "$(container_of db)" ]; then
    compare_migrations
    say "Migrations waiting: ${#PENDING[@]}"
  fi
}

cmd_logs() { compose logs --tail 200 "$@"; }

# Studio has full access to the database and no sign-in of its own, so it runs
# only when asked for and listens on this machine alone.
cmd_studio() {
  case ${1:-} in
    on)
      compose --profile studio up -d meta studio
      say "From your computer: ssh -L $(cfg STUDIO_PORT):localhost:$(cfg STUDIO_PORT) <this PC>"
      say "then open http://localhost:$(cfg STUDIO_PORT)"
      ;;
    off) compose --profile studio rm -sf studio meta ;;
    *) die "usage: mila studio on|off" ;;
  esac
}

set_maintenance() {
  sql_value "update public.app_config set value = '$1' where key = 'maintenance'" >/dev/null
}

# Second half of an update, run by the new release's own script.
cmd_update_apply() {
  local service
  prepare_env_file
  export_derived
  compose pull --ignore-buildable --policy missing --quiet
  compose build
  apply_database
  if internal_mode; then publish_test_ca; fi
  # One at a time, so the rest keeps serving.
  for service in $(compose config --services); do
    case $service in db | auth | rest | storage) continue ;; esac
    compose up -d --no-deps --wait --wait-timeout 300 "$service"
  done
  compose up -d --wait --wait-timeout 300 --remove-orphans
  cmd_doctor
}

cmd_update() {
  local ref=${1:-} old_commit old_version
  [ "$(id -u)" = 0 ] || die "run with sudo"
  [ -z "$(git_repo status --porcelain --untracked-files=no)" ] ||
    die "$MILA_REPO has local changes; commit or remove them first"
  old_commit=$(git_repo rev-parse HEAD)
  old_version=$MILA_VERSION

  step "Backup"
  cmd_backup --dump

  step "New release"
  if [ -n "$ref" ]; then
    git_repo fetch --quiet --tags origin || warn "could not fetch; using what is here"
    git_repo checkout --quiet "$ref"
  else
    git_repo pull --ff-only --quiet
  fi
  git_repo rev-parse --short=12 HEAD >"$MILA_DATA/state/version"
  say "  $old_version -> $(cat "$MILA_DATA/state/version")"

  set_maintenance true
  : >"$MILA_DATA/state/updating"
  if "$MILA_DEPLOY/mila" update-apply; then
    rm -f "$MILA_DATA/state/updating"
    set_maintenance false
    say "Update finished."
    return 0
  fi

  warn "the update failed; going back to $old_version"
  git_repo checkout --quiet "$old_commit"
  echo "$old_version" >"$MILA_DATA/state/version"
  export_derived
  start_stack
  rm -f "$MILA_DATA/state/updating"
  set_maintenance false
  die "rolled back to $old_version. Database migrations are not undone; see the runbook if the old release misbehaves."
}
