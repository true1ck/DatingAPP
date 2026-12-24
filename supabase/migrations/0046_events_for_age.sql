-- As before (0025), without events outside the member's age group.
create or replace function public.list_events() returns jsonb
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
            and r.status in ('going', 'waitlisted')))
        -- Nothing they are too young or too old for, by their age on the day,
        -- unless they already have a place or are waiting for one.
        and (exists (
          select 1 from public.event_rsvps r
          where r.event_id = e.id and r.user_id = v_uid
            and r.status in ('going', 'waitlisted'))
          or exists (
          select 1 from public.profiles p
          where p.id = v_uid
            and date_part('year', age((e.starts_at at time zone 'Asia/Kolkata')::date, p.birth_date))
              between coalesce(e.age_min, 0) and coalesce(e.age_max, 200)))), '[]'::jsonb),
    'past', coalesce((
      select jsonb_agg(public.event_json(e.id, v_uid) order by e.starts_at desc, e.id)
      from public.events e
      join public.event_rsvps r on r.event_id = e.id and r.user_id = v_uid
      where r.checked_in_at is not null and e.ends_at <= now()
        and e.ends_at > now() - interval '60 days'), '[]'::jsonb));
end $$;
