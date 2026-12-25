# shellcheck shell=bash
# shellcheck disable=SC2034  # RESTIC_MOUNTS is read by run_restic (backup.sh)
# The logs, kept for 400 days: the privacy policy promises at least a year.
#
# Docker keeps only the last megabytes of each container's output, and drops all
# of it with the container, which every update replaces. So what each service
# has written is copied every minute, and before anything replaces a container,
# into a file per service and day in $MILA_DATA/logs, compressed once the day
# is over. The proxy's access log rolls and ages by itself
# (deploy/caddy/Caddyfile). Both are backed up once a day.

LOG_KEEP_DAYS=400

logs_dir() { printf '%s' "$MILA_DATA/logs"; }

access_logs_dir() { printf '%s' "$MILA_DATA/caddy/data/log"; }

# "id service" for every container of this install, stopped ones included.
log_containers() {
  docker ps -a --filter "label=com.docker.compose.project=$(cfg MILA_PROJECT)" \
    --format '{{.ID}} {{.Label "com.docker.compose.service"}}'
}

# Copies what has been written since the last time. Fails if something could
# not be copied; the next time starts again from the same place.
archive_logs() (
  dir=$(logs_dir)
  mkdir -p "$dir" || exit 1
  chmod 700 "$dir"
  exec 8>"$dir/.lock"
  flock -w 60 8 || exit 1
  containers=$(log_containers) || exit 1
  upto=$(date -u +%Y-%m-%dT%H:%M:%S.%NZ)
  today=${upto%%T*}
  failed=0
  while read -r id service; do
    [ -n "$id" ] || continue
    since=$(cat "$dir/.read-$id" 2>/dev/null || true)
    if docker logs --timestamps ${since:+--since "$since"} --until "$upto" "$id" >"$dir/.part" 2>&1 &&
      { [ ! -s "$dir/.part" ] || cat "$dir/.part" >>"$dir/$service-$today.log"; }; then
      printf '%s' "$upto" >"$dir/.read-$id"
    else
      failed=1
    fi
  done <<<"$containers"
  # Where each gone container had got to is of no more use.
  for file in "$dir"/.read-*; do
    [ -e "$file" ] || continue
    grep -q "^${file##*/.read-} " <<<"$containers" || rm -f "$file"
  done
  # Days that are over are compressed, and added to what is there already.
  for file in "$dir"/*.log; do
    [ -e "$file" ] && [[ $file != *-"$today".log ]] || continue
    if { { [ ! -f "$file.gz" ] || cat "$file.gz"; } && gzip -nc "$file"; } >"$dir/.part"; then
      mv "$dir/.part" "$file.gz" && rm -f "$file"
    else
      failed=1
    fi
  done
  rm -f "$dir/.part"
  cutoff=$(date -u -d "$today -$LOG_KEEP_DAYS days" +%F)
  for file in "$dir"/*.log.gz; do
    [ -e "$file" ] || continue
    day=${file%.log.gz}
    if [[ ${day: -10} < $cutoff ]]; then rm -f "$file"; fi
  done
  [ "$failed" = 0 ] || exit 1
  if [ -d "$MILA_DATA/state" ]; then date +%s >"$MILA_DATA/state/last-log-archive"; fi
)

# The day's copy of the logs, in snapshots of their own (host mila-logs), so
# that a log rotating away under restic never fails the database's backup.
backup_logs() {
  local repo=$1
  mkdir -p "$(logs_dir)" "$(access_logs_dir)"
  RESTIC_MOUNTS=(-v "$(logs_dir):/mila-logs/services:ro" -v "$(access_logs_dir):/mila-logs/access:ro")
  run_restic "$repo" backup --quiet --host mila-logs --tag logs --exclude '.*' /mila-logs &&
    run_restic "$repo" forget --quiet --host mila-logs --keep-within 48h --keep-daily 14 --keep-weekly 4
}

# The newest copy of the logs, onto a machine that has none. A backup made
# before logs were copied has none to give.
restore_logs() {
  local repo=$1 work=$2
  if compgen -G "$(logs_dir)/*.log*" >/dev/null; then return 0; fi
  mkdir -p "$work"
  RESTIC_MOUNTS=(-v "$work:/out")
  # Never fails the restore: the logs are not what members are waiting for.
  if ! { run_restic "$repo" restore latest --quiet --host mila-logs --target /out &&
    mkdir -p "$(logs_dir)" "$(access_logs_dir)" && chmod 700 "$(logs_dir)" &&
    cp -a "$work/mila-logs/services/." "$(logs_dir)/" &&
    cp -a "$work/mila-logs/access/." "$(access_logs_dir)/"; }; then
    warn "the logs could not be brought back from $repo (backups made before they were copied have none)"
  fi
  RESTIC_MOUNTS=()
  rm -rf "$work"
}
