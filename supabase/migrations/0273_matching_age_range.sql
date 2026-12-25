-- The "matching age range" setting (app_config matching_age_range) was saved and
-- never read. Members outside it are now left out of the weekly and the event
-- runs, and so of swaps and of what a drop sends. Hand-picked introductions are
-- staff's own choice and are not limited.

create function public.age_is_matched(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    -- Counted as the engine counts it. No birth date yet is nothing to refuse.
    select p.birth_date is null
      or date_part('year', age(p.birth_date))::int
         between (public.cfg('matching_age_range') ->> 'min')::int
             and (public.cfg('matching_age_range') ->> 'max')::int
    from public.profiles p where p.id = p_user_id), false);
$$;
grant execute on function public.age_is_matched(uuid) to service_role, mila_engine;

-- As before (0252), within the ages matched.
create or replace function public.in_matching_pool(p_user_id uuid)
returns boolean
language sql stable security definer set search_path = '' as $$
  select public.member_is_safe(p_user_id) and public.has_core_consent(p_user_id)
    and public.age_is_matched(p_user_id) and exists (
      select 1 from public.profiles p
      join public.cities c on c.code = p.city_code
      where p.id = p_user_id and p.onboarding_state = 'active' and c.weekly_matching_open
        and (p.cooldown_until is null or p.cooldown_until < now()));
$$;
