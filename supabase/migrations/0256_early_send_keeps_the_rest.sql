-- "Send approved now" before the drop marked the run as sent, and the drop then
-- passed it by: a pair approved afterwards was never sent, and nobody was told.
-- Such a run now stays open until the drop has had its turn. The overview also
-- stops counting answered support messages as waiting.

-- Set once a send at or after the cut-off has happened.
alter table public.match_runs add column drop_done_at timestamptz;
update public.match_runs set drop_done_at = now()
where status = 'sent' and (week_start is null or public.drop_at(week_start) <= now());

drop function public.send_drop(uuid);
create function public.send_drop(p_run_id uuid, p_final boolean default true)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_run public.match_runs;
  v_window interval :=
    make_interval(hours => (public.cfg('intro_window_hours') #>> '{}')::int);
  v_sent uuid[];
  v_cancelled int;
  v_member record;
begin
  select * into v_run from public.match_runs r where r.id = p_run_id for update;
  if not found or v_run.status not in ('proposed', 'approved', 'sent') then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'No run to send.';
  end if;

  -- Anyone blocked, reported, banned or paused since the run is left out.
  update public.introductions i set status = 'cancelled'
  where i.run_id = p_run_id and i.status = 'approved' and (
    exists (select 1 from public.blocks k
            where (k.blocker_id, k.blocked_id) in ((i.a_id, i.b_id), (i.b_id, i.a_id)))
    or exists (select 1 from public.reports r
               where (r.reporter_id, r.reported_id) in ((i.a_id, i.b_id), (i.b_id, i.a_id)))
    or case when v_run.kind = 'event'
            then not (public.member_is_safe(i.a_id) and public.member_is_safe(i.b_id)
                      and public.has_core_consent(i.a_id) and public.has_core_consent(i.b_id))
            else not (public.in_matching_pool(i.a_id) and public.in_matching_pool(i.b_id))
       end);
  get diagnostics v_cancelled = row_count;

  with sent as (
    update public.introductions i
    set status = 'sent', sent_at = now(), expires_at = now() + v_window
    where i.run_id = p_run_id and i.status = 'approved'
    returning i.a_id, i.b_id
  )
  select coalesce(array_agg(distinct m.id), '{}') into v_sent
  from sent, lateral (values (sent.a_id), (sent.b_id)) as m(id);

  update public.profiles set last_intro_at = now() where id = any (v_sent);

  for v_member in select unnest(v_sent) as id loop
    perform public.enqueue_notification(v_member.id,
      case when v_run.kind = 'event' then 'event_match' else 'weekly_drop' end,
      jsonb_build_object('run_id', p_run_id), 'push');
  end loop;

  -- Eligible this week, but nothing to send: say so, once the week is settled.
  -- Not to someone whose pair was never looked at, because that wouldn't be true.
  if p_final and v_run.kind = 'weekly' and v_run.drop_done_at is null then
    for v_member in
      select pool.user_id as id from public.match_run_pool pool
      -- Nothing was looked for on behalf of someone who has not agreed.
      where pool.run_id = p_run_id and public.has_core_consent(pool.user_id) and not exists (
        select 1 from public.introductions i
        where pool.user_id in (i.a_id, i.b_id)
          and (i.sent_at > now() - interval '1 day'
            or (i.run_id = p_run_id and i.sent_at is not null)
            or (i.run_id = p_run_id and i.reviewed_by is null
                and i.status in ('proposed', 'held'))))
    loop
      perform public.enqueue_notification(v_member.id, 'no_strong_match',
        jsonb_build_object('run_id', p_run_id), 'in_app');
    end loop;
  end if;

  update public.match_runs
  set status = 'sent', drop_done_at = case when p_final then coalesce(drop_done_at, now())
                                     else drop_done_at end
  where id = p_run_id;
  perform public.audit('system', 'drop_sent', 'match_run', p_run_id::text,
    jsonb_build_object('members', cardinality(v_sent), 'cancelled', v_cancelled));
  return jsonb_build_object('members', cardinality(v_sent), 'cancelled', v_cancelled);
end $$;
grant execute on function public.send_drop(uuid, boolean) to service_role, mila_engine;

create or replace function public.admin_send_drop(run_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform public.require_match_reviewer();
  if not exists (
    select 1 from public.match_runs r where r.id = admin_send_drop.run_id
      and r.week_start >= (now() at time zone 'Asia/Kolkata')::date - 2) then
    raise exception using errcode = 'P0001', message = 'stale_run',
      detail = 'That run is too old to send. Make a new one.';
  end if;
  perform public.audit('staff', 'drop_send_requested', 'match_run', run_id::text);
  -- Sent before the cut-off, the week stays open: the drop still sends what is
  -- approved later, and only then is anyone told there is nothing for them.
  return public.send_drop(run_id, coalesce(
    (select now() >= public.drop_at(r.week_start) - interval '30 minutes'
     from public.match_runs r where r.id = admin_send_drop.run_id), true));
end $$;

create or replace function public.hold_unreviewed_pairs(
  p_day date default null, p_ready_by timestamptz default 'infinity'
) returns int
language plpgsql security definer set search_path = '' as $$
declare v_run record; v_held int; v_total int := 0;
begin
  for v_run in
    select r.id from public.match_runs r
    where r.kind in ('weekly', 'manual') and (r.status in ('proposed', 'approved')
           or (r.status = 'sent' and r.drop_done_at is null))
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

create or replace function public.send_due_drops(
  p_day date default null, p_ready_by timestamptz default 'infinity'
) returns void
language plpgsql security definer set search_path = '' as $$
declare v_run record;
begin
  for v_run in
    select r.id from public.match_runs r
    where r.kind in ('weekly', 'manual') and (r.status in ('proposed', 'approved')
           or (r.status = 'sent' and r.drop_done_at is null))
      and r.week_start = coalesce(p_day, (now() at time zone 'Asia/Kolkata')::date)
      and coalesce(r.finished_at, r.started_at) <= p_ready_by
      and not (r.kind = 'weekly' and public.drop_week_taken(r.city_code, r.week_start))
    order by r.kind = 'weekly', r.started_at
  loop
    perform public.send_drop(v_run.id);
  end loop;
end $$;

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
             count(*) filter (where r.status in ('running', 'proposed', 'approved')
               -- Sent early, with pairs approved since and still waiting.
               or (r.status = 'sent' and r.drop_done_at is null and exists (
                   select 1 from public.introductions i
                   where i.run_id = r.id and i.status = 'approved')))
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

CREATE OR REPLACE FUNCTION public.admin_home()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_staff uuid := public.require_staff(null);
  v_day interval := interval '24 hours';
  v_queues jsonb := '[]'::jsonb;
  v_times timestamptz[];
  v_late int;
begin
  if public.is_staff(array['owner', 'reviewer']::public.staff_role[]) then
    select coalesce(array_agg(p.profile_submitted_at), '{}'),
           count(*) filter (where p.profile_submitted_at < now() - v_day)
    into v_times, v_late
    from public.profiles p
    where p.onboarding_state = 'profile_submitted' and p.id <> v_staff;
    v_queues := v_queues || public.queue_summary('review', v_times, v_late);

    select coalesce(array_agg(m.created_at), '{}'),
           count(*) filter (where m.created_at < now() - v_day)
    into v_times, v_late
    from public.moderation_queue m
    join public.profiles p on p.id = m.user_id
    where m.status = 'pending' and p.onboarding_state <> 'profile_submitted'
      and m.user_id <> v_staff;
    v_queues := v_queues || public.queue_summary('moderation', v_times, v_late);

    select coalesce(array_agg(i.created_at), '{}') into v_times
    from public.introductions i where i.status in ('proposed', 'held');
    v_queues := v_queues || public.queue_summary('pairs', v_times, 0);

    select coalesce(array_agg(e.submitted_at), '{}'),
           count(*) filter (where e.submitted_at < now() - interval '48 hours')
    into v_times, v_late
    from public.events e
    where e.submitted_at is not null and e.approved_at is null and e.cancelled_at is null
      and e.starts_at > now();
    v_queues := v_queues || public.queue_summary('events', v_times, v_late);
  end if;

  if public.is_staff(array['owner', 'safety']::public.staff_role[]) then
    select coalesce(array_agg(coalesce(v.selfie_at, v.created_at)), '{}'),
           count(*) filter (
             where coalesce(v.selfie_at, v.created_at) < now() - interval '48 hours')
    into v_times, v_late
    from public.verifications v
    join public.profiles p on p.id = v.user_id
      and p.onboarding_state not in ('banned', 'deleted')
    where v.status = 'pending' and v.step = 'call' and v.user_id <> v_staff;
    v_queues := v_queues || public.queue_summary('verification', v_times, v_late);

    select coalesce(array_agg(x.at), '{}'), count(*) filter (where x.respond_by < now())
    into v_times, v_late
    from (
      select r.created_at as at, r.respond_by from public.reports r
      where r.status in ('open', 'in_review')
      union all
      select c.escalated_at, c.respond_by from public.date_checkins c
      where c.escalated_at is not null and c.resolved_at is null
    ) as x;
    v_queues := v_queues || public.queue_summary('safety', v_times, v_late);
  end if;

  if public.is_staff(array['owner', 'support']::public.staff_role[]) then
    select coalesce(array_agg(x.at), '{}'), count(*) filter (where x.late)
    into v_times, v_late
    from (
      select q.created_at as at, coalesce(q.respond_by < now(), false) as late
      from public.support_requests q where q.status = 'open' and q.respond_by is not null
      union all
      -- Copies are made by themselves; one that is still waiting needs a person.
      select d.requested_at, true from public.data_requests d
      where d.kind = 'export' and d.status in ('pending', 'processing', 'failed')
        and d.requested_at < now() - interval '1 hour'
        and d.requested_at > now() - interval '30 days'
    ) as x;
    v_queues := v_queues || public.queue_summary('data_requests', v_times, v_late);
  elsif public.is_staff(array['safety']::public.staff_role[]) then
    -- What safety staff answer in the support inbox, when there is any.
    select coalesce(array_agg(q.created_at), '{}'),
           count(*) filter (where q.respond_by < now())
    into v_times, v_late
    from public.support_requests q
    where q.status = 'open' and q.respond_by is not null
      and public.support_is_safety_matter(q.id);
    if cardinality(v_times) > 0 then
      v_queues := v_queues || public.queue_summary('support', v_times, v_late);
    end if;
  end if;

  return jsonb_build_object(
    'queues', v_queues,
    'alerts', coalesce((
      select jsonb_agg(jsonb_build_object('id', a.id, 'kind', a.kind, 'severity', a.severity,
               'text', a.text, 'at', a.created_at) order by a.severity, a.created_at)
      from public.ops_alerts a where a.resolved_at is null and a.acked_at is null),
      '[]'::jsonb));
end $function$;
