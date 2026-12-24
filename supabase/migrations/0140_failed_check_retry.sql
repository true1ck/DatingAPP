-- A check that failed, or ran out, was answered as 'done', which the app showed
-- as "You're verified." with no way to take another. Such a check now answers
-- 'start'. Someone under age is not offered one: that account is being closed.

-- As before (0023), but for the step of a check that did not pass.
create or replace function public.get_verification() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_member();
  v_row public.verifications;
  v_today int;
begin
  select count(*) into v_today from public.verifications v
  where v.user_id = v_uid and v.created_at > now() - interval '1 day';
  select * into v_row from public.verifications v
  where v.user_id = v_uid
  order by (v.status = 'passed') desc, v.created_at desc, v.attempts desc limit 1;

  return jsonb_build_object(
    'status', coalesce(v_row.status::text, 'none'),
    'provider', coalesce(v_row.provider, public.cfg('verification_mode') #>> '{}'),
    'step', case when v_row.id is null then 'start'
                 when v_row.status = 'pending' then v_row.step
                 when v_row.status = 'passed' or v_row.failure_reason = 'underage' then 'done'
                 else 'start' end,
    'attempts_today', v_today,
    'attempts_left', greatest(3 - v_today, 0),
    'failure_reason', case
      when v_row.status is distinct from 'failed' then null
      when v_row.failure_reason in ('liveness', 'face_mismatch', 'document', 'name',
                                    'underage', 'provider') then v_row.failure_reason
      else 'other' end,
    'call_window', public.cfg('verification_call_window'),
    'started_at', v_row.created_at);
end $$;
