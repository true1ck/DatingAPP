-- The overdue-drop watch as 0182 and 0190 each meant it: a missed run gets its
-- own later notice, and a city switched on after the cut-off gets none.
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

      -- Switched on after the cut-off: there was never a run to make.
      continue when v_runs = 0 and v_city.weekly_matching_since >= v_at - interval '30 minutes'
        and v_city.weekly_matching_since <= p_now;

      if v_runs = 0 and v_late then
        -- Its own notice, in place of the earlier one, which may have been taken.
        perform public.resolve_alert(format('drop_run_missing:%s:%s', v_city.code, v_date));
        perform public.raise_alert('drop_run_missing', 'warn',
          format('drop_run_missing:%s:%s:late', v_city.code, v_date),
          format('The %s drop was due %s IST and has not gone: there is no matching run. '
                 || 'Run it now.', v_city.name, public.format_when(v_at)),
          jsonb_build_object('city_code', v_city.code, 'week_start', v_date));
      elsif v_runs = 0 then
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
