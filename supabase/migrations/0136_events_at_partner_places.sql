-- A host could put an event at any café, and the café heard nothing: it found
-- out when the guests arrived. The place is now mailed when another host's event
-- is listed there, moved or called off, sees it on its Dates page, and the
-- reviewer is told whose place it is.

insert into public.notification_templates (kind, channel, title, body, route, category, critical)
values
  ('cafe_event_listed', 'email', 'An event at your place: {time}',
   '{host} is holding "{title}" at {venue} on {time}, for up to {capacity} people. Mila has '
   || 'approved and listed it. If you have not agreed to this, write to us at once. {url}',
   null, 'general', false),
  ('cafe_event_moved', 'email', 'New time for an event at your place: {time}',
   '"{title}" by {host} at {venue} now starts on {time}. {url}', null, 'general', false),
  ('cafe_event_off', 'email', 'Off: {host}''s event on {time}',
   '"{title}" by {host} at {venue} on {time} is off. You needn''t expect them. {url}',
   null, 'general', false);

create function public.tell_event_place(
  p_kind text, p_event_id uuid, p_venue_id uuid, p_starts_at timestamptz
) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v record;
  v_template public.notification_templates;
  v_payload jsonb;
  v_site text := rtrim(coalesce(public.cfg('site_url') #>> '{}', ''), '/');
  v_count int;
begin
  select c.id as venue_id, c.name as venue, c.partner_id as owner, c.is_test, e.title,
    e.capacity, e.partner_id as host_id, h.name as host into v
  from public.events e
  join public.partners h on h.id = e.partner_id
  join public.venues c on c.id = p_venue_id
  where e.id = p_event_id;
  -- A host at their own place needs no telling.
  if v.venue_id is null or v.owner = v.host_id then
    return;
  end if;
  select * into v_template from public.notification_templates t
  where t.kind = p_kind and t.channel = 'email';
  v_payload := jsonb_build_object('event_id', p_event_id, 'venue', v.venue, 'host', v.host,
    'title', v.title, 'capacity', v.capacity, 'time', public.cafe_when(p_starts_at),
    'url', case when v.owner is not null and v_site <> ''
                then 'Your places: ' || v_site || '/partner/dates' else '' end);
  insert into public.notifications (user_id, kind, channel, payload, scheduled_for, title,
    body, dedupe_key)
  select null, p_kind, 'email', v_payload || jsonb_build_object('to_email', x.email), now(),
    public.render_text(v_template.title, v_payload),
    btrim(public.render_text(v_template.body, v_payload)),
    'cafe_event:' || gen_random_uuid()::text
  from public.cafe_addresses(v.venue_id) as x(email);
  get diagnostics v_count = row_count;
  -- A partner's place that mail can't reach: someone has to ring.
  if v_count = 0 and v.owner is not null and p_kind = 'cafe_event_listed' and not v.is_test then
    perform public.raise_alert('cafe_not_told', 'warn', 'cafe_event:' || p_event_id::text,
      format('Another host''s event is listed at %s, which has no address for mail. Ring them.',
        v.venue), jsonb_build_object('venue_id', v.venue_id));
  end if;
end $$;

-- Every way an event is listed, changed or called off goes through these columns.
create function public.events_tell_place() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_was uuid;
  v_now uuid;
begin
  if tg_op = 'UPDATE' and old.approved_at is not null and old.cancelled_at is null then
    v_was := old.venue_id;
  end if;
  if new.approved_at is not null and new.cancelled_at is null then
    v_now := new.venue_id;
  end if;
  -- Nothing to do about an event that is over.
  if new.ends_at <= now() then
    return null;
  end if;
  if v_was is distinct from v_now then
    if v_was is not null then
      perform public.tell_event_place('cafe_event_off', new.id, v_was, old.starts_at);
    end if;
    if v_now is not null then
      perform public.tell_event_place('cafe_event_listed', new.id, v_now, new.starts_at);
    end if;
  elsif v_now is not null and old.starts_at is distinct from new.starts_at then
    perform public.tell_event_place('cafe_event_moved', new.id, v_now, new.starts_at);
  end if;
  return null;
end $$;
create trigger events_tell_place
  after insert or update of approved_at, cancelled_at, venue_id, starts_at on public.events
  for each row execute function public.events_tell_place();

-- Other hosts' events to come at the caller's places.
create function public.partner_place_events() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_partner uuid := public.require_partner();
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object('event_id', e.id, 'title', e.title, 'host', h.name,
             'venue', c.name, 'starts_at', e.starts_at, 'ends_at', e.ends_at,
             'capacity', e.capacity) order by e.starts_at, e.id)
    from public.events e
    join public.venues c on c.id = e.venue_id and c.partner_id = v_partner
    join public.partners h on h.id = e.partner_id
    where e.partner_id <> v_partner and e.approved_at is not null and e.cancelled_at is null
      and e.ends_at > now()), '[]'::jsonb);
end $$;
grant execute on function public.partner_place_events() to authenticated;

-- As before (0038), saying whose place it is when it isn't the host's.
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
    where e.cancelled_at is null and e.starts_at > now()
      and case when e.approved_at is null then e.submitted_at is not null
               else e.pending_submitted_at is not null end), '[]'::jsonb);
end $$;
