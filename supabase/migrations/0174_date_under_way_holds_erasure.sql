-- Erasing an account takes its dates, and with a date go the other person's
-- check-ins and the link their friend follows. So a date whose check-in hours
-- are on holds the erasure too, as a safety case does: from an hour before it
-- starts until twelve hours after (checkin()).

-- As before (0026, erasure_is_held): an open safety case about them.
create function public.safety_case_open(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.reports r
                 where r.reported_id = p_user_id and r.priority in ('p0', 'p1')
                   and r.status in ('open', 'in_review'))
      or exists (select 1 from public.date_checkins c
                 join public.dates d on d.id = c.date_id
                 join public.introductions i on i.id = d.intro_id
                 where p_user_id in (i.a_id, i.b_id)
                   and c.escalated_at is not null and c.resolved_at is null);
$$;

-- Also a date just called off: the other person may already be there, and can
-- still ask for help about it. A confirmed date keeps its time when cancelled.
create function public.date_under_way(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.introductions i
    join public.dates d on d.intro_id = i.id
    join public.venue_slots s on s.id = d.slot_id
    where p_user_id in (i.a_id, i.b_id)
      and now() between s.starts_at - interval '1 hour' and s.starts_at + interval '12 hours');
$$;

create or replace function public.erasure_is_held(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.safety_case_open(p_user_id) or public.date_under_way(p_user_id);
$$;

-- As before (0026). Staff are told of a case to close; a date passes by itself.
create or replace function public.claim_erasures(p_limit int default 20) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_claimed jsonb;
begin
  if exists (select 1 from public.profiles p
             where p.erase_after <= now() and public.safety_case_open(p.id)) then
    perform public.raise_alert('erasure_held', 'warn', 'erasure_held',
      'An account due for erasure has an open safety case. Close the case.', null);
  else
    perform public.resolve_alert('erasure_held');
  end if;
  with due as (
    select p.id from public.profiles p
    where p.erase_after <= now() and p.onboarding_state in ('deleted', 'banned')
      and (p.erasing_at is null or p.erasing_at < now() - interval '1 hour')
      and not public.erasure_is_held(p.id) and not public.is_staff_account(p.id)
    order by p.erasing_at nulls first, p.erase_after
    limit least(greatest(coalesce(p_limit, 20), 1), 100)
    for update skip locked
  ), claimed as (
    update public.profiles p set erasing_at = now()
    from due where p.id = due.id
    returning p.id
  )
  select jsonb_agg(c.id) into v_claimed from claimed c;
  return coalesce(v_claimed, '[]'::jsonb);
end $$;
