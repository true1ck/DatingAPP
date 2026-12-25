-- What holds introductions back, told to the member; the same for staff on the
-- member page; and both in the member's copy of their data.

create function public.get_standing() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_member();
  v_p public.profiles;
  v_check public.selfie_checks;
  v_open boolean;
begin
  select * into v_p from public.profiles p where p.id = v_uid;
  select * into v_check from public.selfie_checks c
  where c.user_id = v_uid and c.done_at is null;
  select c.weekly_matching_open into v_open from public.cities c where c.code = v_p.city_code;
  return jsonb_strip_nulls(jsonb_build_object(
    'pause', case when v_p.cooldown_until > now() then jsonb_build_object(
      'until', v_p.cooldown_until,
      'reason', case when exists (select 1 from public.date_cancellations c
                                  where c.user_id = v_uid
                                    and c.paused_until = v_p.cooldown_until)
                     then 'cancellations' else 'missed_date' end) end,
    'new_selfie', case when v_check.id is not null
        and v_p.onboarding_state in ('approved', 'active', 'paused') then jsonb_build_object(
      'id', v_check.id,
      -- Who said the photos didn't match is not for them.
      'reason', case when v_check.reason = 'did_not_match' then 'check'
                     else v_check.reason end,
      'due_by', v_check.due_by,
      'waiting', v_check.selfie_at is not null,
      'held', public.selfie_check_holds(v_uid),
      'refused', v_check.refused_note) end,
    'matching_ages', case when v_open and v_p.onboarding_state in ('approved', 'active', 'paused')
        and not public.age_is_matched(v_uid) then public.cfg('matching_age_range') end));
end $$;
grant execute on function public.get_standing() to authenticated;

create function public.admin_member_standing(user_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare v_uid uuid := admin_member_standing.user_id;
begin
  perform public.require_staff(array['owner', 'safety']::public.staff_role[]);
  return jsonb_build_object(
    'cancellations', coalesce((
      select jsonb_agg(jsonb_build_object('at', c.cancelled_at, 'late', c.late,
               'paused_until', c.paused_until) order by c.cancelled_at desc)
      from public.date_cancellations c
      where c.user_id = v_uid and c.cancelled_at > now() - interval '90 days'), '[]'::jsonb),
    'selfie_check', (
      select jsonb_build_object('id', c.id, 'reason', c.reason, 'asked_at', c.asked_at,
        'due_by', c.due_by, 'selfie_at', c.selfie_at, 'note', c.staff_note,
        'held', public.selfie_check_holds(v_uid))
      from public.selfie_checks c where c.user_id = v_uid and c.done_at is null),
    'last_checked_at', (select max(c.done_at) from public.selfie_checks c
                        where c.user_id = v_uid and c.passed),
    'face_kept', exists (select 1 from public.banned_faces f
                         where f.banned_user_id = v_uid and f.removed_at is null
                           and f.image_path is not null));
end $$;
grant execute on function public.admin_member_standing(uuid) to authenticated;

---------------------------------------------------------------------------
-- The member's copy
---------------------------------------------------------------------------
create function public.export_checks(p_user_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'selfie_checks', coalesce((
      select jsonb_agg(jsonb_build_object(
               'asked_at', c.asked_at,
               'why', case c.reason when 'yearly' then 'a year had passed'
                        when 'photos' then 'most photos were new'
                        else 'we asked to check' end,
               'selfie_sent_at', c.uploaded_at, 'checked_at', c.done_at,
               'accepted', c.passed, 'what_we_told_you', c.refused_note,
               'selfie_deleted_at', c.selfie_deleted_at) order by c.asked_at)
      from public.selfie_checks c where c.user_id = p_user_id), '[]'::jsonb),
    'date_cancellations', coalesce((
      select jsonb_agg(jsonb_build_object('at', c.cancelled_at,
               'less_than_6_hours_ahead', c.late,
               'introductions_paused_until', c.paused_until) order by c.cancelled_at)
      from public.date_cancellations c where c.user_id = p_user_id), '[]'::jsonb),
    'face_kept_after_ban', (
      select jsonb_build_object('since', f.banned_at, 'picture_kept', f.image_path is not null)
      from public.banned_faces f
      where f.banned_user_id = p_user_id and f.removed_at is null));
$$;
grant execute on function public.export_checks(uuid) to service_role;

-- export_data with the above, under its own name so that neither has to be
-- redefined when the other grows. export-build calls this one.
create function public.export_data_all(p_user_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select x.data || public.export_checks(p_user_id) || jsonb_build_object(
    'worked_out_about_you',
    -- A pause comes from cancelling too, not only from a missed date.
    ((x.data -> 'worked_out_about_you') - 'paused_after_no_show_until')
      || jsonb_build_object('introductions_paused_until',
           x.data -> 'worked_out_about_you' -> 'paused_after_no_show_until'))
  from (select public.export_data(p_user_id) as data) x;
$$;
grant execute on function public.export_data_all(uuid) to service_role;
