-- Introducing by hand: who each person wants to meet, whether two can be
-- introduced before any note is written, and suggestions when the week's run
-- doesn't exist yet. `hand_pick_problem` stays the one rule.

create function public.admin_match_wants(user_ids uuid[], with_id uuid default null)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  return coalesce((
    select jsonb_object_agg(p.id, jsonb_build_object(
      'interested_in', to_jsonb(p.interested_in),
      'age_min', a.value -> 'min', 'age_max', a.value -> 'max',
      'age_must', coalesce(a.importance = 'must', false),
      'problem', case when admin_match_wants.with_id is not null
        and admin_match_wants.with_id <> p.id
        then public.hand_pick_problem(admin_match_wants.with_id, p.id) end))
    from public.profiles p
    left join public.preferences a on a.user_id = p.id and a.attribute = 'age'
    where p.id = any (admin_match_wants.user_ids[1:200])
      and p.onboarding_state in ('approved', 'active')), '{}'::jsonb);
end $$;
grant execute on function public.admin_match_wants(uuid[], uuid) to authenticated;

-- Everyone this member could be introduced to today, longest without one first.
create function public.admin_hand_candidates(user_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_me public.profiles;
  v_out jsonb;
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  select * into v_me from public.profiles p
  where p.id = admin_hand_candidates.user_id and public.member_is_safe(p.id);
  if v_me.id is null then
    return '[]'::jsonb;
  end if;
  select coalesce(jsonb_agg(public.review_mini_profile(x.id)
           order by x.last_intro_at nulls first, x.created_at, x.id), '[]'::jsonb)
  into v_out
  from (
    select p.id, p.last_intro_at, p.created_at from public.profiles p
    where p.city_code = v_me.city_code and p.id <> v_me.id
      and p.onboarding_state in ('approved', 'active')
      -- The cheap half first; the whole rule decides.
      and p.gender = any (v_me.interested_in) and v_me.gender = any (p.interested_in)
      and public.hand_pick_problem(v_me.id, p.id) is null
    order by p.last_intro_at nulls first, p.created_at, p.id
    limit 25
  ) x;
  perform public.audit('staff', 'match_suggestions_viewed', 'profile', v_me.id::text);
  return v_out;
end $$;
grant execute on function public.admin_hand_candidates(uuid) to authenticated;
