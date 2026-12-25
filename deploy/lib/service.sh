# shellcheck shell=bash
# Service levels (plan section 19). `mila health` checks the site every minute
# and, every five, reports to the database how the last stretch went, from the
# proxy's access log and the database's log (supabase/migrations/
# 0293_service_levels.sql). Counts only: no address, path or statement leaves here.

# access_counts <since, unix time> <log file...>: "requests errors api quick p95".
# The health checks' own requests are left out.
access_counts() {
  local since=$1
  shift
  awk -v since="$since" -v api="$(cfg MILA_API_DOMAIN)" '
    function field(name,    s) {
      if (!match($0, "\"" name "\":\"?[^,\"}]*")) return ""
      s = substr($0, RSTART, RLENGTH)
      sub("^\"" name "\":\"?", "", s)
      return s
    }
    /"msg":"handled request"/ {
      if (field("ts") + 0 < since) next
      uri = field("uri")
      if (uri ~ /healthz/) next
      status = field("status") + 0
      requests++
      if (status >= 500) errors++
      host = field("host")
      sub(/:[0-9]+$/, "", host)
      # What the 400 ms is about: API requests that answer at once. Live
      # connections, files and uploads take as long as the line does.
      if (host != api || uri !~ /^\/(rest|auth|functions)\// ||
          uri ~ /^\/functions\/v1\/(photo-upload-complete|verification-selfie)/) next
      ms = field("duration") * 1000
      apis++
      if (ms <= 400) quick++
      slot = int(ms / 10)
      if (slot > 1000) slot = 1000
      bucket[slot]++
    }
    END {
      p95 = -1
      if (apis > 0) {
        need = int(apis * 95 / 100)
        if (need * 100 < apis * 95) need++
        for (b = 0; b <= 1000; b++) {
          seen += bucket[b]
          if (seen >= need) { p95 = (b + 1) * 10; break }
        }
      }
      print requests + 0, errors + 0, apis + 0, quick + 0, p95
    }' "$@" /dev/null
}

# Statements from the apps' API that took over 500 ms since a unix time (the
# database logs them: compose.yml, log_min_duration_statement).
slow_statements() {
  local db
  db=$(container_of db)
  [ -n "$db" ] || { echo 0; return 0; }
  docker logs --since "$1" "$db" 2>&1 |
    grep -cE ' (authenticator|supabase_auth_admin|supabase_storage_admin)@[^ ]* LOG:  duration: ' ||
    true
}

# Whether a member's request would be answered now: the API and the website, each
# through the proxy with the database behind it.
site_answers() {
  [ "$(proxy_status GET /functions/v1/healthz 2>/dev/null)" = 200 ] &&
    [ "$(proxy_status GET /healthz "$(cfg MILA_DOMAIN)" 2>/dev/null)" = 200 ]
}

service_report() {
  local stamp="$MILA_DATA/state/service-report" checks="$MILA_DATA/state/service-checks"
  local log="$MILA_DATA/caddy/data/log" now since minutes healthy requests errors api quick p95 slow
  local files=()
  has_relation public.service_samples || return 0
  if site_answers; then echo 1; else echo 0; fi >>"$checks"
  now=$(date +%s)
  since=$(cat "$stamp" 2>/dev/null) || since=''
  if [ -z "$since" ]; then
    echo "$now" >"$stamp"
    return 0
  fi
  [ $((now - since)) -ge 290 ] || return 0
  # After a stop, only the last quarter hour: the gap itself counts as down.
  [ $((now - since)) -le 900 ] || since=$((now - 900))
  minutes=$(((now - since + 30) / 60))
  healthy=$(grep -c '^1' "$checks") || true
  # The current log, and one rolled since the last report.
  mapfile -t files < <(find "$log" -maxdepth 1 -name 'access*.log' -newermt "@$since" 2>/dev/null)
  read -r requests errors api quick p95 < <(access_counts "$since" "${files[@]}")
  slow=$(slow_statements "$since")
  db_psql -q -v "minutes=$minutes" -v "requests=$requests" -v "errors=$errors" -v "api=$api" \
    -v "quick=$quick" -v "p95=$p95" -v "healthy=${healthy:-0}" -v "slow=$slow" \
    -f - >/dev/null 2>&1 <<'SQL' || { warn "could not report service levels"; return 0; }
select public.report_service_sample(:'minutes'::int, :'requests'::int, :'errors'::int,
  :'api'::int, :'quick'::int, nullif(:'p95'::int, -1), :'healthy'::int, :'slow'::int);
SQL
  echo "$now" >"$stamp"
  : >"$checks"
}
