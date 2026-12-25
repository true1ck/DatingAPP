-- DigiLocker is asked for the Aadhaar record or the driving licence, as the
-- member chooses, and someone who can't use it at all is checked by a person
-- on the staff video call instead of being left at the step.

-- As before (0023), also saying which record the link asked for.
create or replace function public.claim_verification_checks(p_limit int default 20) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_claimed jsonb;
begin
  update public.verifications v set status = 'expired', completed_at = now()
  where v.provider = 'cashfree' and v.status = 'pending'
    and v.step in ('digilocker', 'checking') and v.created_at < now() - interval '1 day';

  with due as (
    select v.id from public.verifications v
    where v.provider = 'cashfree' and v.status = 'pending'
      and v.step in ('digilocker', 'checking')
      and (v.next_check_at is null or v.next_check_at <= now())
    order by v.next_check_at nulls first
    limit least(greatest(coalesce(p_limit, 20), 1), 100)
    for update skip locked
  ), claimed as (
    update public.verifications v set next_check_at = now() + interval '50 seconds'
    from due where v.id = due.id
    returning v.*
  )
  select jsonb_agg(jsonb_build_object('verification_id', c.id, 'user_id', c.user_id,
           'ref', c.provider_ref, 'first_name', nullif(btrim(p.first_name), ''),
           'link_id', c.provider_state ->> 'link_id')
           || case when c.provider_state ? 'document'
                   then jsonb_build_object('document', c.provider_state ->> 'document')
                   else '{}'::jsonb end)
  into v_claimed
  from claimed c join public.profiles p on p.id = c.user_id;
  return coalesce(v_claimed, '[]'::jsonb);
end $$;

create function public.verification_without_digilocker() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := public.require_consented_member();
begin
  update public.verifications v set step = 'call'
  where v.user_id = v_uid and v.provider = 'cashfree' and v.status = 'pending'
    and v.step in ('digilocker', 'checking');
  if not found then
    raise exception using errcode = 'P0001', message = 'not_pending',
      detail = 'There is no ID check waiting for DigiLocker.';
  end if;
  return jsonb_build_object('step', 'call');
end $$;
grant execute on function public.verification_without_digilocker() to authenticated;
