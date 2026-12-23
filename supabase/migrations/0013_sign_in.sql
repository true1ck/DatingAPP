-- M1: member rows on phone confirmation, codes, waitlist, consent, onboarding.
--
-- Errors follow plan section 10: errcode P0001, message = stable code,
-- detail = sentence safe to show the member.

---------------------------------------------------------------------------
-- A confirmed phone number creates the member rows.
---------------------------------------------------------------------------
create function public.handle_phone_confirmed() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(new.phone, '') = '' or new.phone_confirmed_at is null then
    return new;  -- email-only users (partners, staff) get no member profile
  end if;

  insert into public.profiles as p (id, onboarding_state)
  values (new.id, 'phone_verified')
  on conflict (id) do update set onboarding_state = 'phone_verified'
    where p.onboarding_state = 'new';

  insert into public.private_details (user_id, phone_e164)
  values (new.id, '+' || ltrim(new.phone, '+'))
  on conflict (user_id) do update set phone_e164 = excluded.phone_e164;
  return new;
end $$;

create trigger on_auth_phone_confirmed
  after insert or update of phone, phone_confirmed_at on auth.users
  for each row execute function public.handle_phone_confirmed();

-- v1 has no "change my number" flow. Waitlist admission and under-age blocks are
-- keyed on the phone, so a confirmed number is fixed: a client calling
-- updateUser({phone}) must not be able to take over someone else's place.
create function public.block_phone_change() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  -- Support can still move an account to a new number from SQL, after checking
  -- who is asking: begin; set local mila.allow_phone_change = 'on'; update ...; commit;
  if old.phone_confirmed_at is not null and coalesce(old.phone, '') <> ''
     and new.phone is distinct from old.phone
     and coalesce(current_setting('mila.allow_phone_change', true), '') <> 'on' then
    raise exception using errcode = 'P0001', message = 'phone_change_not_allowed',
      detail = 'Contact support to change your phone number.';
  end if;
  return new;
end $$;

create trigger on_auth_phone_change
  before update of phone on auth.users
  for each row execute function public.block_phone_change();

---------------------------------------------------------------------------
-- Internal helpers (not callable by clients)
---------------------------------------------------------------------------
create function public.require_member() returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_state public.onboarding_state;
begin
  select onboarding_state into v_state from public.profiles where id = v_uid;
  if v_state is null then
    raise exception using errcode = 'P0001', message = 'not_signed_in',
      detail = 'Sign in again.';
  elsif v_state in ('banned', 'deleted') then
    raise exception using errcode = 'P0001', message = 'account_closed',
      detail = 'This account is closed.';
  end if;
  return v_uid;
end $$;

-- A member may start verification only after a code or a waitlist admission.
create function public.is_admitted(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.invites where redeemed_by = p_user_id)
      or exists (select 1 from public.partner_members where user_id = p_user_id)
      or exists (select 1 from public.waitlist w
                 join public.private_details d on d.phone_e164 = w.phone_e164
                 where d.user_id = p_user_id and w.admitted_at is not null);
$$;

create function public.has_core_consent(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select c.granted and c.notice_version = public.cfg('consent_notice_version') #>> '{}'
    from public.consents c
    where c.user_id = p_user_id and c.purpose = 'core_service'
    order by c.created_at desc, c.id desc
    limit 1), false);
$$;

-- For RPCs that record anything about the member: the notice comes first.
create function public.require_consented_member() returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare v_uid uuid := public.require_member();
begin
  if not public.has_core_consent(v_uid) then
    raise exception using errcode = 'P0001', message = 'consent_required',
      detail = 'Please read and accept the privacy notice first.';
  end if;
  return v_uid;
end $$;

create function public.normalize_code(p_code text) returns text
language sql immutable set search_path = '' as $$
  select upper(regexp_replace(coalesce(p_code, ''), '[[:space:]-]', '', 'g'));
$$;

---------------------------------------------------------------------------
-- Codes
---------------------------------------------------------------------------
-- Validates a code without using it, so the join screen can answer before
-- the member has signed in.
create function public.check_code(code text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_code text := public.normalize_code(check_code.code);
  v_invite public.invites;
  v_pc public.partner_codes;
  v_kind text;
  v_city text;
  v_partner_active boolean;
begin
  select * into v_invite from public.invites i where i.code = v_code;
  if found then
    if v_invite.redeemed_at is not null then
      raise exception using errcode = 'P0001', message = 'code_used',
        detail = 'This invite has already been used.';
    end if;
    if v_invite.expires_at < now() then
      raise exception using errcode = 'P0001', message = 'code_expired',
        detail = 'This invite has expired. Ask for a new one.';
    end if;
    select p.city_code into v_city from public.profiles p
    where p.id = v_invite.inviter_id and p.onboarding_state not in ('banned', 'deleted');
    v_kind := 'invite';
  else
    select * into v_pc from public.partner_codes c where c.code = v_code;
    if found then
      select pt.city_code, pt.is_active into v_city, v_partner_active
      from public.partners pt where pt.id = v_pc.partner_id;
      if not (v_pc.is_active and v_partner_active) then
        raise exception using errcode = 'P0001', message = 'code_expired',
          detail = 'This code is no longer active.';
      end if;
      if v_pc.max_uses is not null and v_pc.uses >= v_pc.max_uses then
        raise exception using errcode = 'P0001', message = 'code_used',
          detail = 'This code has reached its limit.';
      end if;
      v_kind := case when v_pc.event_id is null then 'partner' else 'event' end;
    end if;
  end if;

  if v_city is null then
    raise exception using errcode = 'P0001', message = 'code_invalid',
      detail = 'We don''t recognise that code.';
  end if;
  if not exists (select 1 from public.cities c where c.code = v_city and c.is_open) then
    raise exception using errcode = 'P0001', message = 'city_closed',
      detail = 'We haven''t opened in that city yet. Join the waitlist.';
  end if;
  return jsonb_build_object('kind', v_kind, 'city_code', v_city);
end $$;
grant execute on function public.check_code(text) to anon, authenticated;

create function public.redeem_code(code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_consented_member();
  v_code text := public.normalize_code(redeem_code.code);
  v_info jsonb;
  v_rows int;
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

  v_info := public.check_code(v_code);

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

  update public.profiles p set city_code = v_info ->> 'city_code'
  where p.id = v_uid and p.city_code is null;
  return v_info;
end $$;
grant execute on function public.redeem_code(text) to authenticated;

create function public.create_invite() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_member();
  v_invite public.invites;
begin
  update public.profiles p set invites_left = p.invites_left - 1
  where p.id = v_uid and p.invites_left > 0
    and p.onboarding_state in ('approved', 'active', 'paused');
  if not found then
    raise exception using errcode = 'P0001', message = 'no_invites_left',
      detail = 'You don''t have an invite to share right now.';
  end if;
  insert into public.invites (inviter_id) values (v_uid) returning * into v_invite;
  return jsonb_build_object('code', v_invite.code, 'expires_at', v_invite.expires_at);
end $$;
grant execute on function public.create_invite() to authenticated;

---------------------------------------------------------------------------
-- Waitlist
---------------------------------------------------------------------------
-- Women and nonbinary members are admitted at once. Men are admitted in order
-- while the city's male share of verified members stays within its cap; men
-- admitted in the last 14 days who haven't verified yet still hold a place.
create function public.admit_waitlist(p_city text) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_max numeric;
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

  for v_row in
    update public.waitlist w set admitted_at = now()
    where w.city_code = p_city and w.admitted_at is null and w.gender is distinct from 'man'
    returning w.id, w.phone_e164, w.created_at
  loop
    v_count := v_count + 1;
    perform public.notify_admitted(v_row.phone_e164, v_row.created_at);
  end loop;

  select count(*) filter (where p.gender = 'man'),
         count(*) filter (where p.gender is distinct from 'man')
    into v_men, v_others
  from public.profiles p
  where p.city_code = p_city and p.deleted_at is null
    and p.onboarding_state in ('id_verified', 'interview_done', 'profile_submitted',
                               'approved', 'rejected', 'active', 'paused');

  v_men := v_men + (
    select count(*) from public.waitlist w
    join public.private_details d on d.phone_e164 = w.phone_e164
    join public.profiles p on p.id = d.user_id
    where w.city_code = p_city and w.gender = 'man'
      and w.admitted_at > now() - interval '14 days'
      and p.onboarding_state = 'phone_verified');

  for v_row in
    select w.id, w.phone_e164, w.created_at from public.waitlist w
    where w.city_code = p_city and w.gender = 'man' and w.admitted_at is null
    order by w.created_at, w.id
  loop
    exit when (v_men + 1)::numeric / (v_others + v_men + 1) > v_max;
    update public.waitlist w set admitted_at = now() where w.id = v_row.id;
    v_men := v_men + 1;
    v_count := v_count + 1;
    perform public.notify_admitted(v_row.phone_e164, v_row.created_at);
  end loop;
  return v_count;
end $$;

create function public.notify_admitted(p_phone text, p_joined_at timestamptz) returns void
language sql security definer set search_path = '' as $$
  -- Someone admitted the moment they joined is looking at the screen already.
  select public.enqueue_notification(d.user_id, 'waitlist_admitted', '{}'::jsonb, 'sms')
  from public.private_details d
  where d.phone_e164 = p_phone and p_joined_at < now() - interval '1 minute';
$$;

create function public.admit_all_waitlists() returns void
language sql security definer set search_path = '' as $$
  select public.admit_waitlist(c.code) from public.cities c where c.is_open;
$$;

create function public.join_waitlist(city_code text, gender public.gender) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_consented_member();
  v_city text := join_waitlist.city_code;
  v_gender public.gender;
  v_phone text;
  v_entry public.waitlist;
  v_ahead int;
begin
  if join_waitlist.gender is null then
    raise exception using errcode = 'P0001', message = 'gender_required',
      detail = 'Tell us your gender so we can give you an honest wait estimate.';
  end if;
  if not exists (select 1 from public.cities c where c.code = v_city) then
    raise exception using errcode = 'P0001', message = 'unknown_city',
      detail = 'Choose one of the listed cities.';
  end if;

  -- A gender already on the profile wins over the one sent now.
  select coalesce(p.gender, join_waitlist.gender) into v_gender
  from public.profiles p where p.id = v_uid;
  select d.phone_e164 into v_phone from public.private_details d where d.user_id = v_uid;

  insert into public.waitlist (phone_e164, city_code, gender, source)
  values (v_phone, v_city, v_gender, 'organic')
  on conflict (phone_e164) do nothing
  returning * into v_entry;
  if v_entry.id is null then
    raise exception using errcode = 'P0001', message = 'already_listed',
      detail = 'You''re already on the waitlist.';
  end if;

  update public.profiles p
  set city_code = coalesce(p.city_code, v_city), gender = coalesce(p.gender, v_gender)
  where p.id = v_uid;

  perform public.admit_waitlist(v_city);
  if exists (select 1 from public.waitlist w where w.id = v_entry.id and w.admitted_at is not null)
  then
    return jsonb_build_object('position_band', 'soon', 'admitted', true);
  end if;

  select count(*) into v_ahead from public.waitlist w
  where w.city_code = v_city and w.gender = 'man' and w.admitted_at is null
    and (w.created_at, w.id) < (v_entry.created_at, v_entry.id);
  return jsonb_build_object('admitted', false, 'position_band', case
    when not exists (select 1 from public.cities c where c.code = v_city and c.is_open) then 'later'
    when v_ahead < 25 then 'weeks'
    else 'later' end);
end $$;
grant execute on function public.join_waitlist(text, public.gender) to authenticated;

---------------------------------------------------------------------------
-- Consent
---------------------------------------------------------------------------
-- The notice is shown before the phone step; the app records the choice right
-- after the OTP is verified, when there is a user to attach it to.
create function public.accept_consents(notice_version text, purposes text[]) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_member();
  v_purpose text;
  v_granted boolean;
  v_last record;
begin
  if accept_consents.notice_version is distinct from public.cfg('consent_notice_version') #>> '{}'
  then
    raise exception using errcode = 'P0001', message = 'notice_outdated',
      detail = 'Our privacy notice has changed. Please read it again.';
  end if;
  if exists (select 1 from unnest(accept_consents.purposes) as x(p)
             where x.p not in ('core_service', 'analytics', 'marketing', 'research')) then
    raise exception using errcode = 'P0001', message = 'invalid_purpose',
      detail = 'Unknown consent option.';
  end if;
  if not ('core_service' = any (coalesce(accept_consents.purposes, '{}'))) then
    -- Withdrawing it is account deletion, which has its own confirmation.
    raise exception using errcode = 'P0001', message = 'core_service_required',
      detail = 'We can''t run your account without this. You can delete it instead.';
  end if;

  foreach v_purpose in array array['core_service', 'analytics', 'marketing', 'research'] loop
    v_granted := v_purpose = any (accept_consents.purposes);
    select c.granted, c.notice_version into v_last
    from public.consents c
    where c.user_id = v_uid and c.purpose = v_purpose
    order by c.created_at desc, c.id desc limit 1;
    if not found or v_last.granted is distinct from v_granted
       or v_last.notice_version is distinct from accept_consents.notice_version then
      insert into public.consents (user_id, purpose, notice_version, granted, created_at)
      values (v_uid, v_purpose, accept_consents.notice_version, v_granted, clock_timestamp());
    end if;
  end loop;

  update public.private_details d
  set marketing_opt_in = ('marketing' = any (accept_consents.purposes))
  where d.user_id = v_uid;
end $$;
grant execute on function public.accept_consents(text, text[]) to authenticated;

---------------------------------------------------------------------------
-- Onboarding router
---------------------------------------------------------------------------
create function public.get_onboarding() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_state public.onboarding_state;
  v_route text;
  v_missing text[] := array[]::text[];
  v_step int;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_signed_in', detail = 'Sign in again.';
  end if;
  select p.onboarding_state into v_state from public.profiles p where p.id = v_uid;
  if v_state is null then
    return jsonb_build_object('state', 'new', 'next_route', '/auth/phone', 'missing', '[]'::jsonb);
  end if;

  update public.profiles p set last_active_at = now()
  where p.id = v_uid and p.last_active_at < now() - interval '1 hour';

  if v_state = 'banned' then
    v_route := '/blocked';
  elsif v_state = 'deleted' then
    v_route := '/welcome';
  elsif not public.has_core_consent(v_uid) then
    v_route := '/consent';
    v_missing := array['consent'];
  elsif v_state in ('new', 'phone_verified') then
    if public.is_admitted(v_uid) then
      v_route := '/onboarding/verify';
      v_missing := array['verification'];
    else
      v_route := '/join';
      v_missing := array['invite_or_waitlist'];
    end if;
  elsif v_state = 'id_verified' then
    -- First unanswered quick-tap step, then written answers, then preferences.
    select s.step into v_step from (
      select q.id, row_number() over (order by q.sort, q.id) as step
      from public.interview_questions q where q.is_active and q.kind <> 'written') s
    where not exists (select 1 from public.interview_answers a
                      where a.user_id = v_uid and a.question_id = s.id)
    order by s.step limit 1;
    if v_step is not null then
      v_route := '/onboarding/interview/' || v_step;
      v_missing := array['interview'];
    else
      select s.step into v_step from (
        select q.id, row_number() over (order by q.sort, q.id) as step
        from public.interview_questions q where q.is_active and q.kind = 'written') s
      where not exists (select 1 from public.interview_answers a
                        where a.user_id = v_uid and a.question_id = s.id)
      order by s.step limit 1;
      if v_step is not null then
        v_route := '/onboarding/written/' || v_step;
        v_missing := array['written_answers'];
      else
        v_route := '/onboarding/preferences';
        v_missing := array['preferences'];
      end if;
    end if;
  elsif v_state = 'interview_done' then
    v_route := '/onboarding/profile';
    v_missing := array['profile'];
  elsif v_state in ('profile_submitted', 'rejected') then
    v_route := '/onboarding/review';
  else
    v_route := '/intros';
  end if;

  return jsonb_build_object('state', v_state, 'next_route', v_route,
    'missing', to_jsonb(v_missing));
end $$;
grant execute on function public.get_onboarding() to authenticated;

select cron.schedule('admit-waitlist', '7 * * * *', 'select public.admit_all_waitlists()');
