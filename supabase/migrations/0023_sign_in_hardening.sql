-- WP7: sign-in hardening and real verification. A lock on guessed sign-in
-- codes, limits on paid texts, who may create an account, the second factor for
-- staff, staff and partner invitations, and identity checks by a video call or
-- by Cashfree.

---------------------------------------------------------------------------
-- Staff: a second factor, when switched on
---------------------------------------------------------------------------
-- Every staff function and policy asks this. With staff_mfa_required on, a
-- session without the second factor is not staff. A person can still read
-- their own staff_roles row, so that the web knows to ask for the code.
create or replace function public.is_staff(roles public.staff_role[] default null)
returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
      select 1 from public.staff_roles s
      where s.user_id = auth.uid() and s.revoked_at is null
        and (roles is null or s.role = any (roles)))
    and (public.cfg('staff_mfa_required') is distinct from 'true'::jsonb
         or coalesce(auth.jwt() ->> 'aal', '') = 'aal2');
$$;

---------------------------------------------------------------------------
-- Who may create an account
---------------------------------------------------------------------------
-- Auth's before-user-created hook. Phones sign up (Indian mobiles only, plus
-- the never-issued test range); an email needs an invitation.
create function public.hook_before_user_created(event jsonb) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_email text := lower(nullif(event -> 'user' ->> 'email', ''));
  v_phone text := nullif(event -> 'user' ->> 'phone', '');
begin
  if v_email is not null then
    if exists (select 1 from public.invited_emails i where lower(i.email::text) = v_email) then
      return '{}'::jsonb;
    end if;
  elsif v_phone is not null
        and '+' || ltrim(v_phone, '+') ~ '^\+91([6-9][0-9]{9}|00[0-9]{8})$' then
    return '{}'::jsonb;
  end if;
  return jsonb_build_object('error', jsonb_build_object(
    'http_code', 403, 'message', 'Sign-up is by invitation.'));
end $$;
grant usage on schema public to supabase_auth_admin;
grant execute on function public.hook_before_user_created(jsonb) to supabase_auth_admin;

---------------------------------------------------------------------------
-- Guessed codes. auth-verify asks before Auth sees a code.
---------------------------------------------------------------------------
-- Counts a try and says whether it may go ahead. Counting first means that
-- guesses sent at the same moment can't all slip through. The key is already
-- hashed; no number is stored.
create function public.auth_attempt(p_key text, p_limit int, p_window_seconds int)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid := md5(p_key)::uuid;
  v_tries int;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_key, 0));
  select coalesce(sum(r.count), 0) into v_tries from public.rate_limits r
  where r.user_id = v_id and r.bucket = 'auth_verify'
    and r.window_start >= date_trunc('minute', now()) - make_interval(secs => p_window_seconds);
  if v_tries >= p_limit then
    return false;
  end if;
  insert into public.rate_limits as r (user_id, bucket, window_start, count)
  values (v_id, 'auth_verify', date_trunc('minute', now()), 1)
  on conflict (user_id, bucket, window_start) do update set count = r.count + 1;
  return true;
end $$;
grant execute on function public.auth_attempt(text, int, int) to service_role;

-- 'success' clears the count. 'unknown' (Auth failed or was busy, so nothing
-- was learnt about the code) gives the try back.
create function public.auth_attempt_settle(p_key text, p_outcome text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_id uuid := md5(p_key)::uuid;
begin
  if p_outcome = 'success' then
    delete from public.rate_limits r where r.user_id = v_id and r.bucket = 'auth_verify';
  elsif p_outcome = 'unknown' then
    update public.rate_limits r set count = r.count - 1
    where r.user_id = v_id and r.bucket = 'auth_verify' and r.count > 0
      and r.window_start = (
        select max(l.window_start) from public.rate_limits l
        where l.user_id = v_id and l.bucket = 'auth_verify');
  end if;
end $$;
grant execute on function public.auth_attempt_settle(text, text) to service_role;

-- A link's token may be used only for an account that signs in by email: staff
-- and partners. The same hash of a phone number and its code would otherwise
-- sign a member in without the number ever being named, and so without a lock.
create function public.email_link_allowed(p_token_hash text) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(char_length(p_token_hash), 0) >= 32 and exists (
    select 1 from auth.users u
    where coalesce(u.email, '') <> '' and coalesce(u.phone, '') = ''
      and (u.confirmation_token = p_token_hash
        or u.recovery_token = p_token_hash
        or exists (select 1 from auth.one_time_tokens t
                   where t.user_id = u.id and t.token_hash = p_token_hash)));
$$;
grant execute on function public.email_link_allowed(text) to service_role;

---------------------------------------------------------------------------
-- Paid texts: a daily limit, a limit per address, and a failure watch
---------------------------------------------------------------------------
insert into public.app_config (key, value, is_public) values
  ('sms_ip_hourly_cap', '30', false),
  ('verification_call_window', '"10:00-20:00"', false)
on conflict (key) do nothing;

-- One row per sign-in text. No numbers; the address is hashed. Two days.
create table public.sms_sends (
  id uuid primary key default gen_random_uuid(),
  ip_hash text,
  provider text not null check (char_length(provider) <= 20),
  ok boolean,
  created_at timestamptz not null default now()
);
create index sms_sends_time_idx on public.sms_sends (created_at);
create index sms_sends_ip_idx on public.sms_sends (ip_hash, created_at);
alter table public.sms_sends enable row level security;  -- functions only

-- Takes one send from the day's allowance: {"id"} or {"refused": why}.
create function public.sms_reserve(p_provider text, p_ip_hash text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_cap int := coalesce((public.cfg('sms_daily_cap') #>> '{}')::int, 500);
  v_ip_cap int := coalesce((public.cfg('sms_ip_hourly_cap') #>> '{}')::int, 30);
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_sent int;
  v_id uuid;
begin
  perform pg_advisory_xact_lock(hashtextextended('sms_reserve', 0));
  select count(*) into v_sent from public.sms_sends s
  where s.created_at >= v_today::timestamp at time zone 'Asia/Kolkata';
  if v_sent >= v_cap then
    perform public.raise_alert('sms_cap_reached', 'p0', 'sms_cap:' || v_today,
      'The daily limit of sign-in texts is reached and nobody new can sign in. Check for '
      || 'abuse, then raise sms_daily_cap.');
    return jsonb_build_object('refused', 'daily_cap');
  end if;
  if p_ip_hash is not null and (
      select count(*) from public.sms_sends s
      where s.ip_hash = p_ip_hash and s.created_at > now() - interval '1 hour') >= v_ip_cap then
    return jsonb_build_object('refused', 'ip_limit');
  end if;
  insert into public.sms_sends (ip_hash, provider) values (p_ip_hash, p_provider)
  returning id into v_id;
  if v_sent + 1 >= ceil(v_cap * 0.8) then
    perform public.raise_alert('sms_cap_near', 'warn', 'sms_cap_near:' || v_today,
      'Sign-in texts have passed 80% of today''s limit.');
  end if;
  return jsonb_build_object('id', v_id);
end $$;
grant execute on function public.sms_reserve(text, text) to service_role;

create function public.sms_result(p_id uuid, p_ok boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_total int;
  v_failed int;
begin
  update public.sms_sends s set ok = p_ok where s.id = p_id;
  select count(*), count(*) filter (where not s.ok) into v_total, v_failed
  from public.sms_sends s
  where s.created_at > now() - interval '15 minutes' and s.ok is not null;
  if v_total >= 20 and v_failed > v_total * 0.05 then
    perform public.raise_alert('sms_failing', 'p0', 'sms_failing',
      'More than 1 in 20 sign-in texts are failing. Check the SMS provider.');
  elsif v_failed = 0 then
    perform public.resolve_alert('sms_failing');
  end if;
end $$;
grant execute on function public.sms_result(uuid, boolean) to service_role;

select cron.schedule('purge-sms-sends', '17 * * * *',
  $$delete from public.sms_sends where created_at < now() - interval '2 days'$$);

---------------------------------------------------------------------------
-- Staff and partner accounts (admin-invite-user creates them)
---------------------------------------------------------------------------
create function public.invite_email(p_email text, p_by uuid) returns void
language sql security definer set search_path = '' as $$
  insert into public.invited_emails (email, invited_by) values (lower(p_email), p_by)
  on conflict (email) do nothing;
$$;
grant execute on function public.invite_email(text, uuid) to service_role;

create function public.account_by_email(p_email text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', u.id, 'has_phone', coalesce(u.phone, '') <> '',
    'signed_in', u.last_sign_in_at is not null)
  from auth.users u where lower(u.email) = lower(p_email)
  order by u.created_at limit 1;
$$;
grant execute on function public.account_by_email(text) to service_role;

-- 'granted' or 'already'.
create function public.grant_access(
  p_user_id uuid, p_kind text, p_role public.staff_role, p_partner_id uuid, p_by uuid
) returns text
language plpgsql security definer set search_path = '' as $$
declare v_rows int;
begin
  if p_kind = 'staff' then
    insert into public.staff_roles as s (user_id, role, granted_by)
    values (p_user_id, p_role, p_by)
    on conflict (user_id, role) do update
      set revoked_at = null, granted_by = excluded.granted_by, granted_at = now()
      where s.revoked_at is not null;
  elsif p_kind = 'partner' then
    if not exists (select 1 from public.partners p where p.id = p_partner_id and p.is_active) then
      raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such partner.';
    end if;
    insert into public.partner_users (user_id, partner_id) values (p_user_id, p_partner_id)
    on conflict (user_id) do nothing;
  else
    raise exception 'grant_access: unknown kind %', p_kind;
  end if;
  get diagnostics v_rows = row_count;
  if v_rows = 0 then
    return 'already';
  end if;
  insert into public.audit_log (actor_id, actor_kind, action, target_type, target_id, meta)
  values (p_by, 'staff', p_kind || '_added', 'account', p_user_id::text,
    case p_kind when 'staff' then jsonb_build_object('role', p_role)
                else jsonb_build_object('partner_id', p_partner_id) end);
  return 'granted';
end $$;
grant execute on function public.grant_access(uuid, text, public.staff_role, uuid, uuid)
  to service_role;

create function public.admin_staff() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(x.item order by x.email, x.user_id)
    from (
      select u.id as user_id, u.email, jsonb_build_object(
        'user_id', u.id, 'email', u.email,
        'roles', jsonb_agg(s.role order by s.role),
        'mfa', exists (select 1 from auth.mfa_factors f
                       where f.user_id = u.id and f.status = 'verified'),
        'granted_at', min(s.granted_at), 'last_sign_in_at', u.last_sign_in_at) as item
      from public.staff_roles s
      join auth.users u on u.id = s.user_id
      where s.revoked_at is null
      group by u.id
    ) as x), '[]'::jsonb);
end $$;
grant execute on function public.admin_staff() to authenticated;

create function public.admin_staff_revoke(user_id uuid, role public.staff_role) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := admin_staff_revoke.user_id;
  v_role public.staff_role := admin_staff_revoke.role;
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  -- Two owners removing each other at once must not leave none.
  perform 1 from public.staff_roles s
  where s.role = 'owner' and s.revoked_at is null order by s.user_id for update;
  if not exists (select 1 from public.staff_roles s
                 where s.user_id = v_uid and s.role = v_role and s.revoked_at is null) then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'They don''t have that role.';
  end if;
  if v_role = 'owner' and not exists (
      select 1 from public.staff_roles s
      where s.role = 'owner' and s.revoked_at is null and s.user_id <> v_uid) then
    raise exception using errcode = 'P0001', message = 'last_owner',
      detail = 'Add another owner first.';
  end if;
  update public.staff_roles s set revoked_at = now()
  where s.user_id = v_uid and s.role = v_role;
  perform public.audit('staff', 'staff_removed', 'account', v_uid::text,
    jsonb_build_object('role', v_role));
end $$;
grant execute on function public.admin_staff_revoke(uuid, public.staff_role) to authenticated;

---------------------------------------------------------------------------
-- Verification: where a check has got to
---------------------------------------------------------------------------
alter table public.verifications
  add column step text not null default 'selfie'
    check (step in ('selfie', 'digilocker', 'call', 'checking', 'done')),
  add column selfie_at timestamptz,
  add column doc_kind text
    check (doc_kind in ('aadhaar', 'pan', 'passport', 'driving_licence', 'voter_id')),
  add column reviewed_by uuid references auth.users(id) on delete set null,
  add column review_note text check (char_length(review_note) <= 500),
  -- What the provider needs to carry on (a session and its link).
  add column provider_state jsonb not null default '{}',
  add column next_check_at timestamptz;
update public.verifications set step = 'done' where status <> 'pending';

create function public.verification_done() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.status <> 'pending' then
    new.step := 'done';
    new.provider_state := '{}';
  end if;
  return new;
end $$;
create trigger verifications_done before update on public.verifications
  for each row execute function public.verification_done();

-- As before, but a manual or Cashfree check under way is carried on with
-- instead of using up another of the day's three.
drop function public.start_verification(uuid, text, text);
create function public.start_verification(p_user_id uuid, p_provider text, p_provider_ref text)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_state public.onboarding_state;
  v_open public.verifications;
  v_recent int;
  v_id uuid;
begin
  select onboarding_state into v_state from public.profiles where id = p_user_id for update;
  if v_state is null or v_state in ('banned', 'deleted') then
    raise exception using errcode = 'P0001', message = 'account_closed',
      detail = 'This account is closed.';
  elsif v_state <> 'phone_verified' then
    raise exception using errcode = 'P0001', message = 'already_verified',
      detail = 'You''re already verified.';
  elsif not public.has_core_consent(p_user_id) then
    raise exception using errcode = 'P0001', message = 'consent_required',
      detail = 'Please read and accept the privacy notice first.';
  elsif not public.is_admitted(p_user_id) then
    raise exception using errcode = 'P0001', message = 'not_admitted',
      detail = 'You''re on the list. We''ll text you when it''s your turn.';
  end if;

  if p_provider <> 'sandbox' then
    select * into v_open from public.verifications v
    where v.user_id = p_user_id and v.provider = p_provider and v.status = 'pending'
      and (v.step in ('call', 'checking') or v.created_at > now() - interval '1 day')
    order by v.created_at desc limit 1;
    if v_open.id is not null then
      return jsonb_build_object('verification_id', v_open.id, 'ref', v_open.provider_ref,
        'step', v_open.step, 'provider_state', v_open.provider_state, 'reused', true);
    end if;
  end if;

  select count(*) into v_recent from public.verifications
  where user_id = p_user_id and created_at > now() - interval '1 day';
  if v_recent >= 3 then
    raise exception using errcode = 'P0001', message = 'too_many_attempts',
      detail = 'That''s 3 tries today. Try again tomorrow.';
  end if;
  if p_provider <> 'sandbox' then
    update public.verifications set status = 'expired', completed_at = now()
    where user_id = p_user_id and status = 'pending';
  end if;

  insert into public.verifications (user_id, provider, provider_ref, attempts)
  values (p_user_id, p_provider, p_provider_ref, v_recent + 1)
  returning id into v_id;
  return jsonb_build_object('verification_id', v_id, 'ref', p_provider_ref,
    'step', 'selfie', 'provider_state', '{}'::jsonb, 'reused', false);
end $$;
grant execute on function public.start_verification(uuid, text, text) to service_role;

-- Before a selfie is taken in: whose it is and whether it is still wanted.
create function public.verification_for_selfie(p_user_id uuid, p_ref text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_row public.verifications;
begin
  select * into v_row from public.verifications v
  where v.provider_ref = p_ref and v.user_id = p_user_id;
  if v_row.id is null or v_row.provider = 'sandbox' then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'Start the check again.';
  elsif v_row.status <> 'pending' or v_row.step <> 'selfie' then
    raise exception using errcode = 'P0001', message = 'already_done',
      detail = 'We already have your picture.';
  end if;
  return jsonb_build_object('verification_id', v_row.id, 'provider', v_row.provider,
    'first_name', (select nullif(btrim(p.first_name), '') from public.profiles p
                   where p.id = v_row.user_id));
end $$;
grant execute on function public.verification_for_selfie(uuid, text) to service_role;

-- Moves a pending check on, and keeps what the provider needs.
create function public.verification_step(
  p_ref text, p_step text default null, p_state jsonb default null,
  p_selfie boolean default false
) returns void
language sql security definer set search_path = '' as $$
  update public.verifications v set
    step = coalesce(p_step, v.step),
    provider_state = v.provider_state || coalesce(p_state, '{}'::jsonb),
    selfie_at = case when p_selfie then now() else v.selfie_at end
  where v.provider_ref = p_ref and v.status = 'pending';
$$;
grant execute on function public.verification_step(text, text, jsonb, boolean) to service_role;

-- Cashfree checks waiting on DigiLocker. Asked once a minute, because a webhook
-- can be lost on a machine that was off.
create function public.claim_verification_checks(p_limit int default 20) returns jsonb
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
           'link_id', c.provider_state ->> 'link_id'))
  into v_claimed
  from claimed c join public.profiles p on p.id = c.user_id;
  return coalesce(v_claimed, '[]'::jsonb);
end $$;
grant execute on function public.claim_verification_checks(int) to service_role;

select cron.schedule('verification-check', '* * * * *', $$
  select public.invoke_edge_function('verification-webhook', '{"sweep": true}'::jsonb)
  where exists (select 1 from public.verifications v
                where v.provider = 'cashfree' and v.status = 'pending'
                  and v.step in ('digilocker', 'checking'))
$$);

-- Selfies are also dropped from checks that were never finished.
create or replace function public.selfies_due_for_deletion(p_limit int default 100)
returns table (verification_id uuid, user_id uuid)
language sql stable security definer set search_path = '' as $$
  select v.id, v.user_id from public.verifications v
  where v.selfie_deleted_at is null
    and coalesce(v.completed_at, v.created_at) < now() - interval '30 days'
  order by coalesce(v.completed_at, v.created_at) limit p_limit;
$$;

create function public.get_verification() returns jsonb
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
                 when v_row.status <> 'pending' then 'done'
                 else v_row.step end,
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
grant execute on function public.get_verification() to authenticated;

---------------------------------------------------------------------------
-- Verification by a video call
---------------------------------------------------------------------------
-- member-access also erases accounts found to be under age by a person.
alter table public.access_changes drop constraint access_changes_action_check;
alter table public.access_changes add constraint access_changes_action_check
  check (action in ('ban', 'unban', 'erase_underage'));

create or replace function public.record_access_change(
  p_id uuid, p_ok boolean, p_phone_hash text default null, p_error text default null
) returns void
language plpgsql security definer set search_path = '' as $$
declare v_row public.access_changes;
begin
  select * into v_row from public.access_changes a where a.id = p_id for update;
  -- An erased account takes its row with it.
  if v_row.id is null or v_row.done_at is not null then
    return;
  end if;
  if p_ok then
    update public.access_changes a set done_at = now(), error = null where a.id = p_id;
    if p_phone_hash is not null and v_row.action = 'ban' then
      insert into public.blocked_phones (phone_hash, reason, expires_at)
      values (p_phone_hash, 'banned', now() + interval '100 years')
      on conflict (phone_hash) do update set reason = 'banned',
        expires_at = excluded.expires_at;
    elsif p_phone_hash is not null and v_row.action = 'unban' then
      delete from public.blocked_phones b where b.phone_hash = p_phone_hash
        and b.reason = 'banned';
    end if;
    perform public.resolve_alert('access_change:' || p_id);
  else
    update public.access_changes a set error = left(p_error, 300) where a.id = p_id;
    if v_row.attempts >= 3 then
      perform public.raise_alert('access_change', 'warn', 'access_change:' || p_id,
        'A ban, unban or removal has not reached the sign-in service after several tries.');
    end if;
  end if;
end $$;

create function public.admin_verification_queue() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'verification_id', v.id, 'user_id', v.user_id,
             'first_name', nullif(btrim(p.first_name), ''),
             'phone_e164', d.phone_e164, 'provider', v.provider, 'step', v.step,
             'selfie_path', case when v.selfie_at is not null and v.selfie_deleted_at is null
                                 then v.user_id::text || '/' || v.id::text || '.jpg' end,
             'attempts', v.attempts, 'failure_reason', v.failure_reason,
             'waiting_since', coalesce(v.selfie_at, v.created_at))
           order by coalesce(v.selfie_at, v.created_at), v.id)
    from public.verifications v
    join public.profiles p on p.id = v.user_id
      and p.onboarding_state not in ('banned', 'deleted')
    left join public.private_details d on d.user_id = v.user_id
    where v.status = 'pending' and v.step = 'call' and v.user_id <> v_staff), '[]'::jsonb);
end $$;
grant execute on function public.admin_verification_queue() to authenticated;

-- What a trained person saw on the call. No picture or number of the ID is
-- kept: the date of birth, the kind of ID and its last four characters.
create function public.admin_verify_member(
  verification_id uuid, decision text, dob date default null, legal_name text default null,
  doc_kind text default null, doc_last4 text default null, face_matches boolean default null,
  reason text default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_decision text := admin_verify_member.decision;
  v_dob date := admin_verify_member.dob;
  v_name text := nullif(btrim(coalesce(admin_verify_member.legal_name, '')), '');
  v_last4 text := nullif(btrim(coalesce(admin_verify_member.doc_last4, '')), '');
  v_kind text := admin_verify_member.doc_kind;
  v_reason text := nullif(btrim(coalesce(admin_verify_member.reason, '')), '');
  v_underage boolean;
  v_pass boolean;
  v_v public.verifications;
  v_first text;
  v_result jsonb;
begin
  if v_decision is null or v_decision not in ('pass', 'fail') then
    raise exception using errcode = 'P0001', message = 'invalid_decision',
      detail = 'Pass or fail.';
  end if;
  select * into v_v from public.verifications v
  where v.id = admin_verify_member.verification_id for update;
  if v_v.id is null or v_v.status <> 'pending' or v_v.step <> 'call' then
    raise exception using errcode = 'P0001', message = 'not_pending',
      detail = 'This check isn''t waiting for a call.';
  elsif v_v.user_id = v_staff then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Someone else has to check you.';
  end if;

  if v_dob > (now() at time zone 'Asia/Kolkata')::date or v_dob < date '1900-01-01' then
    raise exception using errcode = 'P0001', message = 'dob_required',
      detail = 'Enter the date of birth on the ID.';
  end if;
  -- Under age whichever button was pressed.
  v_underage := v_dob is not null and v_dob > ((now() at time zone 'Asia/Kolkata')::date
    - make_interval(years => (public.cfg('min_join_age') #>> '{}')::int))::date;

  if v_decision = 'pass' and not v_underage then
    if v_dob is null then
      raise exception using errcode = 'P0001', message = 'dob_required',
        detail = 'Enter the date of birth on the ID.';
    elsif v_kind is null
          or v_kind not in ('aadhaar', 'pan', 'passport', 'driving_licence', 'voter_id') then
      raise exception using errcode = 'P0001', message = 'doc_required',
        detail = 'Choose the kind of ID.';
    elsif v_last4 is null or v_last4 !~ '^[A-Za-z0-9]{4}$' then
      raise exception using errcode = 'P0001', message = 'last4_only',
        detail = 'Enter only the last four characters of the ID number.';
    elsif admin_verify_member.face_matches is not true then
      raise exception using errcode = 'P0001', message = 'face_required',
        detail = 'Confirm that the face matches, or fail the check.';
    end if;
  elsif not v_underage and (v_reason is null or char_length(v_reason) not between 5 and 500) then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 500 characters.';
  end if;

  v_pass := v_decision = 'pass' or v_underage;
  -- Not asked for yet on a first check: then there is nothing to compare.
  select nullif(btrim(p.first_name), '') into v_first from public.profiles p
  where p.id = v_v.user_id;
  update public.verifications v set reviewed_by = v_staff, review_note = v_reason,
    doc_kind = case when v_pass and not v_underage then v_kind end
  where v.id = v_v.id;

  v_result := public.apply_verification_result(
    v_v.provider_ref, v_pass, v_pass, null,
    case when v_pass and v_name is not null and v_first is not null
         then starts_with(lower(v_name), lower(v_first)) end,
    v_dob, case when v_pass then v_last4 end, case when v_pass then v_name end, null,
    case when not v_pass
         then case when admin_verify_member.face_matches is false then 'face_mismatch'
                   else 'other' end end);

  perform public.audit('staff',
    case v_result ->> 'outcome' when 'passed' then 'member_verified'
                                else 'verification_refused' end,
    'profile', v_v.user_id::text,
    jsonb_build_object('verification_id', v_v.id, 'outcome', v_result ->> 'outcome'));

  if v_result ->> 'outcome' = 'underage' then
    -- Closed now; member-access blocks the number and erases the account.
    update public.profiles p set onboarding_state = 'deleted' where p.id = v_v.user_id;
    delete from auth.sessions s where s.user_id = v_v.user_id;
    perform public.queue_access_change(v_v.user_id, 'erase_underage');
    return jsonb_build_object('status', 'failed', 'state', 'removed');
  end if;
  return jsonb_build_object('status', v_result ->> 'outcome',
    'state', (select p.onboarding_state from public.profiles p where p.id = v_v.user_id));
end $$;
grant execute on function public.admin_verify_member(
  uuid, text, date, text, text, text, boolean, text) to authenticated;

---------------------------------------------------------------------------
-- The staff home counts every check that waits for a call
---------------------------------------------------------------------------
create or replace function public.admin_home() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_staff uuid := public.require_staff(null);
  v_day interval := interval '24 hours';
  v_queues jsonb := '[]'::jsonb;
  v_times timestamptz[];
  v_late int;
begin
  if public.is_staff(array['owner', 'reviewer']::public.staff_role[]) then
    select coalesce(array_agg(p.profile_submitted_at), '{}'),
           count(*) filter (where p.profile_submitted_at < now() - v_day)
    into v_times, v_late
    from public.profiles p
    where p.onboarding_state = 'profile_submitted' and p.id <> v_staff;
    v_queues := v_queues || public.queue_summary('review', v_times, v_late);

    select coalesce(array_agg(m.created_at), '{}'),
           count(*) filter (where m.created_at < now() - v_day)
    into v_times, v_late
    from public.moderation_queue m
    join public.profiles p on p.id = m.user_id
    where m.status = 'pending' and p.onboarding_state <> 'profile_submitted'
      and m.user_id <> v_staff;
    v_queues := v_queues || public.queue_summary('moderation', v_times, v_late);

    select coalesce(array_agg(i.created_at), '{}') into v_times
    from public.introductions i where i.status in ('proposed', 'held');
    v_queues := v_queues || public.queue_summary('pairs', v_times, 0);

    select coalesce(array_agg(e.created_at), '{}') into v_times
    from public.events e where e.approved_at is null and e.starts_at > now();
    v_queues := v_queues || public.queue_summary('events', v_times, 0);
  end if;

  if public.is_staff(array['owner', 'safety']::public.staff_role[]) then
    select coalesce(array_agg(coalesce(v.selfie_at, v.created_at)), '{}'),
           count(*) filter (
             where coalesce(v.selfie_at, v.created_at) < now() - interval '48 hours')
    into v_times, v_late
    from public.verifications v
    join public.profiles p on p.id = v.user_id
      and p.onboarding_state not in ('banned', 'deleted')
    where v.status = 'pending' and v.step = 'call' and v.user_id <> v_staff;
    v_queues := v_queues || public.queue_summary('verification', v_times, v_late);

    select coalesce(array_agg(x.at), '{}'), count(*) filter (where x.respond_by < now())
    into v_times, v_late
    from (
      select r.created_at as at, r.respond_by from public.reports r
      where r.status in ('open', 'in_review')
      union all
      select c.escalated_at, c.respond_by from public.date_checkins c
      where c.escalated_at is not null and c.resolved_at is null
    ) as x;
    v_queues := v_queues || public.queue_summary('safety', v_times, v_late);
  end if;

  if public.is_staff(array['owner', 'support']::public.staff_role[]) then
    select coalesce(array_agg(d.requested_at), '{}'),
           count(*) filter (where d.requested_at < now() - interval '72 hours')
    into v_times, v_late
    from public.data_requests d where d.status in ('pending', 'processing');
    v_queues := v_queues || public.queue_summary('data_requests', v_times, v_late);
  end if;

  return jsonb_build_object(
    'queues', v_queues,
    'alerts', coalesce((
      select jsonb_agg(jsonb_build_object('id', a.id, 'kind', a.kind, 'severity', a.severity,
               'text', a.text, 'at', a.created_at) order by a.severity, a.created_at)
      from public.ops_alerts a where a.resolved_at is null and a.acked_at is null),
      '[]'::jsonb));
end $$;
