# shellcheck shell=bash
# Backups and restores. A backup is a physical copy of the database (with the
# Vault key), the stored files, the settings file and the list of erasures,
# encrypted by restic into the local folder and the off-site one.

RESTIC_MOUNTS=()

run_restic() {
  local repo=$1 args key secret
  shift
  # On a new machine there are no settings yet: take them from the environment.
  key=$(cfg BACKUP_S3_ACCESS_KEY_ID)
  secret=$(cfg BACKUP_S3_SECRET_ACCESS_KEY)
  args=(run --rm --hostname mila -e RESTIC_PASSWORD -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY
    -v "$MILA_DATA/state/restic-cache:/root/.cache/restic")
  if [[ $repo == s3:* ]]; then
    RESTIC_TARGET=$repo
  else
    # Docker would make a missing folder, on this PC's own disk.
    [ -d "$repo" ] || {
      warn "there is no folder $repo: is its disk or share plugged in and mounted?"
      return 1
    }
    args+=(-v "$repo:/repo")
    RESTIC_TARGET=/repo
  fi
  RESTIC_PASSWORD=${RESTIC_PASSWORD:-$(cfg BACKUP_PASSWORD)} \
    AWS_ACCESS_KEY_ID=${key:-${AWS_ACCESS_KEY_ID:-}} \
    AWS_SECRET_ACCESS_KEY=${secret:-${AWS_SECRET_ACCESS_KEY:-}} \
    docker "${args[@]}" "${RESTIC_MOUNTS[@]}" "$(locked RESTIC_IMAGE)" -r "$RESTIC_TARGET" "$@"
}

# The folders that have been given a repository. One of them without it means
# that its disk or share is not there, and starting again would put the copies
# on this PC, so that is a failure until `mila config set` names it again.
repositories_file() { printf '%s' "$MILA_DATA/state/repositories"; }

knows_repository() { grep -qxF -- "$1" "$(repositories_file)" 2>/dev/null; }

forget_repository() {
  local file
  file=$(repositories_file)
  [ -f "$file" ] || return 0
  grep -vxF -- "$1" "$file" >"$file.new" || true
  mv "$file.new" "$file"
}

# Makes a destination ready for a backup, or says why it can't be.
prepare_repository() {
  local repo=$1 key=$2
  if [[ $repo == s3:* ]]; then
    run_restic "$repo" cat config >/dev/null 2>&1 || run_restic "$repo" init --quiet
    return
  fi
  if [ ! -f "$repo/config" ]; then
    if knows_repository "$repo"; then
      warn "the backups that were in $repo are not there: is its disk or share plugged in and mounted? (To start new ones there: sudo mila config set $key)"
      return 1
    fi
    # Our own folder is made; the off-site one has to be there already.
    if [ "$key" = BACKUP_LOCAL ]; then
      mkdir -p "$repo"
    elif [ ! -d "$repo" ]; then
      warn "there is no folder $repo: mount its disk or share, or choose another: sudo mila config set $key"
      return 1
    elif ! check_place "$key" "$repo"; then
      warn "$WRONG"
      return 1
    fi
    run_restic "$repo" init --quiet || return 1
  fi
  if ! knows_repository "$repo"; then
    mkdir -p "$MILA_DATA/state"
    printf '%s\n' "$repo" >>"$(repositories_file)"
  fi
}

backup_lock() {
  mkdir -p "$MILA_DATA/state"
  exec 9>"$MILA_DATA/state/backup.lock"
  flock -w 900 9 || die "another backup or drill is still running"
}

row_counts() {
  sql_value "select (select count(*) from auth.users) || ' ' ||
    (select count(*) from public.profiles) || ' ' || (select count(*) from storage.objects)"
}

# Writes what the snapshot needs beside the database and files.
write_backup_meta() {
  local meta=$1 before=$2
  cp "$MILA_ENV_FILE" "$meta/env"
  chmod 600 "$meta/env"
  {
    echo "taken_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "version=$MILA_VERSION"
    echo "commit=$(git_repo rev-parse HEAD 2>/dev/null || echo unknown)"
    echo "db_image=$(locked DB_IMAGE)"
    echo "counts_before=$before"
    echo "counts_after=$(row_counts)"
    echo "migrations=$(applied_migrations | wc -l)"
  } >"$meta/manifest"
  if has_relation public.erasures; then erasure_rows >"$meta/erasures.csv"; fi
}

# The erasures on record, one "hash,time" per line.
erasure_rows() {
  db_psql -c "\\copy (select user_id_hash, erased_at from public.erasures order by erased_at) to stdout with (format csv)"
}

cmd_backup() {
  local dump='' db stage before key repo failed=0 last_dump tags=()
  if [ "${1:-}" = --dump ]; then dump=1; fi
  [ -n "$(cfg BACKUP_PASSWORD)" ] || die "BACKUP_PASSWORD is empty"
  db=$(container_of db)
  [ -n "$db" ] || die "the database is not running"
  backup_lock

  stage="$MILA_DATA/state/stage"
  rm -rf "$stage"
  mkdir -p "$stage" "$MILA_DATA/state/pgbackup" "$MILA_DATA/state/restic-cache"
  chmod 700 "$stage"
  before=$(row_counts)
  say "  database"
  docker exec "$db" sh -ec 'rm -rf /backup/base /backup/mila.dump
    pg_basebackup -h /var/run/postgresql -U supabase_admin -D /backup/base -Ft -X stream -c fast
    tar -C /etc/postgresql-custom -cf /backup/base/db-config.tar .'
  # Once a day also a logical dump, which can be read table by table. It is
  # every table unencrypted, so it stays on disk only until it is uploaded.
  last_dump=$(cat "$MILA_DATA/state/last-dump" 2>/dev/null || echo 0)
  if [ -n "$dump" ] || [ $(($(date +%s) - last_dump)) -ge 82800 ]; then
    docker exec "$db" pg_dump -h /var/run/postgresql -U supabase_admin -Fc -f /backup/mila.dump postgres
    tags=(--tag dump)
  fi
  write_backup_meta "$stage" "$before"

  # The logs go once a day too, with the newest lines copied out first.
  local logs_failed=0
  [ ${#tags[@]} = 0 ] || archive_logs || warn "the services' logs could not be copied to the archive"
  for key in BACKUP_LOCAL BACKUP_OFFSITE; do
    repo=$(cfg "$key")
    [ -n "$repo" ] || continue
    say "  files and database -> $repo"
    RESTIC_MOUNTS=(-v "$MILA_DATA/state/pgbackup:/mila/db:ro" -v "$MILA_DATA/storage:/mila/storage:ro"
      -v "$stage:/mila/meta:ro")
    if ! prepare_repository "$repo" "$key" ||
      ! run_restic "$repo" backup --quiet --host mila --tag mila "${tags[@]}" /mila ||
      # Only some snapshots hold a dump, so those age among themselves.
      ! run_restic "$repo" forget --quiet --host mila --tag dump \
        --keep-within 48h --keep-daily 14 --keep-weekly 4 ||
      ! run_restic "$repo" forget --quiet --host mila --keep-tag dump \
        --keep-hourly 48 --keep-daily 14 --keep-weekly 4; then
      warn "backup to $repo failed"
      failed=1
    elif [ ${#tags[@]} != 0 ]; then
      backup_logs "$repo" || {
        warn "the logs could not be backed up to $repo"
        logs_failed=1
      }
      run_restic "$repo" prune --quiet || {
        warn "backup to $repo failed"
        failed=1
      }
    fi
  done
  RESTIC_MOUNTS=()
  rm -rf "$stage" "$MILA_DATA/state/pgbackup/base" "$MILA_DATA/state/pgbackup/mila.dump"
  [ "$failed" = 0 ] || die "the backup did not reach every destination"
  if [ ${#tags[@]} != 0 ]; then
    if [ "$logs_failed" = 0 ]; then
      clear_alerts log-backup
    else
      alert warn log-backup "the logs could not be backed up: run sudo mila backup --dump and read what it says"
    fi
  fi
  # A dump that didn't arrive is taken again next time.
  [ ${#tags[@]} = 0 ] || date +%s >"$MILA_DATA/state/last-dump"
  date +%s >"$MILA_DATA/state/last-backup"
  if [ -n "$(cfg BACKUP_PING_URL)" ]; then
    curl -fsS -m 10 "$(cfg BACKUP_PING_URL)" >/dev/null || warn "could not ping BACKUP_PING_URL"
  fi
  say "Backup done."
}

# Restores /mila from a snapshot into a folder.
fetch_snapshot() {
  local repo=$1 snapshot=$2 dest=$3
  shift 3
  mkdir -p "$dest"
  RESTIC_MOUNTS=(-v "$dest:/out")
  run_restic "$repo" restore "$snapshot" --quiet --host mila --target /out "${@:---include=/mila}"
  RESTIC_MOUNTS=()
}

# Turns a fetched snapshot into a data folder, a db-config folder and files.
lay_out_snapshot() {
  local from=$1 db_dir=$2 config_dir=$3 storage_dir=$4
  [ -s "$from/db/base/base.tar" ] || die "the snapshot holds no database"
  mkdir -p "$db_dir" "$config_dir" "$storage_dir"
  docker run --rm --network none -v "$from/db:/in:ro" -v "$db_dir:/db" -v "$config_dir:/config" \
    --entrypoint bash "$(locked DB_IMAGE)" -ec '
      tar -C /db -xf /in/base/base.tar
      mkdir -p /db/pg_wal
      tar -C /db/pg_wal -xf /in/base/pg_wal.tar
      tar -C /config -xf /in/base/db-config.tar
      chown -R postgres:postgres /db
      chmod 700 /db'
  # -a keeps the extended attributes Storage stores file types in.
  cp -a "$from/storage/." "$storage_dir/"
}

# People erased since a backup was taken must not come back with it. Their
# erasures are gathered into a list from the database about to be replaced and
# from the newest backup, and the list is kept until it has been replayed.

# Adds what the database being replaced has on record, starting it alone.
keep_erasures() {
  if MILA_RESTORE=1 compose up -d --no-deps --wait --wait-timeout 300 db >/dev/null 2>&1; then
    if has_relation public.erasures; then erasure_rows >>"$1"; fi
  else
    warn "the database being replaced does not start: erasures since the newest backup are not on record"
  fi
  MILA_RESTORE=1 compose down >/dev/null 2>&1
}

# Closes any erased account the restore brought back; the nightly erasure then
# removes it.
replay_erasure_list() {
  local rows back
  rows=$(grep -E '^[0-9a-f]{64},[0-9: .+-]+$' "$1" 2>/dev/null | sort -u |
    awk -F, '{printf "%s{\"user_id_hash\":\"%s\",\"erased_at\":\"%s\"}", sep, $1, $2; sep = ","}') || true
  [ -n "$rows" ] || return 0
  back=$(printf "select public.replay_erasures('[%s]'::jsonb);\n" "$rows" | db_psql -At -f -)
  say "  erasures replayed: $back erased account(s) had come back, and are closed again"
}

confirm() {
  local reply
  [ -z "${ASSUME_YES:-}" ] || return 0
  [ -t 0 ] || die "run this in a terminal, or pass --yes"
  read -r -p "$1 [y/N] " reply
  [[ $reply == [yY]* ]]
}

# On a new machine the settings come out of the backup itself.
recover_settings() {
  local repo=$1 work
  [ -n "$repo" ] || die "no settings at $MILA_ENV_FILE: pass --from <backup folder or s3: address>"
  if [ -z "${RESTIC_PASSWORD:-}" ]; then
    read -r -s -p "Backup password: " RESTIC_PASSWORD
    echo
  fi
  work=$(mktemp -d)
  MILA_DATA=$work
  mkdir -p "$work/state/restic-cache"
  fetch_snapshot "$repo" latest "$work/out" --include=/mila/meta/env
  [ -s "$work/out/mila/meta/env" ] || die "could not read the settings from $repo"
  [ -d "$(dirname "$MILA_ENV_FILE")" ] || install -d -m 700 "$(dirname "$MILA_ENV_FILE")"
  install -m 600 "$work/out/mila/meta/env" "$MILA_ENV_FILE"
  rm -rf "$work"
  unset RESTIC_PASSWORD
  load_config
  say "Settings recovered to $MILA_ENV_FILE"
}

cmd_restore() {
  local snapshot=latest replace='' from='' list='' repo work aside latest_csv erasures
  if [ "${1:-}" = drill ]; then
    cmd_drill
    return
  fi
  while [ $# -gt 0 ]; do
    case $1 in
      --replace) replace=1 ;;
      --list) list=1 ;;
      --yes) ASSUME_YES=1 ;;
      --from)
        from=${2:?--from needs a value}
        shift
        ;;
      -*) die "unknown option $1" ;;
      *) snapshot=$1 ;;
    esac
    shift
  done
  [ "$(id -u)" = 0 ] || die "run with sudo"
  [ -f "$MILA_ENV_FILE" ] || recover_settings "$from"
  # On a new PC: linked before anything here says "mila up".
  internal_mode || install_command
  repo=${from:-$(cfg BACKUP_LOCAL)}
  if [[ $repo != s3:* && ! -f $repo/config ]]; then repo=$(cfg BACKUP_OFFSITE); fi
  [ -n "$repo" ] || die "no backup found: pass --from"
  if [ -n "$list" ]; then
    mkdir -p "$MILA_DATA/state/restic-cache"
    run_restic "$repo" snapshots --host mila --compact
    return
  fi
  if [ -n "$(ls -A "$MILA_DATA/db" 2>/dev/null)" ] && [ -z "$replace" ]; then
    die "$MILA_DATA/db already holds a database. --replace moves it aside first."
  fi
  make_directories
  backup_lock

  step "Fetching $snapshot from $repo"
  work="$MILA_DATA/state/restore"
  rm -rf "$work"
  fetch_snapshot "$repo" "$snapshot" "$work"
  restore_logs "$repo" "$work/logs"
  latest_csv="$work/mila/meta/erasures.csv"
  if [ "$snapshot" != latest ]; then
    fetch_snapshot "$repo" latest "$work/latest" --include=/mila/meta
    latest_csv="$work/latest/mila/meta/erasures.csv"
  fi
  say "  $(sed -n 's/^taken_at=/taken at /p' "$work/mila/meta/manifest")"

  # Keeps the health timer from starting things while files are being moved.
  : >"$MILA_DATA/state/restoring"
  step "Stopping Mila"
  compose --profile studio down --remove-orphans
  erasures="$MILA_DATA/state/erasures-to-replay.csv"
  if [ -n "$(ls -A "$MILA_DATA/db" 2>/dev/null)" ]; then
    keep_erasures "$erasures"
    aside="$MILA_DATA/replaced-$(date -u +%Y%m%d-%H%M%S)"
    mkdir -p "$aside"
    mv "$MILA_DATA/db" "$MILA_DATA/db-config" "$MILA_DATA/storage" "$aside/"
    say "  the previous data is in $aside (delete it once you're satisfied)"
    make_directories
  fi
  lay_out_snapshot "$work/mila" "$MILA_DATA/db" "$MILA_DATA/db-config" "$MILA_DATA/storage"
  if [ -f "$latest_csv" ]; then cat "$latest_csv" >>"$erasures"; fi

  step "Database alone: no network, scheduled jobs off"
  MILA_RESTORE=1 compose up -d --no-deps --wait --wait-timeout 300 db
  say "  accounts, profiles, files: $(row_counts)"
  if ! confirm "Start Mila with this data?"; then
    MILA_RESTORE=1 compose stop db
    die "stopped; the data is in place but nothing is running (mila up to start)"
  fi
  MILA_RESTORE=1 compose down
  rm -rf "$work"

  step "Starting"
  compose build --quiet
  # The data is brought up to this release, and the erasures are replayed,
  # before anything is served.
  apply_database
  replay_erasure_list "$erasures"
  rm -f "$erasures"
  start_stack
  # A new machine has no timers yet, and no backup of its own.
  if ! internal_mode; then install_timers; fi
  step "Backup of the restored install"
  # The install is up: a destination this machine doesn't have yet must not
  # make the restore look failed. The backup is a command of its own, so the
  # lock held for the restore is let go first.
  exec 9>&-
  "$MILA_DEPLOY/mila" backup --dump ||
    warn "the backup did not work: see above, then run: sudo mila backup --dump"
  say "Restored. Run: mila doctor"
}

# Proves the newest backup restores, in a throwaway database with no network.
cmd_drill() {
  local work name repo counts before after low high i photo version migrations
  repo=$(cfg BACKUP_LOCAL)
  [ -n "$repo" ] || repo=$(cfg BACKUP_OFFSITE)
  backup_lock
  work="$MILA_DATA/state/drill"
  name="$(cfg MILA_PROJECT)-drill-db"
  docker rm -f "$name" >/dev/null 2>&1 || true
  rm -rf "$work"
  trap 'docker rm -f "'"$name"'" >/dev/null 2>&1; rm -rf "'"$work"'"' EXIT
  fetch_snapshot "$repo" latest "$work/out"
  lay_out_snapshot "$work/out/mila" "$work/db" "$work/db-config" "$work/storage"
  docker run -d --name "$name" --network none --shm-size 512m \
    -v "$work/db:/var/lib/postgresql/data" -v "$work/db-config:/etc/postgresql-custom" \
    -v "$MILA_DEPLOY/db/pg_hba.conf:/etc/postgresql/pg_hba.conf:ro" "$(locked DB_IMAGE)" \
    postgres -c config_file=/etc/postgresql/postgresql.conf -c log_min_messages=warning \
    -c cron.launch_active_jobs=off >/dev/null
  drill_sql() { docker exec "$name" psql -h 127.0.0.1 -U postgres -d postgres -At -c "$1"; }
  for ((i = 0; i < 90; i++)); do
    drill_sql 'select 1' >/dev/null 2>&1 && break
    sleep 2
  done
  drill_sql 'select 1' >/dev/null || {
    docker logs --tail 30 "$name" >&2
    die "drill: the restored database does not start"
  }

  counts=$(drill_sql "select (select count(*) from auth.users) || ' ' ||
    (select count(*) from public.profiles) || ' ' || (select count(*) from storage.objects)")
  before=$(sed -n 's/^counts_before=//p' "$work/out/mila/meta/manifest")
  after=$(sed -n 's/^counts_after=//p' "$work/out/mila/meta/manifest")
  # Members kept using the app while the copy was taken.
  for i in 1 2 3; do
    low=$(printf '%s\n%s\n' "$(cut -d' ' -f$i <<<"$before")" "$(cut -d' ' -f$i <<<"$after")" | sort -n | head -n 1)
    high=$(printf '%s\n%s\n' "$(cut -d' ' -f$i <<<"$before")" "$(cut -d' ' -f$i <<<"$after")" | sort -n | tail -n 1)
    version=$(cut -d' ' -f$i <<<"$counts")
    [ "$version" -ge "$low" ] && [ "$version" -le "$high" ] ||
      die "drill: row counts differ (restored $counts, expected between $before and $after)"
  done
  migrations=$(drill_sql "select count(*) from supabase_migrations.schema_migrations")
  [ "$migrations" = "$(sed -n 's/^migrations=//p' "$work/out/mila/meta/manifest")" ] ||
    die "drill: migrations are missing from the restored database"
  [ "$(drill_sql "select count(*) from vault.decrypted_secrets where decrypted_secret is not null")" != 0 ] ||
    die "drill: the Vault secrets can't be read with the restored key"
  photo=$(drill_sql "select name || '/' || version from storage.objects
    where bucket_id in ('photos', 'selfies') order by created_at desc limit 1")
  if [ -n "$photo" ]; then
    [ -n "$(find "$work/storage" -type f -path "*/$photo" -size +0c -print -quit)" ] ||
      die "drill: a stored photo is missing from the backup"
  fi

  date +%s >"$MILA_DATA/state/last-drill"
  docker rm -f "$name" >/dev/null
  rm -rf "$work"
  trap - EXIT
  say "Drill passed: the newest backup restores (accounts, profiles, files: $counts)."
}
