-- Who is ready to be introduced in a city, for the warning shown when an owner
-- switches weekly introductions on: matching is meant to start at about 150
-- women and 150 men (docs/runbooks/production.md, section 12).
create function public.admin_city_pool(city_code text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_city public.cities;
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  select * into v_city from public.cities c where c.code = admin_city_pool.city_code;
  if v_city.code is null then
    raise exception using errcode = 'P0001', message = 'invalid_value', detail = 'No such city.';
  end if;
  -- Verified, profile approved, not paused, held or closed, and agreed to the
  -- notice in force. Test accounts only ever meet each other.
  return (
    select jsonb_build_object(
      'name', v_city.name,
      'weekly_matching_open', v_city.weekly_matching_open,
      'women', count(*) filter (where p.gender = 'woman'),
      'men', count(*) filter (where p.gender = 'man'),
      'nonbinary', count(*) filter (where p.gender = 'nonbinary'))
    from public.profiles p
    where p.city_code = v_city.code and p.onboarding_state in ('approved', 'active')
      and not p.is_test and public.member_is_safe(p.id) and public.has_core_consent(p.id));
end $$;
grant execute on function public.admin_city_pool(text) to authenticated;
