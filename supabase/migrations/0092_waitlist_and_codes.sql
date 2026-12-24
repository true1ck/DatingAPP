-- A code used by someone on the waitlist closes their place in the line, so no
-- "it's your turn" follows later. Someone waiting for a city that isn't open is
-- asked before a code moves them to another one.

drop function public.redeem_code(text);
drop function public.redeem_code_now(text);

create function public.redeem_code_now(code text, move_city boolean default false) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_consented_member();
  v_code text := public.normalize_code(redeem_code_now.code);
  v_info jsonb;
  v_rows int;
  v_own public.cities;
  v_moving boolean := false;
begin
  -- Serialise concurrent redemptions of the same code before validating it.
  perform 1 from public.invites i where i.code = v_code for update;
  perform 1 from public.partner_codes c where c.code = v_code for update;

  -- Partner attribution is for people who join through a code, not for members
  -- who were already in.
  if public.is_admitted(v_uid) then
    return jsonb_build_object('already_member', true,
      'city_code', (select p.city_code from public.profiles p where p.id = v_uid));
  end if;

  v_info := public.code_info(v_code);

  select c.* into v_own from public.profiles p join public.cities c on c.code = p.city_code
  where p.id = v_uid;
  if v_own.code <> v_info ->> 'city_code' and not v_own.is_open then
    if not coalesce(redeem_code_now.move_city, false) then
      raise exception using errcode = 'P0001', message = 'other_city',
        detail = format('Mila isn''t open in %s yet. This code is for %s.', v_own.name,
          (select c.name from public.cities c where c.code = v_info ->> 'city_code'));
    end if;
    v_moving := true;
  end if;

  if v_info ->> 'kind' = 'invite' then
    update public.invites i set redeemed_by = v_uid, redeemed_at = now()
    where i.code = v_code and i.inviter_id <> v_uid;
    get diagnostics v_rows = row_count;
    if v_rows = 0 then
      raise exception using errcode = 'P0001', message = 'code_invalid',
        detail = 'You can''t use your own invite.';
    end if;
  else
    insert into public.partner_members (user_id, partner_id, code, share_until)
    select v_uid, c.partner_id, c.code, now() + make_interval(months => pt.share_months)
    from public.partner_codes c
    join public.partners pt on pt.id = c.partner_id
    where c.code = v_code;
    update public.partner_codes c set uses = c.uses + 1 where c.code = v_code;
  end if;

  update public.profiles p set city_code = v_info ->> 'city_code',
    area_id = case when v_moving then null else p.area_id end
  where p.id = v_uid and (p.city_code is null or v_moving);
  update public.waitlist w
  set admitted_at = now(),
      city_code = case when v_moving then v_info ->> 'city_code' else w.city_code end
  from public.private_details d
  where d.user_id = v_uid and w.phone_e164 = d.phone_e164 and w.admitted_at is null;
  return v_info;
end $$;

create function public.redeem_code(code text, move_city boolean default false) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_member();
  v_message text;
  v_detail text;
begin
  if public.client_ip() is null then
    return public.redeem_code_now(redeem_code.code, redeem_code.move_city);
  end if;
  if public.attempts_in_window(v_uid, 'redeem', 3600) >= 20 then
    return public.api_error(429, 'rate_limited', 'Too many tries. Wait a while and try again.');
  end if;
  begin
    return public.redeem_code_now(redeem_code.code, redeem_code.move_city);
  exception when sqlstate 'P0001' then
    get stacked diagnostics v_message = message_text, v_detail = pg_exception_detail;
  end;
  if v_message = 'code_invalid' then
    perform public.consume_rate_limit(v_uid, 'redeem', 20, 3600);
  end if;
  return public.api_error(400, v_message, v_detail);
end $$;
grant execute on function public.redeem_code(text, boolean) to authenticated;

create or replace function public.admit_waitlist(p_city text) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_max numeric;
  v_test boolean;
  v_men int;
  v_others int;
  v_count int := 0;
  v_row record;
begin
  perform pg_advisory_xact_lock(hashtextextended('admit_waitlist:' || p_city, 0));
  select c.max_male_share into v_max from public.cities c where c.code = p_city and c.is_open;
  if not found then
    return 0;
  end if;

  -- Already in by another door: their place closes, without a message.
  update public.waitlist w set admitted_at = now()
  from public.private_details d join public.profiles p on p.id = d.user_id
  where w.city_code = p_city and w.admitted_at is null and d.phone_e164 = w.phone_e164
    and (p.onboarding_state <> 'phone_verified' or public.is_admitted(p.id));

  for v_row in
    update public.waitlist w set admitted_at = now()
    where w.city_code = p_city and w.admitted_at is null and w.gender is distinct from 'man'
    returning w.id, w.phone_e164, w.created_at
  loop
    v_count := v_count + 1;
    perform public.notify_admitted(v_row.phone_e164, v_row.created_at);
  end loop;

  foreach v_test in array array[false, true] loop
    select count(*) filter (where p.gender = 'man'),
           count(*) filter (where p.gender is distinct from 'man')
      into v_men, v_others
    from public.profiles p
    where p.city_code = p_city and p.deleted_at is null and p.is_test = v_test
      and p.onboarding_state in ('id_verified', 'interview_done', 'profile_submitted',
                                 'approved', 'rejected', 'active', 'paused');

    v_men := v_men + (
      select count(*) from public.waitlist w
      join public.private_details d on d.phone_e164 = w.phone_e164
      join public.profiles p on p.id = d.user_id
      where w.city_code = p_city and w.gender = 'man' and p.is_test = v_test
        and w.admitted_at > now() - interval '14 days'
        and p.onboarding_state = 'phone_verified');

    for v_row in
      select w.id, w.phone_e164, w.created_at from public.waitlist w
      where w.city_code = p_city and w.gender = 'man' and w.admitted_at is null
        and public.is_test_phone(w.phone_e164) = v_test
      order by w.created_at, w.id
    loop
      exit when (v_men + 1)::numeric / (v_others + v_men + 1) > v_max;
      update public.waitlist w set admitted_at = now() where w.id = v_row.id;
      v_men := v_men + 1;
      v_count := v_count + 1;
      perform public.notify_admitted(v_row.phone_e164, v_row.created_at);
    end loop;
  end loop;
  return v_count;
end $$;

-- Places left open by people who are already in.
update public.waitlist w set admitted_at = now()
from public.private_details d join public.profiles p on p.id = d.user_id
where w.admitted_at is null and d.phone_e164 = w.phone_e164
  and (p.onboarding_state <> 'phone_verified' or public.is_admitted(p.id));
