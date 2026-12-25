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
  if stopped_on_purpose; then
    say "Mila is stopped (sudo mila down): start it with sudo mila up"
    return 0
  fi
  compose ps --format 'table {{.Service}}\t{{.Status}}\t{{.Ports}}'
  if [ -n "$(container_of db)" ]; then
    compare_migrations
    say "Migrations waiting: ${#PENDING[@]}"
  fi
}

cmd_logs() {
  if [ "${1:-}" = archive ]; then
    archive_logs || die "some logs could not be copied to $(logs_dir)"
    say "The services' logs are in $(logs_dir)."
    return 0
  fi
  compose logs --tail 200 "$@"
}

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
  rm -f "$MILA_DATA/state/stopped"
  # Only what a release can break: a full disk must not undo a good update.
  cmd_doctor --release
}

# The commit an update would end on, to a named release or else the newest one
# of the branch. Nothing in the checkout is touched.
release_commit() {
  local ref=$1 commit fetched=1 options=(--quiet)
  # Every tag only when one may have been named: a moved tag fails the fetch.
  [ -z "$ref" ] || options+=(--tags)
  git_repo fetch "${options[@]}" origin || fetched=''
  if [ -z "$ref" ]; then
    [ -n "$fetched" ] ||
      die "could not get the release (git says why above): check the network, then try again. Nothing was changed."
    commit=$(git_repo rev-parse -q --verify '@{upstream}^{commit}') ||
      die "this branch follows none on the server: say which release (mila update <tag>). Nothing was changed."
    # A checkout already past it stays where it is.
    if git_repo merge-base --is-ancestor "$commit" HEAD; then commit=$(git_repo rev-parse HEAD); fi
  elif commit=$(git_repo rev-parse -q --verify "refs/remotes/origin/$ref^{commit}") ||
    commit=$(git_repo rev-parse -q --verify "$ref^{commit}"); then
    [ -n "$fetched" ] || warn "could not reach the server; using the '$ref' that is here"
  elif [ -n "$fetched" ]; then
    die "there is no release '$ref', here or on the server. Nothing was changed."
  else
    die "could not get the release '$ref' (git says why above). Nothing was changed."
  fi
  printf '%s' "$commit"
}

cmd_update() {
  local ref=${1:-} old_commit old_version old_branch target
  [ "$(id -u)" = 0 ] || die "run with sudo"
  [ -z "$(git_repo status --porcelain --untracked-files=no)" ] ||
    die "$MILA_REPO has local changes; commit or remove them first"
  old_commit=$(git_repo rev-parse HEAD)
  old_branch=$(git_repo symbolic-ref -q --short HEAD || true)
  old_version=$MILA_VERSION
  [ -n "$ref" ] || [ -n "$old_branch" ] ||
    die "this install is on a fixed release: say which one to go to (mila update <tag>)"

  step "Looking for the release"
  target=$(release_commit "$ref")
  # What is running counts, not the checkout: and an update stopped part way
  # is finished.
  if [ "$(git_repo rev-parse --short=12 "$target")" = "$old_version" ] && [ ! -e "$MILA_DATA/state/updating" ]; then
    say "Mila is already up to date ($old_version): nothing was changed."
    return 0
  fi

  step "Backup"
  cmd_backup --dump

  step "New release"
  if [ -n "$ref" ]; then
    git_repo checkout --quiet "$ref" || die "could not switch to $ref: nothing was changed"
  fi
  if git_repo rev-parse -q --verify '@{upstream}' >/dev/null 2>&1; then
    git_repo merge --ff-only --quiet '@{upstream}' || {
      git_repo checkout --quiet "${old_branch:-$old_commit}"
      die "this checkout has commits the release does not: nothing was changed"
    }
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
