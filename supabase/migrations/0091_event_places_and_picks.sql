-- What a member is told about an event's places, and whom they may pick.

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
      e, (select p.gender from public.profiles p where p.id = p_viewer))) end
  from public.events e
  left join public.event_rsvps r on r.event_id = e.id and r.user_id = p_viewer
  cross join lateral (select count(*)::int as going from public.event_rsvps x
                      where x.event_id = e.id and x.status = 'going') g
  where e.id = p_event_id;
$$;

-- May the viewer tick this person at an event? Decided by what the viewer said
-- and already knows, so it gives nothing away about the other person.
create function public.event_pickable(p_viewer uuid, p_other uuid, p_city text)
returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
      select 1 from public.profiles me, public.profiles them
      where me.id = p_viewer and them.id = p_other
        and them.gender = any (me.interested_in)
        and (them.gender <> me.gender or public.flag('same_gender_intros', p_city)))
    and not exists (
      select 1 from public.introductions i
      where i.a_id = least(p_viewer, p_other) and i.b_id = greatest(p_viewer, p_other)
        and i.sent_at is not null and i.status <> 'cancelled');
$$;
revoke execute on function public.event_pickable(uuid, uuid, text)
  from public, anon, authenticated;

create or replace function public.get_event_people(event_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_state(
    array['approved', 'active', 'paused']::public.onboarding_state[]);
  v_event public.events := public.require_attendee(v_uid, get_event_people.event_id);
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'person', public.member_card(p.id),
             'pickable', public.event_pickable(v_uid, p.id, v_event.city_code),
             'picked', exists (
               select 1 from public.event_picks k
               where k.event_id = v_event.id and k.picker_id = v_uid and k.picked_id = p.id))
             order by p.first_name, r.guest_ref)
    from public.event_rsvps r join public.profiles p on p.id = r.user_id
    where r.event_id = v_event.id and public.event_peers(v_uid, p.id, v_event.id)),
    '[]'::jsonb);
end $$;

create or replace function public.submit_event_picks(event_id uuid, picked_ids uuid[]) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_consented_member();
  v_event public.events := public.require_attendee(v_uid, submit_event_picks.event_id);
  v_ids uuid[];
begin
  -- One submission at a time for this person.
  perform 1 from public.event_rsvps r
  where r.event_id = v_event.id and r.user_id = v_uid for update;
  select coalesce(array_agg(distinct x), '{}') into v_ids
  from unnest(coalesce(submit_event_picks.picked_ids, '{}'::uuid[])) as x;
  if cardinality(v_ids) > 200 or exists (
      select 1 from unnest(v_ids) as x
      where x is null or not public.event_peers(v_uid, x, v_event.id)
        or not public.event_pickable(v_uid, x, v_event.city_code)) then
    raise exception using errcode = 'P0001', message = 'invalid_pick',
      detail = 'Someone there can''t be picked. Reload the list and try again.';
  end if;
  delete from public.event_picks k
  where k.event_id = v_event.id and k.picker_id = v_uid and k.picked_id <> all (v_ids);
  insert into public.event_picks (event_id, picker_id, picked_id)
  select v_event.id, v_uid, x from unnest(v_ids) as x
  on conflict do nothing;
  return jsonb_build_object('saved', cardinality(v_ids));
end $$;
