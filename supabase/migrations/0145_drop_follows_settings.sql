-- The drop happens when the settings say it does. drop_weekday and drop_time
-- used to change only what members were told: the jobs that start the run, hold
-- what nobody reviewed and send the rest stayed on Thursday 19:30 and 20:00.
--
-- From here on every one of them reads the settings, and a week (Monday to
-- Sunday) that has had its round gets no second one when the day is changed
-- part way through it.

create function public.drop_at(p_date date) returns timestamptz
language sql stable security definer set search_path = '' as $$
  select (p_date + (public.cfg('drop_time') #>> '{}')::time) at time zone 'Asia/Kolkata';
$$;

-- Whether another round has already gone out in that week, or within four days:
-- a Sunday round and a Monday one are two weeks but not two rounds' worth.
create function public.drop_week_taken(p_city text, p_date date) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.match_runs r
    where r.city_code = p_city and r.kind in ('weekly', 'manual') and r.status = 'sent'
      and coalesce(r.params ->> 'test', '') <> 'true'
      and r.week_start <> p_date
      and (date_trunc('week', r.week_start::timestamp) = date_trunc('week', p_date::timestamp)
           or abs(r.week_start - p_date) < 4));
$$;

-- The date of a city's next round: the next drop day whose time is still
-- ahead, in a week that hasn't had one. The engine, the jobs, Match review and
-- the app all ask this.
create function public.weekly_drop_date(p_city text, p_now timestamptz default now())
returns date
language plpgsql stable security definer set search_path = '' as $$
declare
  v_local timestamp := p_now at time zone 'Asia/Kolkata';
  v_day int := (public.cfg('drop_weekday') #>> '{}')::int;
  v_date date := v_local::date + ((v_day - extract(isodow from v_local)::int + 7) % 7);
begin
  if public.drop_at(v_date) <= p_now then
    v_date := v_date + 7;
  end if;
  while public.drop_week_taken(p_city, v_date) loop
    v_date := v_date + 7;
  end loop;
  return v_date;
end $$;
grant execute on function public.weekly_drop_date(text, timestamptz) to mila_engine;

-- What a member is told, for their own city.
create or replace function public.next_drop_at(p_now timestamptz default now())
returns timestamptz
language sql stable security definer set search_path = '' as $$
  select public.drop_at(public.weekly_drop_date(
    (select p.city_code from public.profiles p where p.id = auth.uid()), p_now));
$$;

---------------------------------------------------------------------------
-- Cut-off and send
---------------------------------------------------------------------------
-- With no arguments both still mean "today's runs, now".
drop function public.hold_unreviewed_pairs();
create function public.hold_unreviewed_pairs(
  p_day date default null, p_ready_by timestamptz default 'infinity'
) returns int
language plpgsql security definer set search_path = '' as $$
declare v_run record; v_held int; v_total int := 0;
begin
  for v_run in
    select r.id from public.match_runs r
    where r.kind in ('weekly', 'manual') and r.status in ('proposed', 'approved')
      and r.week_start = coalesce(p_day, (now() at time zone 'Asia/Kolkata')::date)
      and coalesce(r.finished_at, r.started_at) < p_ready_by
  loop
    update public.introductions set status = 'held'
    where run_id = v_run.id and status = 'proposed';
    get diagnostics v_held = row_count;
    if v_held > 0 then
      perform public.audit('system', 'drop_unreviewed', 'match_run', v_run.id::text,
        jsonb_build_object('held', v_held));
      v_total := v_total + v_held;
    end if;
  end loop;
  return v_total;
end $$;

drop function public.send_due_drops();
create function public.send_due_drops(
  p_day date default null, p_ready_by timestamptz default 'infinity'
) returns void
language plpgsql security definer set search_path = '' as $$
declare v_run record;
begin
  for v_run in
    select r.id from public.match_runs r
    where r.kind in ('weekly', 'manual') and r.status in ('proposed', 'approved')
      and r.week_start = coalesce(p_day, (now() at time zone 'Asia/Kolkata')::date)
      and coalesce(r.finished_at, r.started_at) <= p_ready_by
      and not (r.kind = 'weekly' and public.drop_week_taken(r.city_code, r.week_start))
    order by r.kind = 'weekly', r.started_at
  loop
    perform public.send_drop(v_run.id);
  end loop;
end $$;

-- Every minute. Unreviewed pairs are held 30 minutes before the drop and the
-- approved ones go out at it. A run finished after either moment is left for a
-- reviewer, as before.
create function public.drop_clock(p_now timestamptz default now()) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_today date := (p_now at time zone 'Asia/Kolkata')::date;
  v_day date;
  v_at timestamptz;
begin
  -- Tomorrow too: a drop just after midnight is cut off the evening before.
  foreach v_day in array array[v_today, v_today + 1] loop
    v_at := public.drop_at(v_day);
    if p_now >= v_at - interval '30 minutes' then
      perform public.hold_unreviewed_pairs(v_day, v_at - interval '30 minutes');
    end if;
    if p_now >= v_at then
      perform public.send_due_drops(v_day, v_at);
    end if;
  end loop;
end $$;

---------------------------------------------------------------------------
-- The weekly run and the watches over it
---------------------------------------------------------------------------
-- Due from 21 hours before the drop until unreviewed pairs are held (Wednesday
-- 23:00 to Thursday 19:30 with the settings as they came).
create or replace function public.start_weekly_runs(p_now timestamptz default now()) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_week date;
  v_at timestamptz;
  v_city record;
  v_count int := 0;
begin
  for v_city in
    select c.code from public.cities c where c.weekly_matching_open order by c.code
  loop
    v_week := public.weekly_drop_date(v_city.code, p_now);
    v_at := public.drop_at(v_week);
    continue when p_now < v_at - interval '21 hours' or p_now >= v_at - interval '30 minutes'
      or exists (select 1 from public.match_runs r
                 where r.city_code = v_city.code and r.kind = 'weekly'
                   and r.week_start = v_week and r.status <> 'failed');
    if public.invoke_edge_function('engine-trigger',
         jsonb_build_object('kind', 'weekly', 'city_code', v_city.code)) is not null then
      v_count := v_count + 1;
    end if;
  end loop;
  return v_count;
end $$;

-- Drop day. In the half hour before the cut-off, a run that is missing or has
-- pairs nobody has looked at; from ten minutes after the drop, one that did not
-- go out. Test runs are ignored.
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
      select c.code, c.name, c.require_pair_review from public.cities c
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
        perform public.raise_alert('drop_run_missing', 'warn',
          format('drop_run_missing:%s:%s', v_city.code, v_date),
          format('No matching run for %s yet. The drop is due %s IST.',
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
    select c.code, c.name from public.cities c where c.weekly_matching_open order by c.code
  loop
    v_week := public.weekly_drop_date(v_city.code, p_now);
    v_at := public.drop_at(v_week);
    continue when p_now < v_at - interval '20 hours 30 minutes'
      or p_now >= v_at - interval '30 minutes'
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

create or replace function public.admin_week_run(city_code text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_week date;
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  v_week := public.weekly_drop_date(admin_week_run.city_code);
  return jsonb_build_object('week_start', v_week, 'run_id', (
    select r.id from public.match_runs r
    where r.city_code = admin_week_run.city_code and r.kind = 'weekly'
      and r.week_start = v_week and r.status <> 'failed'));
end $$;

---------------------------------------------------------------------------
-- A change of day or time moves what is waiting to be sent
---------------------------------------------------------------------------
-- To the next drop whose cut-off is still ahead, so that a change never sends
-- or holds anything at once, and a round made this week is not left behind.
create function public.drop_runs_move() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_run record;
  v_date date;
begin
  for v_run in
    select r.id, r.city_code, r.kind, r.week_start from public.match_runs r
    where r.kind in ('weekly', 'manual') and r.status in ('running', 'proposed', 'approved')
      and r.week_start >= (now() at time zone 'Asia/Kolkata')::date
    order by r.started_at
    for update
  loop
    v_date := public.weekly_drop_date(v_run.city_code, now() + interval '30 minutes');
    continue when v_date = v_run.week_start
      or (v_run.kind = 'weekly' and exists (
        select 1 from public.match_runs o
        where o.city_code = v_run.city_code and o.kind = 'weekly' and o.week_start = v_date
          and o.status <> 'failed'));
    update public.match_runs set week_start = v_date where id = v_run.id;
    perform public.audit('system', 'drop_moved', 'match_run', v_run.id::text,
      jsonb_build_object('from', v_run.week_start, 'to', v_date));
  end loop;
  return null;
end $$;

create trigger app_config_drop_moves after update of value on public.app_config
  for each row
  when (new.key in ('drop_weekday', 'drop_time') and new.value is distinct from old.value)
  execute function public.drop_runs_move();

---------------------------------------------------------------------------
-- Schedule: often, and each job decides from the settings whether it is due.
---------------------------------------------------------------------------
select cron.unschedule('hold-unreviewed');
select cron.unschedule('send-drop');
select cron.unschedule('drop-watch-review');
select cron.unschedule('drop-watch-sent');
select cron.schedule('drop-clock', '* * * * *', 'select public.drop_clock()');
select cron.schedule('drop-watch', '*/10 * * * *', 'select public.drop_watch()');
