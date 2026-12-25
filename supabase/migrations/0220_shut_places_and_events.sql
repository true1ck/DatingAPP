-- A café closing a day marked only the events already there. One sent in or
-- moved onto that day afterwards went to approval, and then live, with nothing
-- to say so, and one waiting for approval could be approved under the warning.
-- The days are now kept, such an event is held however it gets there, and it is
-- approved only once staff have the café's yes.

create table public.cafe_closed_days (
  partner_id uuid not null references public.partners(id) on delete cascade,
  day date not null,
  primary key (partner_id, day)
);
alter table public.cafe_closed_days enable row level security;  -- functions only

-- The places and days staff have had the café's yes for, on this event.
alter table public.events add column shut_cleared text[] not null default '{}';

create function public.shut_key(p_venue_id uuid, p_from timestamptz, p_to timestamptz)
returns text
language sql stable set search_path = '' as $$
  select p_venue_id::text || ' ' || (p_from at time zone 'Asia/Kolkata')::date || ' '
    -- One that ends at midnight is not on the next day.
    || ((p_to - interval '1 minute') at time zone 'Asia/Kolkata')::date;
$$;

-- Another host's place that is closed on one of its days, or whose partner is
-- switched off, with no yes from the café. A host's own place is its own affair.
create function public.place_is_shut(
  p_venue_id uuid, p_host_id uuid, p_from timestamptz, p_to timestamptz, p_cleared text[]
) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
      select 1 from public.venues v join public.partners p on p.id = v.partner_id
      where v.id = p_venue_id and p.id <> p_host_id
        and (not p.is_active or exists (
          select 1 from public.cafe_closed_days c
          where c.partner_id = p.id
            and c.day between (p_from at time zone 'Asia/Kolkata')::date
              and ((p_to - interval '1 minute') at time zone 'Asia/Kolkata')::date)))
    and not coalesce(public.shut_key(p_venue_id, p_from, p_to) = any (p_cleared), false);
$$;

-- Runs after events_venue_shut, which takes the hold off a moved event.
create function public.events_venue_shut_place() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_moved boolean := false;
  v_fresh boolean := true;
begin
  if tg_op = 'UPDATE' then
    v_moved := (new.venue_id, new.starts_at, new.ends_at)
      is distinct from (old.venue_id, old.starts_at, old.ends_at);
    v_fresh := v_moved or (old.submitted_at is null and new.submitted_at is not null);
    -- Sent back or taken back: nothing waits for that day any more.
    if new.approved_at is null and new.submitted_at is null and old.submitted_at is not null then
      perform public.resolve_alert('cafe_closed_event:' || new.id);
    end if;
  end if;
  if v_fresh and public.place_is_shut(new.venue_id, new.partner_id, new.starts_at, new.ends_at,
                                     new.shut_cleared) then
    -- A change that would move a live event there waits for the café's yes.
    if v_moved and old.pending_submitted_at is not null and new.pending_submitted_at is null
       and new.approved_at is not null then
      raise exception using errcode = 'P0001', message = 'venue_shut',
        detail = 'The café is closed then. Get its yes first, or refuse the change.';
    end if;
    new.venue_shut_at := coalesce(new.venue_shut_at, now());
  end if;
  if tg_op = 'UPDATE' and old.approved_at is null and new.approved_at is not null
     and new.venue_shut_at is not null then
    raise exception using errcode = 'P0001', message = 'venue_shut',
      detail = 'The café is closed that day. Get its yes first, or send the event back.';
  end if;
  return new;
end $$;
create trigger events_venue_shut_place
  before insert or update of venue_id, starts_at, ends_at, submitted_at, approved_at
  on public.events
  for each row execute function public.events_venue_shut_place();

-- For whoever rings the host: a waiting event is not "listed".
create function public.alert_event_held(p_event_id uuid, p_why text) returns void
language plpgsql security definer set search_path = '' as $$
declare v record;
begin
  select e.title, e.starts_at, e.approved_at, e.venue_id, h.name as host into v
  from public.events e join public.partners h on h.id = e.partner_id
  where e.id = p_event_id;
  perform public.raise_alert('cafe_event_clash',
    case when v.starts_at < now() + interval '48 hours' then 'p0' else 'warn' end,
    'cafe_closed_event:' || p_event_id,
    format(case when v.approved_at is not null
      then '%s, when "%s" by %s is listed there. It takes no new names: ring the host, then '
        || 'cancel it or let it take names again.'
      else '%s, when "%s" by %s is waiting for approval there. It can''t be approved as it is: '
        || 'ring the host, then send it back, or allow it if the café agrees.' end,
      p_why, v.title, v.host),
    jsonb_build_object('event_id', p_event_id, 'venue_id', v.venue_id));
end $$;

-- As before (0181), keeping the days.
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
    format('%s closed %s: %s times taken off, %s dates moved.', v_name, v_days,
      cardinality(v_ids), v_total),
    jsonb_build_object('venue_id', v_venue, 'slot_id', v_ids[1]));
  return jsonb_strip_nulls(jsonb_build_object('times', cardinality(v_ids), 'dates_moved', v_total,
    'events', nullif(v_events, 0)));
end $$;

-- As before (0181), also for a change that would move an event to such a place,
-- and writing to the host only about an event members can see.
create or replace function public.admin_event_venue_open(event_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_event public.events;
  v_next public.events;
  v_held boolean;
  v_moves boolean;
begin
  perform public.require_staff(array['owner', 'reviewer', 'safety']::public.staff_role[]);
  select * into v_event from public.events e
  where e.id = admin_event_venue_open.event_id for update;
  if v_event.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such event.';
  end if;
  v_next := jsonb_populate_record(v_event, coalesce(v_event.pending_change, '{}'::jsonb));
  v_held := v_event.venue_shut_at is not null;
  v_moves := v_event.pending_submitted_at is not null
    and (v_next.venue_id, v_next.starts_at, v_next.ends_at)
      is distinct from (v_event.venue_id, v_event.starts_at, v_event.ends_at)
    and public.place_is_shut(v_next.venue_id, v_next.partner_id, v_next.starts_at,
          v_next.ends_at, v_next.shut_cleared);
  if v_event.cancelled_at is not null or not (v_held or v_moves) then
    return;
  end if;
  update public.events e set venue_shut_at = null,
    shut_cleared = e.shut_cleared
      || case when v_held then array[public.shut_key(v_event.venue_id, v_event.starts_at,
           v_event.ends_at)] else '{}'::text[] end
      || case when v_moves then array[public.shut_key(v_next.venue_id, v_next.starts_at,
           v_next.ends_at)] else '{}'::text[] end
  where e.id = v_event.id;
  perform public.audit('staff', 'event_venue_opened', 'event', v_event.id::text);
  if v_held and v_event.approved_at is not null then
    perform public.notify_host(v_event.id, 'event_cafe_open');
    perform public.promote_waitlist(v_event.id);
  end if;
end $$;

-- As before (0185), saying when approving is held back.
create or replace function public.admin_events_queue() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'event_id', e.id, 'title', s.title, 'description', s.description,
             'image_url', public.public_file_url('event-assets', s.image_path),
             'partner', jsonb_build_object('id', p.id, 'name', p.name, 'kind', p.kind,
               'live', public.partner_is_live(p.id),
               'vetted', p.vetted_at is not null and public.vetting_complete(p.vetting)),
             'city_code', e.city_code, 'venue', public.venue_json(s.venue_id),
             'place', (
               select jsonb_build_object('partner', o.name,
                 'can_be_told', exists (select 1 from public.cafe_addresses(c.id)))
               from public.venues c join public.partners o on o.id = c.partner_id
               where c.id = s.venue_id and c.partner_id <> e.partner_id),
             -- About the day it would be on, once this is decided.
             'venue_shut', case when m.moves then x.shut else e.venue_shut_at is not null end,
             'approve_held', x.shut or (e.approved_at is null and e.venue_shut_at is not null),
             'first_dates', public.first_dates_during(s.venue_id, s.starts_at, s.ends_at),
             'starts_at', s.starts_at, 'ends_at', s.ends_at, 'capacity', s.capacity,
             'age_min', s.age_min, 'age_max', s.age_max,
             'target_women_share', s.target_women_share, 'price_paise', s.price_paise,
             'is_test', e.is_test,
             'submitted_at', coalesce(e.pending_submitted_at, e.submitted_at),
             'change_of_live', e.approved_at is not null,
             'changed', case when e.approved_at is not null then (
               select coalesce(jsonb_agg(c.key order by c.key), '[]'::jsonb)
               from jsonb_each(to_jsonb(s)) c
               where c.value is distinct from to_jsonb(e) -> c.key) end,
             -- What it was sent back for before.
             'history', coalesce((
               select jsonb_agg(jsonb_build_object('at', a.created_at,
                        'note', a.meta ->> 'note') order by a.id desc)
               from public.audit_log a
               where a.target_id = e.id::text
                 and a.action in ('event_request_changes', 'event_change_request_changes')),
               '[]'::jsonb))
             order by coalesce(e.pending_submitted_at, e.submitted_at), e.id)
    from public.events e
    join public.partners p on p.id = e.partner_id
    cross join lateral jsonb_populate_record(e, coalesce(e.pending_change, '{}'::jsonb)) s
    cross join lateral (select (s.venue_id, s.starts_at, s.ends_at)
      is distinct from (e.venue_id, e.starts_at, e.ends_at) as moves) m
    cross join lateral (select m.moves and public.place_is_shut(s.venue_id, s.partner_id,
      s.starts_at, s.ends_at, s.shut_cleared) as shut) x
    where e.cancelled_at is null and e.starts_at > now()
      and case when e.approved_at is null then e.submitted_at is not null
               else e.pending_submitted_at is not null end), '[]'::jsonb);
end $$;

-- "Reserve a place" was offered on an event that takes no new names, and always
-- failed. As before (0091), saying so.
create or replace function public.event_json(p_event_id uuid, p_viewer uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'event_id', e.id,
    'title', e.title,
    'description', e.description,
    'image_url', public.public_file_url('event-assets', e.image_path),
    'host', (select p.name from public.partners p where p.id = e.partner_id),
    'venue', public.venue_json(e.venue_id),
    'starts_at', e.starts_at,
    'ends_at', e.ends_at,
    'age_min', e.age_min,
    'age_max', e.age_max,
    'price_paise', e.price_paise,
    'capacity', e.capacity,
    'going', g.going,
    'spots_left', case when e.cancelled_at is null then greatest(e.capacity - g.going, 0)
                       else 0 end,
    'cancelled', e.cancelled_at is not null,
    'my_rsvp', case when r.user_id is null then null else jsonb_build_object(
      'status', r.status,
      'ticket_code', case when r.status = 'going' and e.cancelled_at is null
                          then r.ticket_code end,
      'checked_in', r.checked_in_at is not null) end,
    'picks', case when r.checked_in_at is not null and e.cancelled_at is null then
      jsonb_build_object(
        'open', public.picks_open(e),
        'closes_at', e.picks_close_at,
        'submitted', (select count(*) from public.event_picks k
                      where k.event_id = e.id and k.picker_id = p_viewer)) end)
  -- Whether this viewer would get a place now. A free place may be held for
  -- the other side, to keep the room balanced.
  || case when e.cancelled_at is not null then '{}'::jsonb else jsonb_build_object(
    'room', public.event_has_room(
      e, (select p.gender from public.profiles p where p.id = p_viewer)),
    -- As rsvp_event decides it.
    'taking_names', e.venue_shut_at is null and public.partner_is_live(e.partner_id)) end
  from public.events e
  left join public.event_rsvps r on r.event_id = e.id and r.user_id = p_viewer
  cross join lateral (select count(*)::int as going from public.event_rsvps x
                      where x.event_id = e.id and x.status = 'going') g
  where e.id = p_event_id;
$$;
