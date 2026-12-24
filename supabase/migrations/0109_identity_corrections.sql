-- Two mistakes only the database could undo: a typo on an identity check, and a
-- number refused as under age because of one.

create function public.admin_identity(user_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := admin_identity.user_id;
  v_out jsonb;
begin
  perform public.require_staff(array['owner', 'safety']::public.staff_role[]);
  select jsonb_build_object('dob', p.birth_date, 'legal_name', d.legal_name,
    'doc_kind', v.doc_kind, 'doc_gender', v.doc_gender, 'doc_last4', d.doc_last4,
    'checked_at', v.completed_at)
  into v_out
  from public.profiles p
  join lateral (select * from public.verifications x
                where x.user_id = p.id and x.status = 'passed'
                order by x.completed_at desc nulls last, x.created_at desc limit 1) v on true
  left join public.private_details d on d.user_id = p.id
  where p.id = v_uid;
  if v_out is not null then
    perform public.audit('staff', 'identity_viewed', 'profile', v_uid::text);
  end if;
  return v_out;
end $$;
grant execute on function public.admin_identity(uuid) to authenticated;

create function public.admin_identity_correct(
  user_id uuid, dob date, legal_name text, doc_gender text, reason text
) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_uid uuid := admin_identity_correct.user_id;
  v_dob date := admin_identity_correct.dob;
  v_name text := nullif(btrim(coalesce(admin_identity_correct.legal_name, '')), '');
  v_gender text := nullif(admin_identity_correct.doc_gender, '');
  v_reason text := nullif(btrim(coalesce(admin_identity_correct.reason, '')), '');
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_profile public.profiles;
  v_check public.verifications;
  v_old_name text;
  v_changed text[] := array[]::text[];
begin
  if v_uid = v_staff then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Someone else has to correct your own record.';
  elsif v_reason is null or char_length(v_reason) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 500 characters.';
  elsif public.holds_id_number(v_reason) then
    raise exception using errcode = 'P0001', message = 'id_number',
      detail = 'Leave ID numbers out of the reason.';
  elsif v_dob is null or v_dob > v_today or v_dob < date '1900-01-01' then
    raise exception using errcode = 'P0001', message = 'dob_required',
      detail = 'Enter the date of birth on the ID.';
  elsif v_name is not null and char_length(v_name) not between 2 and 100 then
    raise exception using errcode = 'P0001', message = 'name_required',
      detail = 'Enter the name as the ID has it.';
  elsif v_gender is not null and v_gender not in ('woman', 'man') then
    raise exception using errcode = 'P0001', message = 'invalid_gender',
      detail = 'Choose what the ID says.';
  -- A correction can't be the way an under-age member stays, or is removed.
  elsif v_dob > (v_today - make_interval(years =>
          (public.cfg('min_join_age') #>> '{}')::int))::date then
    raise exception using errcode = 'P0001', message = 'underage_dob',
      detail = 'That date makes them under age. Send the profile to safety as under age.';
  end if;

  select * into v_profile from public.profiles p
  where p.id = v_uid and p.onboarding_state not in ('banned', 'deleted') for update;
  select * into v_check from public.verifications v
  where v.user_id = v_uid and v.status = 'passed'
  order by v.completed_at desc nulls last, v.created_at desc limit 1 for update;
  if v_profile.id is null or v_check.id is null then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'No passed identity check to correct.';
  end if;
  select d.legal_name into v_old_name from public.private_details d where d.user_id = v_uid;
  -- A video call records no name, and a blank one here leaves things as they are.
  v_name := coalesce(v_name, v_old_name);

  if v_profile.birth_date is distinct from v_dob then v_changed := v_changed || 'dob'::text; end if;
  if v_old_name is distinct from v_name then v_changed := v_changed || 'legal_name'::text; end if;
  if v_check.doc_gender is distinct from v_gender then v_changed := v_changed || 'doc_gender'::text; end if;
  if cardinality(v_changed) = 0 then
    raise exception using errcode = 'P0001', message = 'no_change',
      detail = 'That is what the record already says.';
  end if;

  update public.profiles p set birth_date = v_dob where p.id = v_uid;
  update public.private_details d set legal_name = v_name where d.user_id = v_uid;
  update public.verifications v set dob = v_dob, doc_gender = v_gender,
    name_match = case when v_name is not null and nullif(btrim(v_profile.first_name), '') is not null
      then starts_with(lower(v_name), lower(btrim(v_profile.first_name)))
      else v.name_match end
  where v.id = v_check.id;
  -- Which fields and why, not the values: the log outlives the account.
  perform public.audit('staff', 'identity_corrected', 'profile', v_uid::text,
    jsonb_build_object('changed', v_changed, 'note', v_reason));
end $$;
grant execute on function public.admin_identity_correct(uuid, date, text, text, text)
  to authenticated;

-- Called by `admin-unblock-phone`, which has checked the caller is an owner and
-- hashed the number the way `record_underage` did.
create function public.unblock_underage(
  p_phone text, p_phone_hash text, p_reason text, p_by uuid
) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.private_details d where d.phone_e164 = p_phone) then
    -- Unblocked now, the removal still to run would block the number again.
    raise exception using errcode = 'P0001', message = 'still_removing',
      detail = 'That account is still being removed. Try again in a few minutes.';
  end if;
  delete from public.blocked_phones b
  where b.phone_hash = p_phone_hash and b.reason = 'underage' and b.expires_at > now();
  if not found then
    raise exception using errcode = 'P0001', message = 'not_blocked',
      detail = 'That number has no under-age block.';
  end if;
  insert into public.audit_log (actor_id, actor_kind, action, target_type, meta)
  values (p_by, 'staff', 'underage_block_lifted', 'phone',
    jsonb_build_object('note', p_reason));
end $$;
revoke all on function public.unblock_underage(text, text, text, uuid)
  from public, anon, authenticated;
grant execute on function public.unblock_underage(text, text, text, uuid) to service_role;
