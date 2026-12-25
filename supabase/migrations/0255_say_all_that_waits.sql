-- Being asked to agree again holds more than new introductions: the app shows
-- only the notice and the safety screens until then, and the message says so.
-- Staff also see who has not agreed before they pick someone by hand.

update public.notification_templates
set body = 'Open Mila and agree to it. Until you do, your introductions, chats and dates wait.'
where kind = 'notice_changed' and channel = 'push';

-- As before (0203), naming anyone who has not agreed.
create or replace function public.admin_match_wants(user_ids uuid[], with_id uuid default null)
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
      'problem', case
        when not public.has_core_consent(p.id)
          then 'Has not agreed to the current privacy notice yet.'
        when admin_match_wants.with_id is not null and admin_match_wants.with_id <> p.id then
          coalesce(
            (select 'Test members and real members can''t be introduced to each other.'
             from public.profiles w
             where w.id = admin_match_wants.with_id and w.is_test <> p.is_test),
            public.hand_pick_problem(admin_match_wants.with_id, p.id)) end))
    from public.profiles p
    left join public.preferences a on a.user_id = p.id and a.attribute = 'age'
    where p.id = any (admin_match_wants.user_ids[1:200])
      and p.onboarding_state in ('approved', 'active')), '{}'::jsonb);
end $$;
