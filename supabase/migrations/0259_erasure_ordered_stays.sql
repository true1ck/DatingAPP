-- Staff are told an erasure they order can't be undone, and the member could
-- still tap "Bring it back" until the nightly run. Also "1 dates moved".

create or replace function public.admin_erase_member(user_id uuid, reason text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_reason text := btrim(coalesce(admin_erase_member.reason, ''), E' \t\r\n');
  v_uid uuid := admin_erase_member.user_id;
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  if char_length(v_reason) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 500 characters.';
  elsif not exists (select 1 from public.profiles p where p.id = v_uid) then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  elsif public.is_staff_account(v_uid) then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Remove the staff role first.';
  end if;
  perform public.schedule_erasure(v_uid, now());
  -- Marked as already under way (as replay_erasures does): "can't be undone"
  -- means the member can't bring it back before the night's run.
  update public.profiles p set erasing_at = 'epoch' where p.id = v_uid;
  perform public.audit('staff', 'member_erasure_ordered', 'profile', v_uid::text,
    jsonb_build_object('reason', v_reason));
  return jsonb_build_object('hard_delete_on', (now() at time zone 'Asia/Kolkata')::date);
end $$;

create or replace function public.partner_days_close(first_day date, last_day date, reason text)
returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_partner uuid := public.require_partner();
  v_reason text := btrim(coalesce(partner_days_close.reason, ''));
  v_from date := partner_days_close.first_day;
  v_to date := partner_days_close.last_day;
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_days text;
  v_ids uuid[];
  v_id uuid;
  v_moved int;
  v_total int := 0;
  v_venue uuid;
  v_name text;
  v_event record;
  v_events int := 0;
begin
  if char_length(v_reason) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 500 characters.';
  elsif v_from is null or v_to is null or v_from < v_today or v_to < v_from
        or v_to - v_from > 30 then
    raise exception using errcode = 'P0001', message = 'invalid_days',
      detail = 'Choose the first and last day, from today, at most 31 days.';
  end if;
  v_days := case when v_from = v_to then to_char(v_from, 'FMDD Mon')
                 else to_char(v_from, 'FMDD Mon') || ' to ' || to_char(v_to, 'FMDD Mon') end;

  insert into public.cafe_closed_days (partner_id, day)
  select v_partner, v_from + n from generate_series(0, v_to - v_from) n
  on conflict do nothing;

  -- Somebody else's event can't go on there. A café's own is its own affair: it
  -- may well be closing its doors to everyone else for it.
  for v_event in
    select e.id, c.name as venue
    from public.closed_day_events(v_partner, v_from, v_to) e
    join public.venues c on c.id = e.venue_id
    where e.partner_id <> v_partner and e.venue_shut_at is null
    order by e.starts_at, e.id
  loop
    update public.events e set venue_shut_at = now(), shut_cleared = '{}'
    where e.id = v_event.id;
    perform public.notify_host(v_event.id, 'event_cafe_closed',
      format('%s is closed on %s.', v_event.venue, v_days));
    perform public.alert_event_held(v_event.id,
      format('%s is closed on %s', v_event.venue, v_days));
    perform public.audit('partner', 'event_venue_closed', 'event', v_event.id::text,
      jsonb_build_object('reason', v_reason));
    v_events := v_events + 1;
  end loop;

  select array_agg(s.id order by s.starts_at, s.id) into v_ids
  from public.venue_slots s
  join public.venues c on c.id = s.venue_id and c.partner_id = v_partner
  where s.cancelled_at is null and s.starts_at > now()
    and (s.starts_at at time zone 'Asia/Kolkata')::date between v_from and v_to;
  if v_ids is null then
    return jsonb_strip_nulls(jsonb_build_object('times', 0, 'dates_moved', 0,
      'events', nullif(v_events, 0)));
  end if;

  -- Introductions and dates before the slots, the order everything else uses.
  perform 1 from public.introductions i
  where i.id in (select d.intro_id from public.dates d where d.slot_id = any (v_ids))
  order by i.id for update;
  perform 1 from public.dates d where d.slot_id = any (v_ids) order by d.id for update;
  -- All off sale before any date moves, so none is offered a day that is closing.
  update public.venue_slots s set cancelled_at = now() where s.id = any (v_ids);

  foreach v_id in array v_ids loop
    v_moved := public.withdraw_slot(v_id);
    v_total := v_total + v_moved;
    perform public.audit('partner', 'slot_cancelled', 'venue_slot', v_id::text,
      jsonb_build_object('reason', v_reason, 'dates_moved', v_moved));
  end loop;

  select c.id, c.name into v_venue, v_name
  from public.venue_slots s join public.venues c on c.id = s.venue_id
  where s.id = v_ids[1];
  -- One notice for staff, however many times it was. The reason stays in the record.
  perform public.raise_alert('cafe_cannot_host', 'warn',
    format('cafe_days:%s:%s:%s', v_partner, v_from, v_to),
    format('%s closed %s: %s times taken off, %s %s moved.', v_name, v_days,
      cardinality(v_ids), v_total, case when v_total = 1 then 'date' else 'dates' end),
    jsonb_build_object('venue_id', v_venue, 'slot_id', v_ids[1]));
  return jsonb_strip_nulls(jsonb_build_object('times', cardinality(v_ids), 'dates_moved', v_total,
    'events', nullif(v_events, 0)));
end $$;
