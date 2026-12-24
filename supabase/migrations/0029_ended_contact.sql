-- What two members still see of each other once contact has ended, and what a
-- member on hold sees of anyone.

---------------------------------------------------------------------------
-- When contact has ended
---------------------------------------------------------------------------
-- p_by ended it: they blocked p_about, or reported them for something serious.
-- A dismissed report stays ended: the reporter asked for that either way.
create function public.contact_ended_by(p_by uuid, p_about uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
      select 1 from public.blocks k
      where k.blocker_id = p_by and k.blocked_id = p_about)
    or exists (
      select 1 from public.reports r
      where r.reporter_id = p_by and r.reported_id = p_about
        and r.priority in ('p0', 'p1'));
$$;

-- Every list, profile, date, chat and payment rule asks this one.
create or replace function public.pair_is_blocked(p_one uuid, p_two uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.contact_ended_by(p_one, p_two) or public.contact_ended_by(p_two, p_one);
$$;
comment on function public.pair_is_blocked(uuid, uuid) is
  'Contact has ended: blocked either way, or a P0 or P1 report either way.';

create function public.member_is_suspended(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles p
                 where p.id = p_user_id and p.suspended_at is not null);
$$;

---------------------------------------------------------------------------
-- Profiles, photos and lists
---------------------------------------------------------------------------
-- A suspended member sees nobody else until it is lifted. Photos follow from
-- this: can_see_photos asks it first.
create or replace function public.can_see_profile(target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.caller_is_open()
    and not public.member_is_suspended(auth.uid())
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
    and not public.pair_is_blocked(auth.uid(), target);
$$;

create or replace function public.event_peers(p_one uuid, p_two uuid, p_event_id uuid default null)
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
    and not public.pair_is_blocked(p_one, p_two)
    and public.member_is_safe(p_one) and public.member_is_safe(p_two);
$$;

-- Introductions carry a note about the other person, so they go too.
create or replace function public.intro_is_listed(p_intro public.introductions, p_viewer uuid)
returns boolean
language sql stable security definer set search_path = '' as $$
  select p_intro.sent_at is not null
    and p_intro.status in ('sent', 'mutual', 'closed', 'expired')
    and p_viewer in (p_intro.a_id, p_intro.b_id)
    and not public.pair_is_blocked(p_intro.a_id, p_intro.b_id)
    and not public.member_is_suspended(p_viewer)
    and exists (
      select 1 from public.profiles p
      where p.id = case when p_intro.a_id = p_viewer then p_intro.b_id else p_intro.a_id end
        and p.deleted_at is null and p.onboarding_state not in ('banned', 'deleted'));
$$;

-- A journey time says roughly where the other person is, so it needs the same
-- right to see them as their card does.
create or replace function public.slot_json(
  p_slot_id uuid, p_viewer uuid, p_available boolean, p_other uuid default null
) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'slot_id', s.id,
    'venue', public.venue_json(v.id),
    'starts_at', s.starts_at,
    'duration_min', s.duration_min,
    'my_travel_minutes',
      (select public.travel_minutes(p.area_id, v.area_id) from public.profiles p
       where p.id = p_viewer),
    'their_travel_minutes',
      (select (ceil(public.travel_minutes(p.area_id, v.area_id) / 15.0) * 15)::int
       from public.profiles p
       where p.id = p_other and not public.member_is_suspended(p_viewer)),
    'available', p_available)
  from public.venue_slots s join public.venues v on v.id = s.venue_id
  where s.id = p_slot_id;
$$;

---------------------------------------------------------------------------
-- The card in old dates and chats
---------------------------------------------------------------------------
-- Dates and chats outlive contact, so the card in them gives only what the
-- viewer may still have:
--   the other person ended it, or their account is closed: no name, the age as
--     it was at the introduction, no area, no photo, nothing about the account;
--   the viewer ended it, or is suspended: no area.
-- The shape never changes; apps read every field.
create or replace function public.member_card(p_user_id uuid, p_with_photo boolean default true)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_viewer uuid := auth.uid();
  v_p public.profiles;
  v_gone boolean := false;
  v_no_area boolean := false;
  v_as_of timestamptz := now();
begin
  select * into v_p from public.profiles p where p.id = p_user_id;
  if v_p.id is null then
    return null;
  end if;
  if v_viewer is not null and v_viewer <> p_user_id then
    v_gone := v_p.onboarding_state in ('banned', 'deleted') or v_p.deleted_at is not null
      or public.contact_ended_by(p_user_id, v_viewer);
    v_no_area := v_gone or public.contact_ended_by(v_viewer, p_user_id)
      or public.member_is_suspended(v_viewer);
  end if;
  if v_gone then
    v_as_of := coalesce((
      select i.sent_at from public.introductions i
      where i.a_id = least(v_viewer, p_user_id) and i.b_id = greatest(v_viewer, p_user_id)),
      v_as_of);
  end if;

  return jsonb_build_object(
    'id', v_p.id,
    'first_name', case when v_gone then 'A member' else v_p.first_name end,
    'age', date_part('year', age(v_as_of, v_p.birth_date))::int,
    'area', case when not v_no_area then
      (select a.name from public.areas a where a.id = v_p.area_id) end,
    'verified', not v_gone and v_p.onboarding_state in ('approved', 'active', 'paused'),
    'private_photos', not v_gone and v_p.private_photos,
    'photo', case when p_with_photo and not v_gone then (
      select public.photo_json(ph, p_user_id = v_viewer or public.can_see_photos(p_user_id))
      from public.photos ph
      where ph.user_id = p_user_id and ph.moderation = 'approved'
      order by ph.position limit 1) end);
end $$;
