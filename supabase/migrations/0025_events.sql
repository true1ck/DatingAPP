-- WP8, events and partners: sending an event for approval, tickets with a
-- waiting list and a balance rule, check-in at the door, picks, and the screens
-- of the partner and of the staff who vet them.
--
-- Rules every function here keeps:
--   * an event is locked before its tickets are read or changed;
--   * a partner learns a guest's first name, one initial and a reference that
--     means nothing elsewhere: never an account id, never one guest's gender,
--     and no split by gender below five guests;
--   * picks are read by nobody but the person who made them and the matcher.

---------------------------------------------------------------------------
-- Schema
---------------------------------------------------------------------------
alter table public.events
  add column submitted_at timestamptz,
  add column cancelled_at timestamptz,
  add column cancel_reason text check (char_length(cancel_reason) <= 300),
  add column review_note text check (char_length(review_note) <= 500),
  add column image_path text;
create index events_partner_idx on public.events (partner_id, starts_at);

alter table public.event_rsvps
  add column waitlisted_at timestamptz,
  -- What the host's screens call a guest.
  add column guest_ref text not null default public.random_token(9) unique;

alter table public.partners add column vetting jsonb;

-- The reviewer's note and the vetting record are not for members to read.
revoke select on public.events from authenticated;
grant select (id, partner_id, city_code, venue_id, title, description, starts_at, ends_at,
  capacity, age_min, age_max, price_paise, approved_at, picks_close_at, created_at, is_test,
  image_path, cancelled_at) on public.events to authenticated;
revoke select on public.partners from authenticated;
grant select (id, name, kind, city_code, contact_email, share_bps, share_months, vetted_at,
  is_active, created_at) on public.partners to authenticated;

---------------------------------------------------------------------------
-- Which partners are live
---------------------------------------------------------------------------
-- A serious safety report made about someone at their event hides what they
-- have coming until staff have looked.
create function public.partner_is_held(p_partner_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.reports r
    join public.events e on e.id = r.context_id
    where r.context_type = 'event' and e.partner_id = p_partner_id
      and r.status in ('open', 'in_review') and r.priority in ('p0', 'p1') and r.holds);
$$;

create function public.partner_is_hidden(p_partner_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select not coalesce((select p.is_active from public.partners p where p.id = p_partner_id), false)
    or public.partner_is_held(p_partner_id);
$$;
-- The row policy below calls it.
grant execute on function public.partner_is_hidden(uuid) to authenticated;

create function public.vetting_complete(p_vetting jsonb) returns boolean
language sql immutable set search_path = '' as $$
  select coalesce(
    p_vetting @> '{"video_call": true, "two_references": true,
                   "venue_permission": true, "code_of_conduct": true}'::jsonb, false);
$$;

create function public.partner_is_live(p_partner_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
      select 1 from public.partners p
      where p.id = p_partner_id and p.is_active and p.vetted_at is not null
        and public.vetting_complete(p.vetting))
    and not public.partner_is_held(p_partner_id);
$$;

drop policy events_members_read on public.events;
create policy events_members_read on public.events for select to authenticated using (
  approved_at is not null and cancelled_at is null
  and is_test = (select public.caller_is_test())
  and city_code = (select p.city_code from public.profiles p where p.id = (select auth.uid()))
  and not public.partner_is_hidden(partner_id));

create function public.reports_event_alert() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_partner uuid;
begin
  if new.context_type = 'event' and new.priority in ('p0', 'p1') and new.holds then
    select e.partner_id into v_partner from public.events e where e.id = new.context_id;
    if v_partner is not null then
      perform public.raise_alert('partner_held', 'warn', 'partner-held:' || v_partner::text,
        'A safety report from an event hides that host''s events until it is reviewed.',
        jsonb_build_object('partner_id', v_partner, 'event_id', new.context_id));
    end if;
  end if;
  return new;
end $$;
create trigger reports_event_alert after insert on public.reports
  for each row execute function public.reports_event_alert();

---------------------------------------------------------------------------
-- Pictures: the host of a draft, into its own folder, once
---------------------------------------------------------------------------
drop policy event_assets_partner_insert on storage.objects;
create policy event_assets_partner_insert on storage.objects for insert to authenticated
  with check (
    bucket_id = 'event-assets'
    and cardinality(storage.foldername(name)) = 1
    and name ~ '/[A-Za-z0-9_-]{1,80}\.(jpg|jpeg|png|webp)$'
    and exists (select 1 from public.events e
                where e.id::text = (storage.foldername(objects.name))[1]
                  and e.partner_id = (select public.current_partner_id())
                  and e.approved_at is null and e.cancelled_at is null));

---------------------------------------------------------------------------
-- Tickets: room, balance and the waiting list
---------------------------------------------------------------------------
-- With a target share set, neither women nor men may take the places the other
-- side is owed, until a day before; capacity always holds.
create function public.event_has_room(
  p_event public.events, p_gender public.gender, p_now timestamptz default now()
) returns boolean
language sql stable security definer set search_path = '' as $$
  with going as (
    select p.gender from public.event_rsvps r join public.profiles p on p.id = r.user_id
    where r.event_id = (p_event).id and r.status = 'going')
  select (select count(*) from going) < (p_event).capacity
    and ((p_event).target_women_share is null
      or p_now >= (p_event).starts_at - interval '24 hours'
      or p_gender is null or p_gender = 'nonbinary'
      or (select count(*) from going g where g.gender = p_gender)
         < (p_event).capacity - ceil((p_event).capacity * case p_gender
             when 'man' then (p_event).target_women_share
             else 1 - (p_event).target_women_share end));
$$;

-- Verified, not paused, not on hold.
create function public.member_can_attend(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.member_can_meet(p_user_id) and exists (
    select 1 from public.profiles p
    where p.id = p_user_id and p.onboarding_state in ('approved', 'active')
      and p.paused_at is null);
$$;

-- The first who fits, in the order they joined the list, until nobody fits.
-- The caller holds the event's lock.
create function public.promote_waitlist(p_event_id uuid, p_now timestamptz default now())
returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_event public.events;
  v_row record;
  v_count int := 0;
begin
  select * into v_event from public.events e where e.id = p_event_id;
  if v_event.approved_at is null or v_event.cancelled_at is not null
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

---------------------------------------------------------------------------
-- What a member sees
---------------------------------------------------------------------------
create function public.picks_open(p_event public.events, p_now timestamptz default now())
returns boolean
language sql stable set search_path = '' as $$
  select (p_event).approved_at is not null and (p_event).cancelled_at is null
    and p_now >= (p_event).ends_at and p_now < (p_event).picks_close_at;
$$;

-- Their own city and world while it is coming up; always once they have a
-- ticket, whatever happens to the host, so that nobody turns up to nothing.
create function public.event_for_member(p_event public.events, p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select (p_event).approved_at is not null and (
    exists (select 1 from public.event_rsvps r
            where r.event_id = (p_event).id and r.user_id = p_user_id)
    or ((p_event).cancelled_at is null and (p_event).ends_at > now()
        and exists (select 1 from public.profiles p
                    where p.id = p_user_id and p.city_code = (p_event).city_code
                      and p.is_test = (p_event).is_test)
        and public.partner_is_live((p_event).partner_id)));
$$;

create function public.event_json(p_event_id uuid, p_viewer uuid) returns jsonb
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
  from public.events e
  left join public.event_rsvps r on r.event_id = e.id and r.user_id = p_viewer
  cross join lateral (select count(*)::int as going from public.event_rsvps x
                      where x.event_id = e.id and x.status = 'going') g
  where e.id = p_event_id;
$$;

create function public.list_events() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_state(
    array['approved', 'active', 'paused']::public.onboarding_state[]);
begin
  return jsonb_build_object(
    'upcoming', coalesce((
      select jsonb_agg(public.event_json(e.id, v_uid) order by e.starts_at, e.id)
      from public.events e
      where e.ends_at > now() and e.cancelled_at is null and public.event_for_member(e, v_uid)
        -- A ticket given up doesn't keep a hidden event on the list.
        and (public.partner_is_live(e.partner_id) or exists (
          select 1 from public.event_rsvps r
          where r.event_id = e.id and r.user_id = v_uid
            and r.status in ('going', 'waitlisted')))), '[]'::jsonb),
    'past', coalesce((
      select jsonb_agg(public.event_json(e.id, v_uid) order by e.starts_at desc, e.id)
      from public.events e
      join public.event_rsvps r on r.event_id = e.id and r.user_id = v_uid
      where r.checked_in_at is not null and e.ends_at <= now()
        and e.ends_at > now() - interval '60 days'), '[]'::jsonb));
end $$;
grant execute on function public.list_events() to authenticated;

create function public.get_event(event_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_state(
    array['approved', 'active', 'paused']::public.onboarding_state[]);
  v_event public.events;
begin
  select * into v_event from public.events e where e.id = get_event.event_id;
  if v_event.id is null or not public.event_for_member(v_event, v_uid) then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'That event isn''t available.';
  end if;
  return public.event_json(v_event.id, v_uid);
end $$;
grant execute on function public.get_event(uuid) to authenticated;

create function public.rsvp_event(event_id uuid, going boolean) returns jsonb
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
  if not public.partner_is_live(v_event.partner_id) then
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
grant execute on function public.rsvp_event(uuid, boolean) to authenticated;

---------------------------------------------------------------------------
-- Picks, and seeing the people you may pick
---------------------------------------------------------------------------
-- Both came through the door of the same event, picks are open, and neither has
-- blocked the other or is on hold.
create function public.event_peers(p_one uuid, p_two uuid, p_event_id uuid default null)
returns boolean
language sql stable security definer set search_path = '' as $$
  select p_one <> p_two
    and exists (
      select 1
      from public.event_rsvps a
      join public.event_rsvps b on b.event_id = a.event_id and b.user_id = p_two
      join public.events e on e.id = a.event_id
      where a.user_id = p_one and (p_event_id is null or a.event_id = p_event_id)
        and a.status = 'going' and a.checked_in_at is not null
        and b.status = 'going' and b.checked_in_at is not null
        and public.picks_open(e))
    and not exists (
      select 1 from public.blocks k
      where (k.blocker_id = p_one and k.blocked_id = p_two)
         or (k.blocker_id = p_two and k.blocked_id = p_one))
    and public.member_is_safe(p_one) and public.member_is_safe(p_two);
$$;

-- As before, plus the third way in: the same event, while picks are open.
create or replace function public.can_see_profile(target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.caller_is_open()
    and (
      exists (
        select 1
        from public.introductions i
        join public.profiles p on p.id = target
        where i.status in ('sent', 'mutual', 'closed')
          and ((i.a_id = auth.uid() and i.b_id = target)
               or (i.b_id = auth.uid() and i.a_id = target))
          and p.deleted_at is null
          and p.onboarding_state not in ('banned', 'deleted'))
      or public.event_peers(auth.uid(), target))
    and not exists (
      select 1 from public.blocks b
      where (b.blocker_id = auth.uid() and b.blocked_id = target)
         or (b.blocker_id = target and b.blocked_id = auth.uid()));
$$;

-- At an event they have already seen each other, so the city's "hidden until
-- mutual" rule doesn't apply there. "Private photos" still does.
create or replace function public.can_see_photos(target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.can_see_profile(target)
    and (
      exists (
        select 1
        from public.introductions i
        join public.profiles p on p.id = target
        where ((i.a_id = auth.uid() and i.b_id = target)
               or (i.b_id = auth.uid() and i.a_id = target))
          and i.status in ('sent', 'mutual', 'closed')
          and (i.status = 'mutual'
               or not public.flag('photos_hidden_until_mutual', i.city_code))
          and (not p.private_photos
               or i.status = 'mutual'
               or exists (select 1 from public.intro_responses r
                          where r.intro_id = i.id and r.user_id = target and r.kind = 'yes')))
      or (public.event_peers(auth.uid(), target)
          and not (select p.private_photos from public.profiles p where p.id = target)));
$$;

create function public.require_attendee(p_user_id uuid, p_event_id uuid)
returns public.events
language plpgsql stable security definer set search_path = '' as $$
declare v_event public.events;
begin
  select e.* into v_event
  from public.events e
  join public.event_rsvps r on r.event_id = e.id
  where e.id = p_event_id and r.user_id = p_user_id and r.status = 'going'
    and r.checked_in_at is not null;
  if v_event.id is null then
    raise exception using errcode = 'P0001', message = 'not_attended',
      detail = 'Picks are for people who checked in at the event.';
  end if;
  if not public.picks_open(v_event) then
    raise exception using errcode = 'P0001', message = 'picks_closed',
      detail = case when now() < v_event.ends_at then 'Picks open when the event ends.'
                    else 'Picks for this event have closed.' end;
  end if;
  if not public.member_is_safe(p_user_id) then
    if not public.member_can_meet(p_user_id) then
      raise exception using errcode = 'P0001', message = 'suspended',
        detail = 'Your account is on hold.';
    end if;
    raise exception using errcode = 'P0001', message = 'not_eligible',
      detail = 'Turn your profile back on to pick people.';
  end if;
  return v_event;
end $$;

create function public.get_event_people(event_id uuid) returns jsonb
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
             'picked', exists (
               select 1 from public.event_picks k
               where k.event_id = v_event.id and k.picker_id = v_uid and k.picked_id = p.id))
             order by p.first_name, r.guest_ref)
    from public.event_rsvps r join public.profiles p on p.id = r.user_id
    where r.event_id = v_event.id and public.event_peers(v_uid, p.id, v_event.id)),
    '[]'::jsonb);
end $$;
grant execute on function public.get_event_people(uuid) to authenticated;

create function public.submit_event_picks(event_id uuid, picked_ids uuid[]) returns jsonb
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
      where x is null or not public.event_peers(v_uid, x, v_event.id)) then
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
grant execute on function public.submit_event_picks(uuid, uuid[]) to authenticated;

---------------------------------------------------------------------------
-- The clock
---------------------------------------------------------------------------
create function public.event_clock(p_now timestamptz default now()) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_event public.events;
  v_guest record;
  v_alert record;
  v_promoted int := 0;
  v_reminded int := 0;
  v_opened int := 0;
begin
  -- Places freed by a closed account, or by the balance rule ending.
  for v_event in
    select e.* from public.events e
    where e.approved_at is not null and e.cancelled_at is null and e.starts_at > p_now
      and exists (select 1 from public.event_rsvps r
                  where r.event_id = e.id and r.status = 'waitlisted')
    for update skip locked
  loop
    v_promoted := v_promoted + public.promote_waitlist(v_event.id, p_now);
  end loop;

  for v_guest in
    select r.user_id, e.id as event_id, e.title
    from public.events e join public.event_rsvps r on r.event_id = e.id
    where e.approved_at is not null and e.cancelled_at is null
      and e.starts_at > p_now and e.starts_at <= p_now + interval '24 hours'
      and r.status = 'going' and r.created_at <= e.starts_at - interval '24 hours'
      and not exists (
        select 1 from public.notifications n
        where n.dedupe_key = r.user_id::text || ':event_reminder:' || e.id::text)
  loop
    perform public.enqueue_notification(v_guest.user_id, 'event_reminder', jsonb_build_object(
      'event_id', v_guest.event_id, 'title', v_guest.title, 'dedupe', v_guest.event_id));
    v_reminded := v_reminded + 1;
  end loop;

  for v_guest in
    select r.user_id, e.id as event_id, e.title
    from public.events e join public.event_rsvps r on r.event_id = e.id
    where public.picks_open(e, p_now) and r.status = 'going' and r.checked_in_at is not null
      and public.member_is_safe(r.user_id)
      and not exists (
        select 1 from public.notifications n
        where n.dedupe_key = r.user_id::text || ':picks_open:' || e.id::text)
  loop
    perform public.enqueue_notification(v_guest.user_id, 'picks_open', jsonb_build_object(
      'event_id', v_guest.event_id, 'title', v_guest.title, 'dedupe', v_guest.event_id));
    v_opened := v_opened + 1;
  end loop;

  for v_alert in
    select a.dedupe_key, (a.context ->> 'partner_id')::uuid as partner_id
    from public.ops_alerts a where a.kind = 'partner_held' and a.resolved_at is null
  loop
    if not public.partner_is_held(v_alert.partner_id) then
      perform public.resolve_alert(v_alert.dedupe_key);
    end if;
  end loop;

  return jsonb_build_object('promoted', v_promoted, 'reminded', v_reminded, 'opened', v_opened);
end $$;
select cron.schedule('event-clock', '*/5 * * * *', 'select public.event_clock()');

-- Event introductions go out within an hour of picks closing, and are still made
-- if the machine that runs matching was off for up to a week.
create or replace function public.start_event_runs() returns void
language plpgsql security definer set search_path = '' as $$
declare v_event record;
begin
  for v_event in
    select e.id, e.city_code from public.events e
    join public.partners h on h.id = e.partner_id and h.is_active
    where e.picks_close_at between now() - interval '7 days' and now()
      and e.cancelled_at is null
      and exists (
        select 1 from public.event_picks p
        join public.event_picks q on q.event_id = p.event_id
          and q.picker_id = p.picked_id and q.picked_id = p.picker_id
        where p.event_id = e.id)
      and not exists (select 1 from public.match_runs r
                      where r.kind = 'event' and r.params ->> 'event_id' = e.id::text
                        and r.status <> 'failed')
  loop
    perform public.invoke_edge_function('engine-trigger', jsonb_build_object(
      'kind', 'event', 'city_code', v_event.city_code, 'event_id', v_event.id));
  end loop;
end $$;

---------------------------------------------------------------------------
-- Ending an event
---------------------------------------------------------------------------
-- Tickets for one that hasn't started are cancelled; one under way keeps them,
-- so that people who have met can still report each other.
create function public.cancel_event(p_event_id uuid, p_reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_event public.events;
  v_guest record;
begin
  select * into v_event from public.events e where e.id = p_event_id for update;
  if v_event.id is null or v_event.cancelled_at is not null then
    return;
  end if;
  update public.events e
  set cancelled_at = now(), cancel_reason = left(p_reason, 300), submitted_at = null
  where e.id = p_event_id;
  delete from public.notifications n
  where n.sent_at is null and n.kind in ('event_reminder', 'event_spot', 'picks_open')
    and n.payload ->> 'event_id' = p_event_id::text;
  update public.partner_codes c set is_active = false where c.event_id = p_event_id;
  if v_event.approved_at is null then
    return;
  end if;
  for v_guest in
    select r.user_id from public.event_rsvps r
    where r.event_id = p_event_id and r.status in ('going', 'waitlisted')
  loop
    perform public.enqueue_notification(v_guest.user_id, 'event_cancelled', jsonb_build_object(
      'event_id', p_event_id, 'title', v_event.title, 'dedupe', p_event_id),
      p_urgent => v_event.starts_at < now() + interval '12 hours');
  end loop;
  if v_event.starts_at > now() then
    update public.event_rsvps r set status = 'cancelled', waitlisted_at = null
    where r.event_id = p_event_id and r.status <> 'cancelled';
  end if;
end $$;

---------------------------------------------------------------------------
-- The partner's screens
---------------------------------------------------------------------------
create function public.require_partner() returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare v_partner uuid := public.current_partner_id();
begin
  if v_partner is null then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Sign in with a partner account.';
  end if;
  return v_partner;
end $$;

create function public.partner_event_status(p_event public.events) returns text
language sql stable set search_path = '' as $$
  select case
    when (p_event).cancelled_at is not null then 'cancelled'
    when (p_event).approved_at is not null then
      case when (p_event).ends_at <= now() then 'past' else 'live' end
    when (p_event).submitted_at is not null and (p_event).starts_at > now()
      then 'waiting_approval'
    else 'draft' end;
$$;

create function public.partner_event_json(p_event_id uuid) returns jsonb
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
    'capacity', e.capacity,
    'age_min', e.age_min,
    'age_max', e.age_max,
    'target_women_share', e.target_women_share,
    'price_paise', e.price_paise,
    'status', public.partner_event_status(e),
    'review_note', e.review_note,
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

create function public.partner_events_list() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_partner uuid := public.require_partner();
begin
  return coalesce((
    select jsonb_agg(public.partner_event_json(e.id) order by e.starts_at desc, e.id)
    from public.events e where e.partner_id = v_partner), '[]'::jsonb);
end $$;
grant execute on function public.partner_events_list() to authenticated;

-- One value of the form: the stored one if the key was left out, null if it was
-- sent as null, and the field's name added to the list if it can't be read.
create function public.event_field(
  p_form jsonb, p_key text, p_stored text, p_type text, inout bad text[], out value text
)
language plpgsql stable set search_path = '' as $$
begin
  if not p_form ? p_key then
    value := p_stored;
    return;
  end if;
  value := nullif(btrim(p_form ->> p_key), '');
  if value is null then
    return;
  end if;
  begin
    case p_type
      when 'int' then perform value::int;
      when 'uuid' then perform value::uuid;
      when 'num' then perform value::numeric(4,3);
      when 'time' then
        -- A time without its offset would be read in the server's zone.
        if value !~ '(Z|[+-]\d\d(:?\d\d)?)$' then
          bad := bad || p_key;
          value := null;
        else
          perform value::timestamptz;
        end if;
      else null;
    end case;
  exception when others then
    bad := bad || p_key;
    value := null;
  end;
end $$;

create function public.partner_event_save(event jsonb, submit boolean default false)
returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_partner uuid := public.require_partner();
  v_form jsonb := case when jsonb_typeof(partner_event_save.event) = 'object'
                       then partner_event_save.event else '{}'::jsonb end;
  v_submit boolean := coalesce(partner_event_save.submit, false);
  v_old public.events;
  v_new public.events;
  v_venue public.venues;
  v_city text;
  v_bad text[] := array[]::text[];
  v_field record;
  v_id uuid;
begin
  select p.city_code into v_city from public.partners p where p.id = v_partner;
  if nullif(v_form ->> 'event_id', '') is not null then
    begin
      v_id := (v_form ->> 'event_id')::uuid;
    exception when others then v_id := null;
    end;
    select * into v_old from public.events e
    where e.id = v_id and e.partner_id = v_partner for update;
    if v_old.id is null or v_old.approved_at is not null or v_old.cancelled_at is not null then
      raise exception using errcode = 'P0001', message = 'not_editable',
        detail = 'This event can''t be changed. Cancel it and make a new one.';
    end if;
  end if;

  v_new := v_old;
  v_field := public.event_field(v_form, 'title', v_old.title, 'text', v_bad);
  v_new.title := v_field.value; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'description', v_old.description, 'text', v_bad);
  v_new.description := v_field.value; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'starts_at', v_old.starts_at::text, 'time', v_bad);
  v_new.starts_at := v_field.value::timestamptz; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'ends_at', v_old.ends_at::text, 'time', v_bad);
  v_new.ends_at := v_field.value::timestamptz; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'venue_id', v_old.venue_id::text, 'uuid', v_bad);
  v_new.venue_id := v_field.value::uuid; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'capacity', v_old.capacity::text, 'int', v_bad);
  v_new.capacity := v_field.value::int; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'age_min', v_old.age_min::text, 'int', v_bad);
  v_new.age_min := v_field.value::int; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'age_max', v_old.age_max::text, 'int', v_bad);
  v_new.age_max := v_field.value::int; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'target_women_share',
    case when v_old.id is null then '0.5' else v_old.target_women_share::text end, 'num', v_bad);
  v_new.target_women_share := v_field.value::numeric; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'price_paise',
    coalesce(v_old.price_paise, 0)::text, 'int', v_bad);
  v_new.price_paise := coalesce(v_field.value::int, 0); v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'image_path', v_old.image_path, 'text', v_bad);
  v_new.image_path := v_field.value; v_bad := v_field.bad;

  if coalesce(char_length(v_new.title), 0) not between 3 and 80 then
    v_bad := v_bad || 'title'::text;
  end if;
  if char_length(v_new.description) > 2000 then
    v_bad := v_bad || 'description'::text;
  end if;
  if v_new.starts_at is null or v_new.starts_at <= now()
     or v_new.starts_at > now() + interval '180 days' then
    v_bad := v_bad || 'starts_at'::text;
  end if;
  if v_new.ends_at is null or v_new.ends_at <= v_new.starts_at
     or v_new.ends_at > v_new.starts_at + interval '24 hours' then
    v_bad := v_bad || 'ends_at'::text;
  end if;
  if coalesce(v_new.capacity, 0) not between 2 and 1000 then
    v_bad := v_bad || 'capacity'::text;
  end if;
  if v_new.age_min not between 18 and 99 then
    v_bad := v_bad || 'age_min'::text;
  end if;
  if v_new.age_max not between 18 and 99 or v_new.age_max < v_new.age_min then
    v_bad := v_bad || 'age_max'::text;
  end if;
  if v_new.target_women_share not between 0 and 1 then
    v_bad := v_bad || 'target_women_share'::text;
  end if;
  if v_new.price_paise not between 0 and 1000000 then
    v_bad := v_bad || 'price_paise'::text;
  end if;
  if v_new.venue_id is not null then
    select * into v_venue from public.venues v where v.id = v_new.venue_id;
    if v_venue.id is null or not v_venue.is_active or v_venue.city_code <> v_city then
      v_bad := v_bad || 'venue_id'::text;
    end if;
  elsif v_submit then
    v_bad := v_bad || 'venue_id'::text;
  end if;
  if v_new.image_path is distinct from v_old.image_path and v_new.image_path is not null
     and not exists (
       select 1 from storage.objects o
       where o.bucket_id = 'event-assets' and o.name = v_new.image_path
         and (storage.foldername(o.name))[1] = v_old.id::text) then
    v_bad := v_bad || 'image_path'::text;
  end if;
  if cardinality(v_bad) > 0 then
    raise exception using errcode = 'P0001', message = 'invalid_event',
      detail = 'Check the marked fields.',
      hint = (select jsonb_agg(distinct f) from unnest(v_bad) as f)::text;
  end if;
  if public.has_contact_details(v_new.title)
     or coalesce(public.has_contact_details(v_new.description), false) then
    raise exception using errcode = 'P0001', message = 'contains_contact_details',
      detail = 'Leave out phone numbers, links and handles.';
  end if;

  if v_old.id is null then
    if (select count(*) from public.events e
        where e.partner_id = v_partner and e.approved_at is null and e.cancelled_at is null
          and e.starts_at > now()) >= 20 then
      raise exception using errcode = 'P0001', message = 'invalid_event',
        detail = 'You have 20 events waiting. Finish or cancel one first.', hint = '[]';
    end if;
    insert into public.events (partner_id, city_code, venue_id, title, description, starts_at,
      ends_at, capacity, age_min, age_max, target_women_share, price_paise, is_test,
      submitted_at)
    values (v_partner, v_city, v_new.venue_id, v_new.title, v_new.description, v_new.starts_at,
      v_new.ends_at, v_new.capacity, v_new.age_min, v_new.age_max, v_new.target_women_share,
      v_new.price_paise, coalesce(v_venue.is_test, false),
      case when v_submit then now() end)
    returning id into v_id;
  else
    update public.events e
    set venue_id = v_new.venue_id, title = v_new.title, description = v_new.description,
        starts_at = v_new.starts_at, ends_at = v_new.ends_at, capacity = v_new.capacity,
        age_min = v_new.age_min, age_max = v_new.age_max,
        target_women_share = v_new.target_women_share, price_paise = v_new.price_paise,
        image_path = v_new.image_path, is_test = coalesce(v_venue.is_test, false),
        submitted_at = case when v_submit then coalesce(e.submitted_at, now()) end,
        review_note = case when v_submit then null else e.review_note end
    where e.id = v_old.id;
    v_id := v_old.id;
  end if;
  return public.partner_event_json(v_id);
end $$;
grant execute on function public.partner_event_save(jsonb, boolean) to authenticated;

create function public.partner_event_cancel(event_id uuid, reason text) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_partner uuid := public.require_partner();
  v_reason text := btrim(coalesce(partner_event_cancel.reason, ''));
  v_event public.events;
begin
  select * into v_event from public.events e
  where e.id = partner_event_cancel.event_id and e.partner_id = v_partner for update;
  if v_event.id is null or v_event.cancelled_at is not null or v_event.ends_at <= now() then
    raise exception using errcode = 'P0001', message = 'not_editable',
      detail = 'This event can''t be cancelled.';
  end if;
  if char_length(v_reason) not between 3 and 300 then
    raise exception using errcode = 'P0001', message = 'invalid_event',
      detail = 'Say why, in a few words.', hint = '["reason"]';
  end if;
  perform public.cancel_event(v_event.id, v_reason);
  perform public.audit('partner', 'event_cancel', 'event', v_event.id::text,
    jsonb_build_object('reason', v_reason));
end $$;
grant execute on function public.partner_event_cancel(uuid, text) to authenticated;

create function public.guest_initial(p_user_id uuid) returns text
language sql stable security definer set search_path = '' as $$
  select upper(left(w.words[cardinality(w.words)], 1))
  from (select regexp_split_to_array(btrim(d.legal_name), '\s+') as words
        from public.private_details d where d.user_id = p_user_id) w
  where cardinality(w.words) > 1;
$$;

create function public.partner_guest_list(event_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_partner uuid := public.require_partner();
  v_event uuid;
begin
  select e.id into v_event from public.events e
  where e.id = partner_guest_list.event_id and e.partner_id = v_partner;
  if v_event is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such event.';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'guest_ref', r.guest_ref,
             'first_name', p.first_name,
             'initial', public.guest_initial(r.user_id),
             'verified', p.onboarding_state in ('approved', 'active', 'paused'),
             'status', r.status,
             'checked_in_at', r.checked_in_at)
             order by r.status, p.first_name, r.guest_ref)
    from public.event_rsvps r join public.profiles p on p.id = r.user_id
    where r.event_id = v_event and r.status <> 'cancelled'), '[]'::jsonb);
end $$;
grant execute on function public.partner_guest_list(uuid) to authenticated;

create function public.partner_check_in(event_id uuid, ticket_code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_partner uuid := public.require_partner();
  v_code text := btrim(coalesce(partner_check_in.ticket_code, ''));
  v_event public.events;
  v_rsvp public.event_rsvps;
  v_already boolean;
begin
  select * into v_event from public.events e
  where e.id = partner_check_in.event_id and e.partner_id = v_partner for update;
  if v_event.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such event.';
  end if;
  if v_event.approved_at is null or v_event.cancelled_at is not null
     or now() < v_event.starts_at - interval '2 hours' or now() >= v_event.ends_at then
    raise exception using errcode = 'P0001', message = 'not_open',
      detail = 'Check-in opens two hours before the start and closes at the end.';
  end if;
  select * into v_rsvp from public.event_rsvps r where r.ticket_code = v_code for update;
  if v_rsvp.event_id is distinct from v_event.id then
    -- Only another of this host's own events is named as such.
    if exists (select 1 from public.events e
               where e.id = v_rsvp.event_id and e.partner_id = v_partner) then
      raise exception using errcode = 'P0001', message = 'wrong_event',
        detail = 'That ticket is for another of your events.';
    end if;
    raise exception using errcode = 'P0001', message = 'ticket_invalid',
      detail = 'That ticket isn''t valid.';
  end if;
  -- Someone on hold or gone is turned away with the same words.
  if v_rsvp.status <> 'going' or not public.member_can_meet(v_rsvp.user_id) then
    raise exception using errcode = 'P0001', message = 'ticket_invalid',
      detail = 'That ticket isn''t valid.';
  end if;
  v_already := v_rsvp.checked_in_at is not null;
  if not v_already then
    update public.event_rsvps r set checked_in_at = now()
    where r.event_id = v_rsvp.event_id and r.user_id = v_rsvp.user_id
    returning r.checked_in_at into v_rsvp.checked_in_at;
  end if;
  return jsonb_build_object(
    'first_name', (select p.first_name from public.profiles p where p.id = v_rsvp.user_id),
    'initial', public.guest_initial(v_rsvp.user_id),
    'checked_in_at', v_rsvp.checked_in_at,
    'already', v_already);
end $$;
grant execute on function public.partner_check_in(uuid, text) to authenticated;

---------------------------------------------------------------------------
-- Codes and money
---------------------------------------------------------------------------
create function public.partner_code_json(p_code public.partner_codes) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'code', (p_code).code,
    'event_id', (p_code).event_id,
    'uses', (p_code).uses,
    'max_uses', (p_code).max_uses,
    'is_active', (p_code).is_active,
    'url', nullif(rtrim(public.cfg('site_url') #>> '{}', '/'), '')
           || case when (p_code).event_id is null then '/p/' else '/e/' end || (p_code).code);
$$;

create function public.partner_codes_list() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_partner uuid := public.require_partner();
begin
  return coalesce((
    select jsonb_agg(public.partner_code_json(c) order by c.created_at desc, c.code)
    from public.partner_codes c where c.partner_id = v_partner), '[]'::jsonb);
end $$;
grant execute on function public.partner_codes_list() to authenticated;

create function public.partner_code_create(
  code text default null, event_id uuid default null, max_uses int default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_partner uuid := public.require_partner();
  v_code text := nullif(public.normalize_code(partner_code_create.code), '');
  v_row public.partner_codes;
  v_made boolean := v_code is null;
begin
  if (v_code is not null and v_code !~ '^[A-Z0-9]{4,20}$')
     or partner_code_create.max_uses not between 1 and 100000
     or (partner_code_create.event_id is not null and not exists (
           select 1 from public.events e
           where e.id = partner_code_create.event_id and e.partner_id = v_partner
             and e.cancelled_at is null))
     or (select count(*) from public.partner_codes c where c.partner_id = v_partner) >= 100 then
    raise exception using errcode = 'P0001', message = 'invalid_code',
      detail = 'Use 4 to 20 letters and numbers, for one of your events, and a sensible limit.';
  end if;
  loop
    if v_made then
      v_code := public.random_code(8);
    end if;
    if not exists (select 1 from public.invites i where i.code = v_code) then
      insert into public.partner_codes (code, partner_id, event_id, max_uses)
      values (v_code, v_partner, partner_code_create.event_id, partner_code_create.max_uses)
      on conflict (code) do nothing
      returning * into v_row;
    end if;
    exit when v_row.code is not null;
    if not v_made then
      raise exception using errcode = 'P0001', message = 'code_taken',
        detail = 'That code is in use. Try another.';
    end if;
  end loop;
  return public.partner_code_json(v_row);
end $$;
grant execute on function public.partner_code_create(text, uuid, int) to authenticated;

create function public.ist_month(p_at timestamptz) returns date
language sql immutable set search_path = '' as $$
  select date_trunc('month', p_at at time zone 'Asia/Kolkata')::date;
$$;

create function public.partner_ledger_list(month date default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_partner uuid := public.require_partner();
  v_month date := date_trunc('month',
    coalesce(partner_ledger_list.month, public.ist_month(now())))::date;
begin
  return jsonb_build_object(
    'months', coalesce((
      select jsonb_agg(jsonb_build_object('month', m.month, 'total_paise', m.total)
               order by m.month desc)
      from (select public.ist_month(l.created_at) as month, sum(l.amount_paise) as total
            from public.partner_ledger l where l.partner_id = v_partner group by 1) m),
      '[]'::jsonb),
    'lines', coalesce((
      select jsonb_agg(jsonb_build_object('id', l.id, 'at', l.created_at,
               'kind', case when l.amount_paise >= 0 then 'share' else 'reversal' end,
               'amount_paise', l.amount_paise) order by l.created_at desc, l.id)
      from public.partner_ledger l
      where l.partner_id = v_partner and public.ist_month(l.created_at) = v_month),
      '[]'::jsonb));
end $$;
grant execute on function public.partner_ledger_list(date) to authenticated;

-- Members they brought, how many passed the identity check, date passes paid
-- and not given back, and the share, since p_since.
create function public.partner_figures(p_partner_id uuid, p_since timestamptz) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'members_brought', (select count(*) from public.partner_members m
                        where m.partner_id = p_partner_id and m.attributed_at >= p_since),
    'verified', (select count(*) from public.partner_members m
                 where m.partner_id = p_partner_id and exists (
                   select 1 from public.verifications v
                   where v.user_id = m.user_id and v.status = 'passed'
                     and coalesce(v.completed_at, v.created_at) >= p_since)),
    'passes', (select count(*) from (
                 select l.payment_id from public.partner_ledger l
                 where l.partner_id = p_partner_id and l.payment_id is not null
                 group by l.payment_id
                 having sum(l.amount_paise) > 0
                   and min(l.created_at) >= p_since) x),
    'share_paise', (select coalesce(sum(l.amount_paise), 0) from public.partner_ledger l
                    where l.partner_id = p_partner_id and l.created_at >= p_since));
$$;

create function public.partner_dashboard() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_partner uuid := public.require_partner();
  v_month timestamptz := public.ist_month(now())::timestamp at time zone 'Asia/Kolkata';
begin
  return jsonb_build_object(
    'partner', (select jsonb_build_object('id', p.id, 'name', p.name, 'kind', p.kind,
                  'city_code', p.city_code, 'share_bps', p.share_bps,
                  'share_months', p.share_months)
                from public.partners p where p.id = v_partner),
    'month', public.partner_figures(v_partner, v_month),
    'all_time', public.partner_figures(v_partner, '-infinity'),
    'referral', (select jsonb_build_object('code', c.code,
                   'url', public.partner_code_json(c) ->> 'url')
                 from public.partner_codes c
                 where c.partner_id = v_partner and c.event_id is null and c.is_active
                   and (c.max_uses is null or c.uses < c.max_uses)
                 order by c.created_at, c.code limit 1),
    'upcoming', coalesce((
      select jsonb_agg(public.partner_event_json(e.id) order by e.starts_at, e.id)
      from public.events e
      where e.partner_id = v_partner and e.cancelled_at is null and e.ends_at > now()),
      '[]'::jsonb));
end $$;
grant execute on function public.partner_dashboard() to authenticated;

---------------------------------------------------------------------------
-- Staff
---------------------------------------------------------------------------
create function public.admin_partner_json(p_partner_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', p.id, 'name', p.name, 'kind', p.kind, 'city_code', p.city_code,
    'contact_email', p.contact_email, 'share_bps', p.share_bps,
    'share_months', p.share_months, 'is_active', p.is_active, 'vetted_at', p.vetted_at,
    'vetting', p.vetting, 'live', public.partner_is_live(p.id),
    'held', public.partner_is_held(p.id), 'created_at', p.created_at,
    'users', (select count(*) from public.partner_users u where u.partner_id = p.id),
    'events', (select count(*) from public.events e where e.partner_id = p.id))
  from public.partners p where p.id = p_partner_id;
$$;

create function public.admin_partners() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(public.admin_partner_json(p.id) order by p.name, p.id)
    from public.partners p), '[]'::jsonb);
end $$;
grant execute on function public.admin_partners() to authenticated;

create function public.admin_partner_save(partner jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_form jsonb := case when jsonb_typeof(admin_partner_save.partner) = 'object'
                       then admin_partner_save.partner else '{}'::jsonb end;
  v_old public.partners;
  v_id uuid;
  v_bad text[] := array[]::text[];
  v_field record;
  v_name text;
  v_kind text;
  v_city text;
  v_email text;
  v_bps int;
  v_months int;
  v_active text;
  v_event record;
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  if nullif(v_form ->> 'id', '') is not null then
    begin
      v_id := (v_form ->> 'id')::uuid;
    exception when others then v_id := null;
    end;
    select * into v_old from public.partners p where p.id = v_id for update;
    if v_old.id is null then
      raise exception using errcode = 'P0001', message = 'invalid_partner',
        detail = 'No such partner.', hint = '["id"]';
    end if;
  end if;

  v_field := public.event_field(v_form, 'name', v_old.name, 'text', v_bad);
  v_name := v_field.value;
  v_field := public.event_field(v_form, 'kind', v_old.kind::text, 'text', v_bad);
  v_kind := v_field.value;
  v_field := public.event_field(v_form, 'city_code', v_old.city_code, 'text', v_bad);
  v_city := v_field.value;
  v_field := public.event_field(v_form, 'contact_email', v_old.contact_email::text, 'text',
    v_bad);
  v_email := v_field.value;
  v_field := public.event_field(v_form, 'share_bps',
    coalesce(v_old.share_bps, 2500)::text, 'int', v_bad);
  v_bps := v_field.value::int; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'share_months',
    coalesce(v_old.share_months, 6)::text, 'int', v_bad);
  v_months := v_field.value::int; v_bad := v_field.bad;
  v_active := coalesce(v_form ->> 'is_active', coalesce(v_old.is_active, true)::text);

  if coalesce(char_length(v_name), 0) not between 1 and 80 then
    v_bad := v_bad || 'name'::text;
  end if;
  if v_kind is null or not (v_kind = any (enum_range(null::public.partner_kind)::text[])) then
    v_bad := v_bad || 'kind'::text;
  end if;
  if v_city is null or not exists (select 1 from public.cities c where c.code = v_city) then
    v_bad := v_bad || 'city_code'::text;
  end if;
  if v_email is null or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    v_bad := v_bad || 'contact_email'::text;
  end if;
  if v_bps is null or v_bps not between 0 and 5000 then
    v_bad := v_bad || 'share_bps'::text;
  end if;
  if v_months is null or v_months not between 0 and 36 then
    v_bad := v_bad || 'share_months'::text;
  end if;
  if v_active not in ('true', 'false') then
    v_bad := v_bad || 'is_active'::text;
  end if;
  if cardinality(v_bad) > 0 then
    raise exception using errcode = 'P0001', message = 'invalid_partner',
      detail = 'Check the marked fields.',
      hint = (select jsonb_agg(distinct f) from unnest(v_bad) as f)::text;
  end if;

  if v_old.id is null then
    insert into public.partners (name, kind, city_code, contact_email, share_bps,
      share_months, is_active)
    values (v_name, v_kind::public.partner_kind, v_city, v_email, v_bps, v_months,
      v_active::boolean)
    returning id into v_id;
  else
    update public.partners p
    set name = v_name, kind = v_kind::public.partner_kind, city_code = v_city,
        contact_email = v_email, share_bps = v_bps, share_months = v_months,
        is_active = v_active::boolean
    where p.id = v_old.id;
    v_id := v_old.id;
    -- A host that is switched off can't run anything: guests are told now.
    if v_old.is_active and not v_active::boolean then
      for v_event in
        select e.id from public.events e
        where e.partner_id = v_id and e.cancelled_at is null and e.ends_at > now()
        order by e.id
      loop
        perform public.cancel_event(v_event.id, 'The host is no longer with us.');
      end loop;
    end if;
  end if;
  perform public.audit('staff', 'partner_save', 'partner', v_id::text,
    v_form - 'contact_email');
  return public.admin_partner_json(v_id);
end $$;
grant execute on function public.admin_partner_save(jsonb) to authenticated;

create function public.admin_partner_vet(partner_id uuid, checklist jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner']::public.staff_role[]);
  v_id uuid := admin_partner_vet.partner_id;
  v_list jsonb := admin_partner_vet.checklist;
  v_keys constant text[] :=
    array['video_call', 'two_references', 'venue_permission', 'code_of_conduct'];
  v_record jsonb;
begin
  if not exists (select 1 from public.partners p where p.id = v_id)
     or coalesce(jsonb_typeof(v_list), '') <> 'object'
     or exists (select 1 from jsonb_each(v_list) as x
                where (x.key = any (v_keys) and jsonb_typeof(x.value) <> 'boolean')
                   or x.key <> all (v_keys || 'note'::text))
     or char_length(v_list ->> 'note') > 500 then
    raise exception using errcode = 'P0001', message = 'invalid_partner',
      detail = 'Tick each check that was done, with a short note if needed.';
  end if;
  select jsonb_object_agg(k, coalesce((v_list ->> k)::boolean, false)) into v_record
  from unnest(v_keys) as k;
  v_record := v_record || jsonb_build_object(
    'note', nullif(btrim(coalesce(v_list ->> 'note', '')), ''), 'by', v_staff, 'at', now());
  update public.partners p
  set vetting = v_record,
      vetted_at = case when public.vetting_complete(v_record)
                       then coalesce(p.vetted_at, now()) end
  where p.id = v_id;
  perform public.audit('staff', 'partner_vet', 'partner', v_id::text, v_record - 'note');
  return public.admin_partner_json(v_id);
end $$;
grant execute on function public.admin_partner_vet(uuid, jsonb) to authenticated;

create function public.admin_partner_users(partner_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  if not exists (select 1 from public.partners p where p.id = admin_partner_users.partner_id)
  then
    raise exception using errcode = 'P0001', message = 'invalid_partner',
      detail = 'No such partner.';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('user_id', u.id, 'email', u.email,
             'added_at', pu.created_at, 'last_sign_in_at', u.last_sign_in_at)
             order by pu.created_at, u.id)
    from public.partner_users pu join auth.users u on u.id = pu.user_id
    where pu.partner_id = admin_partner_users.partner_id), '[]'::jsonb);
end $$;
grant execute on function public.admin_partner_users(uuid) to authenticated;

create function public.admin_partner_user_remove(user_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare v_partner uuid;
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  delete from public.partner_users pu where pu.user_id = admin_partner_user_remove.user_id
  returning pu.partner_id into v_partner;
  if v_partner is null then
    raise exception using errcode = 'P0001', message = 'invalid_partner',
      detail = 'That person has no partner access.';
  end if;
  perform public.audit('staff', 'partner_removed', 'account',
    admin_partner_user_remove.user_id::text, jsonb_build_object('partner_id', v_partner));
end $$;
grant execute on function public.admin_partner_user_remove(uuid) to authenticated;

create function public.admin_events_queue() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'event_id', e.id, 'title', e.title, 'description', e.description,
             'image_url', public.public_file_url('event-assets', e.image_path),
             'partner', jsonb_build_object('id', p.id, 'name', p.name, 'kind', p.kind,
               'live', public.partner_is_live(p.id),
               'vetted', p.vetted_at is not null and public.vetting_complete(p.vetting)),
             'city_code', e.city_code, 'venue', public.venue_json(e.venue_id),
             'starts_at', e.starts_at, 'ends_at', e.ends_at, 'capacity', e.capacity,
             'age_min', e.age_min, 'age_max', e.age_max,
             'target_women_share', e.target_women_share, 'price_paise', e.price_paise,
             'is_test', e.is_test, 'submitted_at', e.submitted_at)
             order by e.submitted_at, e.id)
    from public.events e join public.partners p on p.id = e.partner_id
    where e.submitted_at is not null and e.approved_at is null and e.cancelled_at is null
      and e.starts_at > now()), '[]'::jsonb);
end $$;
grant execute on function public.admin_events_queue() to authenticated;

create function public.admin_event_decide(event_id uuid, decision text, note text default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_note text := nullif(btrim(coalesce(admin_event_decide.note, '')), '');
  v_event public.events;
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  if admin_event_decide.decision is null
     or admin_event_decide.decision not in ('approve', 'request_changes') then
    raise exception using errcode = 'P0001', message = 'invalid_decision',
      detail = 'Approve it or ask for changes.';
  end if;
  select * into v_event from public.events e
  where e.id = admin_event_decide.event_id for update;
  if v_event.id is null or v_event.submitted_at is null or v_event.approved_at is not null
     or v_event.cancelled_at is not null or v_event.starts_at <= now() then
    raise exception using errcode = 'P0001', message = 'not_pending',
      detail = 'This event isn''t waiting for a decision.';
  end if;
  if admin_event_decide.decision = 'approve' then
    if not exists (select 1 from public.partners p
                   where p.id = v_event.partner_id and p.is_active and p.vetted_at is not null
                     and public.vetting_complete(p.vetting)) then
      raise exception using errcode = 'P0001', message = 'partner_not_vetted',
        detail = 'Finish vetting this host before approving their events.';
    end if;
    update public.events e set approved_at = now(), review_note = null where e.id = v_event.id;
  else
    if coalesce(char_length(v_note), 0) not between 5 and 500 then
      raise exception using errcode = 'P0001', message = 'note_required',
        detail = 'Say what needs to change.';
    end if;
    update public.events e set submitted_at = null, review_note = v_note
    where e.id = v_event.id;
  end if;
  perform public.audit('staff', 'event_' || admin_event_decide.decision, 'event',
    v_event.id::text, jsonb_build_object('note', v_note));
  return jsonb_build_object('event_id', v_event.id,
    'status', case when admin_event_decide.decision = 'approve' then 'live' else 'draft' end);
end $$;
grant execute on function public.admin_event_decide(uuid, text, text) to authenticated;

-- As before; the events queue counts only what a host has sent for approval.
create or replace function public.admin_home() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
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
    select coalesce(array_agg(v.created_at), '{}'),
           count(*) filter (where v.created_at < now() - interval '48 hours')
    into v_times, v_late
    from public.verifications v
    where v.provider = 'manual' and v.status = 'pending' and v.user_id <> v_staff;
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
    select coalesce(array_agg(d.requested_at), '{}'),
           count(*) filter (where d.requested_at < now() - interval '72 hours')
    into v_times, v_late
    from public.data_requests d where d.status in ('pending', 'processing');
    v_queues := v_queues || public.queue_summary('data_requests', v_times, v_late);
  end if;

  return jsonb_build_object(
    'queues', v_queues,
    'alerts', coalesce((
      select jsonb_agg(jsonb_build_object('id', a.id, 'kind', a.kind, 'severity', a.severity,
               'text', a.text, 'at', a.created_at) order by a.severity, a.created_at)
      from public.ops_alerts a where a.resolved_at is null and a.acked_at is null),
      '[]'::jsonb));
end $$;
