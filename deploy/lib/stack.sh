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
  compose_up --remove-orphans
  rm -f "$MILA_DATA/state/stopped" "$MILA_DATA/state/restoring"
}

cmd_up() {
  if [ "${1:-}" = --build ]; then compose build; fi
  start_stack
  # Settings the database repeats to the apps follow an edited settings file.
  apply_app_config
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

# Each release builds its own images, a few gigabytes of them: only those of
# the releases named are kept. Docker refuses to remove one still in use.
prune_images() {
  local keep=" $* " image
  # A test install shares its machine, and its images, with others.
  if internal_mode; then return 0; fi
  while read -r image; do
    [[ -z $image || $keep == *" ${image##*:} "* ]] || docker image rm "$image" >/dev/null 2>&1 || true
  done <<<"$(docker image ls --filter 'reference=mila/*' --format '{{.Repository}}:{{.Tag}}')"
  docker builder prune --force --filter until=336h >/dev/null 2>&1 || true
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
    compose_up --no-deps "$service"
  done
  compose_up --remove-orphans
  # Only what a release can break: a full disk must not undo a good update.
  cmd_doctor --release
}

cmd_update() {
  local ref=${1:-} old_commit old_version old_branch
  [ "$(id -u)" = 0 ] || die "run with sudo"
  [ -z "$(git_repo status --porcelain --untracked-files=no)" ] ||
    die "$MILA_REPO has local changes; commit or remove them first"
  old_commit=$(git_repo rev-parse HEAD)
  old_branch=$(git_repo symbolic-ref -q --short HEAD || true)
  old_version=$MILA_VERSION
  [ -n "$ref" ] || [ -n "$old_branch" ] ||
    die "this install is on a fixed release: say which one to go to (mila update <tag>)"

  step "Backup"
  cmd_backup --dump

  step "New release"
  if [ -n "$ref" ]; then
    git_repo fetch --quiet --tags origin || warn "could not fetch; using what is here"
    git_repo checkout --quiet "$ref"
    if git_repo rev-parse -q --verify '@{upstream}' >/dev/null 2>&1; then git_repo pull --ff-only --quiet; fi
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
    prune_images "$(cat "$MILA_DATA/state/version")" "$old_version"
    say "Update finished. Check with: mila doctor"
    return 0
  fi

  warn "the update failed; going back to $old_version"
  git_repo checkout --quiet "${old_branch:-$old_commit}"
  # A pull moved the branch forward; the tree was clean, so this only undoes that.
  if [ -n "$old_branch" ]; then git_repo reset --quiet --hard "$old_commit"; fi
  echo "$old_version" >"$MILA_DATA/state/version"
  export_derived
  start_stack
  rm -f "$MILA_DATA/state/updating"
  set_maintenance false
  prune_images "$old_version"
  die "rolled back to $old_version. Database migrations are not undone; see the runbook if the old release misbehaves."
}
