-- A city switched on after a round's cut-off could never have had that round, so
-- the watches raised an alarm about it the moment it was opened. They now know
-- since when a city has had weekly introductions.

alter table public.cities add column weekly_matching_since timestamptz;

create function public.cities_matching_since() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.weekly_matching_since := now();
  return new;
end $$;
create trigger cities_matching_since before update of weekly_matching_open on public.cities
  for each row when (new.weekly_matching_open and not old.weekly_matching_open)
  execute function public.cities_matching_since();

-- As in 0145, but for a city switched on too late, and the words once the drop's
-- time has passed.
create or replace function public.drop_watch(p_now timestamptz default now()) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_today date := (p_now at time zone 'Asia/Kolkata')::date;
  v_weekday int := (public.cfg('drop_weekday') #>> '{}')::int;
  v_date date;
  v_at timestamptz;
  v_late boolean;
  v_city record;
  v_runs int;
  v_unsent int;
  v_unreviewed int;
begin
  foreach v_date in array array[v_today, v_today + 1] loop
    continue when extract(isodow from v_date)::int <> v_weekday;
    v_at := public.drop_at(v_date);
    if p_now >= v_at - interval '60 minutes' and p_now < v_at - interval '30 minutes' then
      v_late := false;
    elsif p_now >= v_at + interval '10 minutes' and p_now < v_at + interval '40 minutes' then
      v_late := true;
    else
      continue;
    end if;

    for v_city in
      select c.code, c.name, c.require_pair_review, c.weekly_matching_since from public.cities c
      where c.weekly_matching_open and not public.drop_week_taken(c.code, v_date)
      order by c.code
    loop
      select count(*) filter (where r.status <> 'failed'),
             count(*) filter (where r.status in ('running', 'proposed', 'approved'))
        into v_runs, v_unsent
      from public.match_runs r
      where r.city_code = v_city.code and r.kind in ('weekly', 'manual')
        and r.week_start = v_date and coalesce(r.params ->> 'test', '') <> 'true';

      if v_runs = 0 then
        -- Switched on after the cut-off: there was never a run to make.
        continue when v_city.weekly_matching_since >= v_at - interval '30 minutes'
          and v_city.weekly_matching_since <= p_now;
        perform public.raise_alert('drop_run_missing', 'warn',
          format('drop_run_missing:%s:%s', v_city.code, v_date),
          format(case when v_late
                   then 'No matching run for %s was made, so the drop due %s IST was missed.'
                   else 'No matching run for %s yet. The drop is due %s IST.' end,
                 v_city.name, public.format_when(v_at)),
          jsonb_build_object('city_code', v_city.code, 'week_start', v_date));
      elsif v_late and v_unsent > 0 then
        perform public.raise_alert('drop_not_sent', 'warn',
          format('drop_not_sent:%s:%s', v_city.code, v_date),
          format('The %s drop has not been sent. Send it from the matching page.', v_city.name),
          jsonb_build_object('city_code', v_city.code, 'week_start', v_date));
      elsif not v_late and v_city.require_pair_review then
        select count(*) into v_unreviewed
        from public.introductions i join public.match_runs r on r.id = i.run_id
        where r.city_code = v_city.code and r.week_start = v_date and i.status = 'proposed'
          and coalesce(r.params ->> 'test', '') <> 'true';
        if v_unreviewed > 0 then
          perform public.raise_alert('drop_unreviewed', 'warn',
            format('drop_unreviewed:%s:%s', v_city.code, v_date),
            format('%s pairs in %s are not reviewed. They are held %s IST.', v_unreviewed,
                   v_city.name, public.format_when(v_at - interval '30 minutes')),
            jsonb_build_object('city_code', v_city.code, 'week_start', v_date,
                               'pairs', v_unreviewed));
        end if;
      end if;
    end loop;
  end loop;
end $$;

-- As in 0145, but a city just switched on is given the hourly job's turn first.
create or replace function public.match_run_watch(p_now timestamptz default now()) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_run record;
  v_city record;
  v_week date;
  v_at timestamptz;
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

  -- The database asks for the weekly run from 21 hours before the drop and
  -- every hour until the cut-off. Half an hour in, there should be a record.
  for v_city in
    select c.code, c.name, c.weekly_matching_since from public.cities c
    where c.weekly_matching_open order by c.code
  loop
    v_week := public.weekly_drop_date(v_city.code, p_now);
    v_at := public.drop_at(v_week);
    continue when p_now < v_at - interval '20 hours 30 minutes'
      or p_now >= v_at - interval '30 minutes'
      or (v_city.weekly_matching_since > p_now - interval '90 minutes'
          and v_city.weekly_matching_since <= p_now)
      or exists (select 1 from public.match_runs r
                 where r.city_code = v_city.code and r.kind = 'weekly' and r.week_start = v_week);
    perform public.raise_alert('match_run_missing', 'warn',
      format('match_run_missing:%s:%s', v_city.code, v_week),
      format('The weekly matching run for %s has not started. The drop is due %s IST.',
             v_city.name, public.format_when(v_at)),
      jsonb_build_object('city_code', v_city.code, 'week_start', v_week));
  end loop;
  return v_stopped;
end $$;
