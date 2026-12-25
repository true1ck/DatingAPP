# shellcheck shell=bash
# `mila travel-times`: fetch real area-to-area times now, rather than at the
# next monthly import (supabase/functions/travel-times).

cmd_travel_times() {
  local before latest i saved missed problem
  [ -n "$(cfg GOOGLE_ROUTES_API_KEY)$(cfg OLA_MAPS_API_KEY)" ] ||
    die "set a key first: sudo mila config set GOOGLE_ROUTES_API_KEY (or OLA_MAPS_API_KEY)"
  before=$(sql_value "select coalesce(max(id), 0) from public.travel_imports")
  sql_value "select public.invoke_edge_function('travel-times')" >/dev/null
  say "Asking the map provider for every pair of areas in each city..."
  for i in $(seq 1 90); do
    latest=$(sql_value "select id || ' ' || saved || ' ' || missed || ' ' || coalesce(error, '')
      from public.travel_imports where id > $before order by id desc limit 1")
    [ -z "$latest" ] || break
    sleep 2
  done
  [ -n "$latest" ] || die "no answer after $((i * 2)) seconds: see sudo mila logs functions"
  read -r _ saved missed problem <<<"$latest"
  [ -z "$problem" ] || die "the import failed ($problem): $saved times saved. Check the key, then run it again"
  say "Saved $saved travel times ($missed pairs without a route, left as they were)."
}
