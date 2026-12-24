-- A matching run that fails, is killed or never starts is told to staff the
-- same day, not only when Thursday's drop is missing.
--
-- The engine writes its run as 'running' before it does any work and holds a
-- lock named after the run for as long as its connection lives. A run that
-- says 'running' with nobody holding that lock was stopped part way.

-- One open alert for a city's week (or for an event), however often it is
-- retried, closed by the run that succeeds.
create function public.match_run_told() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_week date := coalesce(new.week_start, (new.started_at at time zone 'Asia/Kolkata')::date);
  v_key text;
  v_city text;
begin
  -- A test run is staff trying the engine out, and they are watching it.
  if coalesce(new.params ->> 'test', '') = 'true' then
    return null;
  end if;
  v_key := case new.kind
    when 'event' then 'match_run_failed:event:' || coalesce(new.params ->> 'event_id', new.id::text)
    else format('match_run_failed:%s:%s:%s', new.city_code, new.kind, v_week)
  end;

  if new.kind = 'weekly' then
    perform public.resolve_alert(format('match_run_missing:%s:%s', new.city_code, v_week));
  end if;

  if new.status = 'failed' then
    select c.name into v_city from public.cities c where c.code = new.city_code;
    perform public.raise_alert('match_run_failed', 'warn', v_key,
      case new.kind
        when 'event' then format(
          'The introductions after an event in %s were not made: the matching run failed.', v_city)
        else format(
          'The %s matching run for %s failed. Start it again from the matching page.',
          new.kind, v_city)
      end,
      jsonb_build_object('city_code', new.city_code, 'run_id', new.id));
  elsif new.status in ('proposed', 'approved', 'sent') then
    perform public.resolve_alert(v_key);
    perform public.resolve_alert('match_run_slow:' || new.id);
  end if;
  return null;
end $$;

create trigger match_runs_told
  after insert or update of status on public.match_runs
  for each row execute function public.match_run_told();

-- Marks runs whose engine is gone, and notices a weekly run that never began.
-- Returns how many runs it marked as failed.
create function public.match_run_watch(p_now timestamptz default now()) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_local timestamp := p_now at time zone 'Asia/Kolkata';
  v_day int := extract(isodow from v_local);
  v_run record;
  v_city record;
  v_week date;
  v_stopped int := 0;
begin
  for v_run in
    select r.id, r.city_code, r.started_at, c.name
    from public.match_runs r join public.cities c on c.code = r.city_code
    where r.status = 'running'
    order by r.started_at
    for update of r skip locked
  loop
    if not exists (
      select 1 from pg_catalog.pg_locks l
      where l.locktype = 'advisory' and l.granted and l.objsubid = 2
        and l.database = (select d.oid from pg_catalog.pg_database d
                          where d.datname = current_database())
        and l.classid = hashtext('mila-run-alive')::oid
        and l.objid = hashtext(v_run.id::text)::oid) then
      update public.match_runs
      set status = 'failed', finished_at = p_now, error = 'stopped before it finished'
      where id = v_run.id;
      v_stopped := v_stopped + 1;
      -- The alert is closed by the next run; this one can no longer be slow.
      perform public.resolve_alert('match_run_slow:' || v_run.id);
    elsif v_run.started_at < p_now - interval '1 hour' then
      perform public.raise_alert('match_run_slow', 'warn', 'match_run_slow:' || v_run.id,
        format('A matching run for %s has been going for over an hour.', v_run.name),
        jsonb_build_object('city_code', v_run.city_code, 'run_id', v_run.id));
    end if;
  end loop;

  -- The database asks for the weekly run from 23:00 IST on Wednesday and every
  -- hour until 19:30 on Thursday. Half an hour in, there should be a record.
  if v_day = 3 and v_local::time >= time '23:30' then
    v_week := v_local::date + 1;
  elsif v_day = 4 and v_local::time < time '19:30' then
    v_week := v_local::date;
  end if;
  if v_week is not null then
    for v_city in
      select c.code, c.name from public.cities c
      where c.weekly_matching_open and not exists (
        select 1 from public.match_runs r
        where r.city_code = c.code and r.kind = 'weekly' and r.week_start = v_week)
      order by c.code
    loop
      perform public.raise_alert('match_run_missing', 'warn',
        format('match_run_missing:%s:%s', v_city.code, v_week),
        format('The weekly matching run for %s has not started. The drop is due on Thursday at 20:00 IST.',
               v_city.name),
        jsonb_build_object('city_code', v_city.code, 'week_start', v_week));
    end loop;
  end if;
  return v_stopped;
end $$;

select cron.schedule('match-run-watch', '*/5 * * * *', 'select public.match_run_watch()');
