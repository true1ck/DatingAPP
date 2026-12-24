-- A café closing a day looked at first-date times only: another host's event
-- there that day stayed listed and open to bookings, and nobody was told. The
-- café now sees it before it says yes. The event takes no new names, its host is
-- mailed and staff are told to cancel it or let it go on. Nothing is cancelled
-- by itself: a wrong date must not cancel somebody else's evening.

alter table public.events add column venue_shut_at timestamptz;

-- A new place or day is a new question.
create function public.events_venue_shut() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.venue_id is distinct from old.venue_id or new.starts_at is distinct from old.starts_at
  then
    new.venue_shut_at := null;
  end if;
  if new.cancelled_at is not null
     or (new.venue_shut_at is null and old.venue_shut_at is not null) then
    perform public.resolve_alert('cafe_closed_event:' || new.id);
  end if;
  return new;
end $$;
create trigger events_venue_shut
  before update of venue_id, starts_at, venue_shut_at, cancelled_at on public.events
  for each row execute function public.events_venue_shut();

-- Events sent in or listed at a partner's places on any of those days.
create function public.closed_day_events(p_partner_id uuid, p_from date, p_to date)
returns setof public.events
language sql stable security definer set search_path = '' as $$
  select e.* from public.events e
  join public.venues c on c.id = e.venue_id and c.partner_id = p_partner_id
  where e.cancelled_at is null and e.ends_at > now()
    and (e.approved_at is not null or e.submitted_at is not null)
    and (e.starts_at at time zone 'Asia/Kolkata')::date <= p_to
    -- One that ends at midnight is not on the next day.
    and ((e.ends_at - interval '1 minute') at time zone 'Asia/Kolkata')::date >= p_from;
$$;

-- As before (0135), with the events on those days.
create or replace function public.partner_days_preview(first_day date, last_day date)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_partner uuid := public.require_partner();
  v_from date := partner_days_preview.first_day;
  v_to date := partner_days_preview.last_day;
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_out jsonb;
begin
  -- The days `partner_days_close` takes.
  if v_from is null or v_to is null or v_from < v_today or v_to < v_from
     or v_to - v_from > 30 then
    raise exception using errcode = 'P0001', message = 'invalid_days',
      detail = 'Choose the first and last day, from today, at most 31 days.';
  end if;
  select jsonb_build_object('times', count(distinct s.id),
    'booked', count(d.id) filter (where d.status = 'booked'),
    'being_booked', count(d.id) filter (where d.status in ('pending_slot', 'pending_payment')))
  into v_out
  from public.venue_slots s
  join public.venues c on c.id = s.venue_id and c.partner_id = v_partner
  left join public.dates d on d.slot_id = s.id
    and d.status in ('pending_slot', 'pending_payment', 'booked')
  where s.cancelled_at is null and s.starts_at > now()
    and (s.starts_at at time zone 'Asia/Kolkata')::date between v_from and v_to;
  return v_out || jsonb_strip_nulls(jsonb_build_object('events', (
    select jsonb_agg(jsonb_build_object('event_id', e.id, 'title', e.title, 'host', h.name,
             'venue', c.name, 'starts_at', e.starts_at, 'ends_at', e.ends_at,
             'own', e.partner_id = v_partner) order by e.starts_at, e.id)
    from public.closed_day_events(v_partner, v_from, v_to) e
    join public.partners h on h.id = e.partner_id
    join public.venues c on c.id = e.venue_id)));
end $$;

insert into public.notification_templates (kind, channel, title, body, route, category, critical)
values
  ('event_cafe_closed', 'email', 'The café is closed: {title}',
   '{note} "{title}" takes no new names for now. Move it to another café or day, or cancel '
   || 'it. We have been told too and will be in touch. {url}', null, 'events', false),
  ('event_cafe_open', 'email', 'Taking names again: {title}',
   '"{title}" is taking names again. {url}', null, 'events', false);

-- As before (0108), with the other hosts' events on those days.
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

  -- Somebody else's event can't go on there. A café's own is its own affair: it
  -- may well be closing its doors to everyone else for it.
  for v_event in
    select e.id, e.title, e.starts_at, h.name as host, c.id as venue_id, c.name as venue
    from public.closed_day_events(v_partner, v_from, v_to) e
    join public.partners h on h.id = e.partner_id
    join public.venues c on c.id = e.venue_id
    where e.partner_id <> v_partner and e.venue_shut_at is null
    order by e.starts_at, e.id
  loop
    update public.events e set venue_shut_at = now() where e.id = v_event.id;
    perform public.notify_host(v_event.id, 'event_cafe_closed',
      format('%s is closed on %s.', v_event.venue, v_days));
    perform public.raise_alert('cafe_event_clash',
      case when v_event.starts_at < now() + interval '48 hours' then 'p0' else 'warn' end,
      'cafe_closed_event:' || v_event.id,
      format('%s is closed on %s, when "%s" by %s is listed there. It takes no new names: '
        || 'ring the host, then cancel it or let it take names again.',
        v_event.venue, v_days, v_event.title, v_event.host),
      jsonb_build_object('event_id', v_event.id, 'venue_id', v_event.venue_id));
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
    format('%s closed %s: %s times taken off, %s dates moved.', v_name, v_days,
      cardinality(v_ids), v_total),
    jsonb_build_object('venue_id', v_venue, 'slot_id', v_ids[1]));
  return jsonb_strip_nulls(jsonb_build_object('times', cardinality(v_ids), 'dates_moved', v_total,
    'events', nullif(v_events, 0)));
end $$;

-- Staff, once they have heard from the café and the host: it goes ahead.
create function public.admin_event_venue_open(event_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare v_event public.events;
begin
  perform public.require_staff(array['owner', 'reviewer', 'safety']::public.staff_role[]);
  select * into v_event from public.events e
  where e.id = admin_event_venue_open.event_id for update;
  if v_event.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such event.';
  elsif v_event.venue_shut_at is null or v_event.cancelled_at is not null then
    return;
  end if;
  update public.events e set venue_shut_at = null where e.id = v_event.id;
  perform public.notify_host(v_event.id, 'event_cafe_open');
  perform public.audit('staff', 'event_venue_opened', 'event', v_event.id::text);
  perform public.promote_waitlist(v_event.id);
end $$;
grant execute on function public.admin_event_venue_open(uuid) to authenticated;

-- As before (0025); nobody moves up into a place that may not happen.
create or replace function public.promote_waitlist(p_event_id uuid, p_now timestamptz default now())
returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_event public.events;
  v_row record;
  v_count int := 0;
begin
  select * into v_event from public.events e where e.id = p_event_id;
  if v_event.approved_at is null or v_event.cancelled_at is not null
     or v_event.venue_shut_at is not null
     or v_event.starts_at <= p_now or not public.partner_is_live(v_event.partner_id) then
    return 0;
  end if;
  for v_row in
    select r.user_id, p.gender, r.waitlisted_at
    from public.event_rsvps r join public.profiles p on p.id = r.user_id
    where r.event_id = p_event_id and r.status = 'waitlisted'
    order by r.waitlisted_at, r.created_at, r.user_id
  loop
    continue when not public.member_can_attend(v_row.user_id)
      or not public.event_has_room(v_event, v_row.gender, p_now);
    update public.event_rsvps r set status = 'going', waitlisted_at = null
    where r.event_id = p_event_id and r.user_id = v_row.user_id;
    perform public.enqueue_notification(v_row.user_id, 'event_spot', jsonb_build_object(
      'event_id', p_event_id, 'title', v_event.title,
      'dedupe', p_event_id::text || ':' || extract(epoch from v_row.waitlisted_at)::text));
    v_count := v_count + 1;
  end loop;
  return v_count;
end $$;

-- As before (0025), taking no new names for a day the café has closed.
create or replace function public.rsvp_event(event_id uuid, going boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_member();
  v_going boolean := coalesce(rsvp_event.going, false);
  v_event public.events;
  v_rsvp public.event_rsvps;
  v_member public.profiles;
  v_age int;
  v_status text;
begin
  select * into v_event from public.events e where e.id = rsvp_event.event_id for update;
  if v_event.id is null or not public.event_for_member(v_event, v_uid) then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'That event isn''t available.';
  end if;
  select * into v_rsvp from public.event_rsvps r
  where r.event_id = v_event.id and r.user_id = v_uid for update;

  if not v_going then
    if v_rsvp.status in ('going', 'waitlisted') and v_rsvp.checked_in_at is null then
      if v_event.starts_at <= now() then
        raise exception using errcode = 'P0001', message = 'too_late',
          detail = 'The event has started.';
      end if;
      update public.event_rsvps r set status = 'cancelled', waitlisted_at = null
      where r.event_id = v_event.id and r.user_id = v_uid;
      delete from public.notifications n
      where n.user_id = v_uid and n.sent_at is null
        and n.kind in ('event_reminder', 'event_spot')
        and n.payload ->> 'event_id' = v_event.id::text;
      perform public.promote_waitlist(v_event.id);
    end if;
    return public.event_json(v_event.id, v_uid);
  end if;

  perform public.require_consented_member();
  if v_event.cancelled_at is not null then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'This event was cancelled.';
  end if;
  if v_rsvp.status = 'going' then
    return public.event_json(v_event.id, v_uid);
  end if;
  if not public.partner_is_live(v_event.partner_id) or v_event.venue_shut_at is not null then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'That event isn''t taking new names.';
  end if;
  if v_event.starts_at <= now() then
    raise exception using errcode = 'P0001', message = 'too_late',
      detail = 'The event has started.';
  end if;
  select * into v_member from public.profiles p where p.id = v_uid;
  if not public.member_can_attend(v_uid) or v_member.city_code <> v_event.city_code then
    raise exception using errcode = 'P0001', message = 'not_eligible',
      detail = case when v_member.paused_at is not null or v_member.onboarding_state = 'paused'
        then 'Turn your profile back on to join events.'
        else 'You can''t join events at the moment.' end;
  end if;
  v_age := date_part('year',
    age((v_event.starts_at at time zone 'Asia/Kolkata')::date, v_member.birth_date));
  if v_age < coalesce(v_event.age_min, 0) or v_age > coalesce(v_event.age_max, 200) then
    raise exception using errcode = 'P0001', message = 'age_out_of_range',
      detail = 'This event is for another age group.';
  end if;

  -- Whoever is already waiting and now fits goes first.
  perform public.promote_waitlist(v_event.id);
  select r.status into v_status from public.event_rsvps r
  where r.event_id = v_event.id and r.user_id = v_uid;
  if v_status is null or v_status = 'cancelled' then
    v_status := case when public.event_has_room(v_event, v_member.gender)
                     then 'going' else 'waitlisted' end;
    insert into public.event_rsvps as r (event_id, user_id, status, waitlisted_at)
    values (v_event.id, v_uid, v_status,
            case when v_status = 'waitlisted' then clock_timestamp() end)
    on conflict (event_id, user_id) do update
      set status = excluded.status, waitlisted_at = excluded.waitlisted_at;
  end if;
  return public.event_json(v_event.id, v_uid);
end $$;

-- As before (0028), saying when the café has closed the day.
create or replace function public.partner_event_json(p_event_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'event_id', e.id,
    'title', e.title,
    'description', e.description,
    'image_path', e.image_path,
    'starts_at', e.starts_at,
    'ends_at', e.ends_at,
    'venue_id', e.venue_id,
    'venue_name', (select v.name from public.venues v where v.id = e.venue_id),
    'venue_shut', e.venue_shut_at is not null and e.cancelled_at is null,
    'capacity', e.capacity,
    'age_min', e.age_min,
    'age_max', e.age_max,
    'target_women_share', e.target_women_share,
    'price_paise', e.price_paise,
    'status', case
      when e.cancelled_at is not null then 'cancelled'
      when e.approved_at is not null then
        case when e.ends_at <= now() then 'past' else 'live' end
      when e.submitted_at is not null and e.starts_at > now() then 'waiting_approval'
      else 'draft' end,
    'review_note', e.review_note,
    'change', case when e.pending_change is not null and e.cancelled_at is null
                    and e.starts_at > now() then
      e.pending_change || jsonb_build_object(
        'status', case when e.pending_submitted_at is not null then 'waiting_approval'
                       else 'draft' end,
        'venue_name', (select v.name from public.venues v
                       where v.id = (e.pending_change ->> 'venue_id')::uuid)) end,
    'counts', jsonb_build_object(
      'going', g.going,
      'waitlisted', g.waitlisted,
      'checked_in', g.checked_in,
      -- Below five guests a split would say who is what.
      'women', case when g.going >= 5 then g.women end,
      'men', case when g.going >= 5 then g.men end,
      'nonbinary', case when g.going >= 5 then g.nonbinary end),
    'picks', case when e.approved_at is not null and e.cancelled_at is null
                   and e.picks_close_at <= now() then jsonb_build_object(
      'made', (select count(distinct k.picker_id) from public.event_picks k
               where k.event_id = e.id),
      'mutual', case when g.checked_in >= 5 then (
        select count(*) from public.event_picks k
        join public.event_picks o on o.event_id = k.event_id and o.picker_id = k.picked_id
          and o.picked_id = k.picker_id
        where k.event_id = e.id and k.picker_id < k.picked_id) end) end)
  from public.events e
  cross join lateral (
    select count(*) filter (where r.status = 'going')::int as going,
           count(*) filter (where r.status = 'waitlisted')::int as waitlisted,
           count(*) filter (where r.checked_in_at is not null)::int as checked_in,
           count(*) filter (where r.status = 'going' and p.gender = 'woman')::int as women,
           count(*) filter (where r.status = 'going' and p.gender = 'man')::int as men,
           count(*) filter (where r.status = 'going' and p.gender = 'nonbinary')::int as nonbinary
    from public.event_rsvps r join public.profiles p on p.id = r.user_id
    where r.event_id = e.id) g
  where e.id = p_event_id;
$$;

-- As before (0136).
create or replace function public.partner_place_events() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_partner uuid := public.require_partner();
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object('event_id', e.id, 'title', e.title, 'host', h.name,
             'venue', c.name, 'starts_at', e.starts_at, 'ends_at', e.ends_at,
             'capacity', e.capacity, 'venue_shut', e.venue_shut_at is not null)
             order by e.starts_at, e.id)
    from public.events e
    join public.venues c on c.id = e.venue_id and c.partner_id = v_partner
    join public.partners h on h.id = e.partner_id
    where e.partner_id <> v_partner and e.approved_at is not null and e.cancelled_at is null
      and e.ends_at > now()), '[]'::jsonb);
end $$;

-- As before (0028).
create or replace function public.admin_events(city_code text default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.require_staff(array['owner', 'reviewer', 'safety']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'event_id', e.id, 'title', e.title, 'city_code', e.city_code,
             'host', (select jsonb_build_object('id', p.id, 'name', p.name)
                      from public.partners p where p.id = e.partner_id),
             'venue_name', (select v.name from public.venues v where v.id = e.venue_id),
             'venue_shut', e.venue_shut_at is not null,
             'starts_at', e.starts_at, 'ends_at', e.ends_at, 'capacity', e.capacity,
             'going', (select count(*) from public.event_rsvps r
                       where r.event_id = e.id and r.status = 'going'),
             'waitlisted', (select count(*) from public.event_rsvps r
                            where r.event_id = e.id and r.status = 'waitlisted'),
             'change_waiting', e.pending_submitted_at is not null,
             'is_test', e.is_test)
           order by e.starts_at, e.id)
    from public.events e
    where e.approved_at is not null and e.cancelled_at is null and e.ends_at > now()
      and (admin_events.city_code is null or e.city_code = admin_events.city_code)),
    '[]'::jsonb);
end $$;

-- As before (0133), with the new kind: those who decide about events.
create or replace function public.alert_roles(p_kind text, p_severity text)
returns public.staff_role[]
language sql immutable set search_path = '' as $$
  select case
    when p_kind in ('report_p0', 'report_p1', 'chat_scam', 'checkin_missed', 'checkin_help',
                    'reported_has_dates', 'late_refund', 'erasure_held')
      then array['owner', 'safety']
    when p_kind = 'support_safety' then array['owner', 'safety', 'support']
    when p_kind in ('match_run_failed', 'match_run_missing', 'match_run_slow',
                    'drop_run_missing', 'drop_not_sent', 'drop_unreviewed', 'review_late',
                    'cafe_event_clash')
      then array['owner', 'reviewer']
    when p_kind in ('captured_not_booked', 'payment_unknown', 'payment_amount_mismatch',
                    'payment_event_failed', 'refund_failed', 'refund_mismatch',
                    'refund_retrying', 'refund_stuck', 'export_failed', 'erasure_late')
      then array['owner', 'support']
    -- Venues, partners, settings, staff and the server: the owner's pages.
    when p_kind in ('slots_low', 'slots_none', 'cafe_cannot_host', 'cafe_not_told',
                    'partner_held', 'payments_keys_missing', 'push_auth_failed', 'mfa_locked',
                    'access_change', 'cron_failed', 'cron_stale', 'edge_errors',
                    'outbox_stuck', 'otp_failures', 'disk_full', 'backup_old', 'host_silent',
                    'host')
      or p_kind like 'sms\_%'
      then array['owner']
    -- One not listed that rings: whoever is on call.
    when p_severity = 'p0' then array['owner', 'safety']
    else array['owner']
  end::public.staff_role[];
$$;
