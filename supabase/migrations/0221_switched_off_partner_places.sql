-- Switching a partner off closed its cafés for first dates only: another host's
-- event there stayed listed and took names, with nobody told, and the café
-- could be ticked "Open for dates" again while its dashboard was shut.

-- Other hosts' events at the partner's places are held, as for a closed day.
create function public.hold_events_at_partner(p_partner_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v_event record;
begin
  for v_event in
    select e.id, c.name as venue, p.name as partner
    from public.events e
    join public.venues c on c.id = e.venue_id and c.partner_id = p_partner_id
    join public.partners p on p.id = c.partner_id
    where e.partner_id <> p_partner_id and e.cancelled_at is null and e.ends_at > now()
      and (e.approved_at is not null or e.submitted_at is not null) and e.venue_shut_at is null
    order by e.starts_at, e.id
  loop
    update public.events e set venue_shut_at = now(), shut_cleared = '{}'
    where e.id = v_event.id;
    perform public.notify_host(v_event.id, 'event_cafe_closed',
      format('%s is not taking events for now.', v_event.venue));
    perform public.alert_event_held(v_event.id,
      format('%s was switched off with %s', v_event.venue, v_event.partner));
    perform public.audit('system', 'event_venue_closed', 'event', v_event.id::text);
  end loop;
end $$;

-- As before (0184), with the events.
create or replace function public.partners_close_cafes() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.venues v set is_active = false
  where v.partner_id = new.id and v.is_active;
  perform public.hold_events_at_partner(new.id);
  return null;
end $$;

-- Those already switched off.
select public.hold_events_at_partner(p.id) from public.partners p where not p.is_active;

create function public.venues_partner_off() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.partners p where p.id = new.partner_id and not p.is_active) then
    raise exception using errcode = 'P0001', message = 'partner_off',
      detail = 'Its partner is switched off. Switch the partner on first.';
  end if;
  return new;
end $$;
create trigger venues_partner_off before insert or update of is_active, partner_id
  on public.venues for each row when (new.is_active)
  execute function public.venues_partner_off();

-- As before (0184), with other hosts' events to come at each café.
create or replace function public.admin_partner_json(p_partner_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', p.id, 'name', p.name, 'kind', p.kind, 'city_code', p.city_code,
    'contact_email', p.contact_email, 'share_bps', p.share_bps,
    'share_months', p.share_months, 'is_active', p.is_active, 'vetted_at', p.vetted_at,
    'vetting', p.vetting, 'live', public.partner_is_live(p.id),
    'held', public.partner_is_held(p.id), 'created_at', p.created_at,
    'users', (select count(*) from public.partner_users u where u.partner_id = p.id),
    'events', (select count(*) from public.events e where e.partner_id = p.id),
    'cafes', coalesce((
      select jsonb_agg(jsonb_build_object('id', v.id, 'name', v.name, 'is_active', v.is_active,
               'booked_dates', (
                 select count(*) from public.dates d
                 join public.venue_slots s on s.id = d.slot_id
                 where s.venue_id = v.id and d.status = 'booked' and s.starts_at > now()),
               'other_events', coalesce((
                 select jsonb_agg(jsonb_build_object('title', e.title, 'host', h.name,
                          'starts_at', e.starts_at) order by e.starts_at, e.id)
                 from public.events e join public.partners h on h.id = e.partner_id
                 where e.venue_id = v.id and e.partner_id <> p.id and e.cancelled_at is null
                   and e.ends_at > now()
                   and (e.approved_at is not null or e.submitted_at is not null)), '[]'::jsonb))
             order by v.name, v.id)
      from public.venues v where v.partner_id = p.id), '[]'::jsonb))
  from public.partners p where p.id = p_partner_id;
$$;
