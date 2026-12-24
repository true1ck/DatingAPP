-- WP7: the staff second factor, who may sign up, the lock on guessed codes,
-- limits on paid texts, invitations, and manual and Cashfree verification.
begin;
select no_plan();

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

-- Signed in with a given assurance level.
create function pg_temp.sign_in(p_user uuid, p_aal text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_user, 'role', 'authenticated', 'aal', p_aal)::text, true);
  perform set_config('role', 'authenticated', true);
end $$;

create function pg_temp.admitted(p_phone text) returns uuid language plpgsql as $$
declare v_id uuid := tests.create_member(p_phone, 'phone_verified');
begin
  -- As a new account is: no name or birth date yet.
  update public.profiles set birth_date = null, first_name = '' where id = v_id;
  insert into public.waitlist (phone_e164, city_code, gender, admitted_at)
  values (p_phone, 'blr', 'woman', now());
  return v_id;
end $$;

-- A manual check with its selfie in, waiting for the call.
create function pg_temp.waiting(p_user uuid, p_ref text) returns uuid language plpgsql as $$
declare v_id uuid;
begin
  v_id := (public.start_verification(p_user, 'manual', p_ref) ->> 'verification_id')::uuid;
  perform public.verification_step(p_ref, 'call', null, true);
  return v_id;
end $$;

grant execute on function pg_temp.t(text) to authenticated, anon;
grant execute on function pg_temp.sign_in(uuid, text) to authenticated;

update public.cities set is_open = true where code = 'blr';
select set_config('t.owner', tests.create_staff('owner@wp7.test', 'owner')::text, true);
select set_config('t.safety', tests.create_staff('safety@wp7.test', 'safety')::text, true);
select set_config('t.reviewer', tests.create_staff('reviewer@wp7.test', 'reviewer')::text, true);

---------------------------------------------------------------------------
-- Functions for the server only
---------------------------------------------------------------------------
select is(
  (select array_agg(p.oid::regprocedure::text order by 1) from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('auth_attempt', 'auth_attempt_settle', 'email_link_allowed', 'sms_reserve',
       'sms_result', 'invite_email', 'account_by_email', 'grant_access', 'start_verification',
       'verification_for_selfie', 'verification_step', 'claim_verification_checks',
       'hook_before_user_created')
     and (has_function_privilege('anon', p.oid, 'execute')
       or has_function_privilege('authenticated', p.oid, 'execute'))),
  null, 'no client can call a server function');
select ok(has_function_privilege('supabase_auth_admin',
  'public.hook_before_user_created(jsonb)', 'execute'), 'Auth may call the sign-up hook');
select ok(not has_table_privilege('authenticated', 'public.sms_sends', 'select'),
  'the SMS tally is private');

---------------------------------------------------------------------------
-- The staff second factor
---------------------------------------------------------------------------
select pg_temp.sign_in(pg_temp.t('owner'), 'aal1');
select ok(public.is_staff(array['owner']::public.staff_role[]),
  'a password is enough while the second factor is not required');
select lives_ok($$ select public.admin_home() $$, 'and the staff pages open');

select tests.as_postgres();
update public.app_config set value = 'true' where key = 'staff_mfa_required';

-- Every staff function, called by an owner with only a password.
create temp table open_to_aal1 (name text, got text);
create temp table tried (name text);
grant all on open_to_aal1, tried to authenticated;
select pg_temp.sign_in(pg_temp.t('owner'), 'aal1');
do $$
declare
  f record;
begin
  for f in
    select p.proname,
      coalesce((select string_agg('null::' || format_type(a.type, null), ', ' order by a.n)
                from unnest(p.proargtypes::oid[]) with ordinality a(type, n)), '') as args
    from pg_proc p
    where p.pronamespace = 'public'::regnamespace and p.proname like 'admin\_%'
      and has_function_privilege('authenticated', p.oid, 'execute')
  loop
    insert into tried values (f.proname);
    begin
      execute format('select public.%I(%s)', f.proname, f.args);
      insert into open_to_aal1 values (f.proname, 'no error');
    exception when others then
      if sqlerrm <> 'not_allowed' then
        insert into open_to_aal1 values (f.proname, sqlerrm);
      end if;
    end;
  end loop;
end $$;
select is((select string_agg(name || ': ' || got, '; ') from open_to_aal1), null,
  'every staff function refuses a session without the second factor');
select ok((select count(*) >= 30 from tried), 'and they were all tried');
select ok(not public.is_staff(), 'such a session is not staff at all');
select is((select count(*)::int from public.staff_roles), 1,
  'it sees only its own role, so the web knows to ask for the code');
select is((select count(*)::int from public.private_details), 0, 'no policy lets it read members');

select pg_temp.sign_in(pg_temp.t('owner'), 'aal2');
select ok(public.is_staff(array['owner']::public.staff_role[]), 'with the second factor, staff again');
select lives_ok($$ select public.admin_home() $$, 'and the pages open');
select ok((select count(*) > 1 from public.staff_roles), 'an owner sees everyone''s roles');
select tests.as_postgres();
update public.app_config set value = 'false' where key = 'staff_mfa_required';

---------------------------------------------------------------------------
-- Who may create an account
---------------------------------------------------------------------------
create function pg_temp.hook(p_user jsonb) returns text language sql as $$
  select coalesce(public.hook_before_user_created(jsonb_build_object('user', p_user))
                  -> 'error' ->> 'http_code', 'ok');
$$;
select is(pg_temp.hook('{"phone": "919876500001"}'), 'ok', 'an Indian mobile may sign up');
select is(pg_temp.hook('{"phone": "+919876500001"}'), 'ok', 'written with a plus too');
select is(pg_temp.hook('{"phone": "910012345678"}'), 'ok', 'and a test number');
select is(pg_temp.hook('{"phone": "14155550100"}'), '403', 'not a foreign number');
select is(pg_temp.hook('{"phone": "915012345678"}'), '403', 'nor an Indian landline');
select is(pg_temp.hook('{}'), '403', 'nor nobody in particular');
select is(pg_temp.hook('{"email": "new@work.test"}'), '403', 'an email needs an invitation');
select is(pg_temp.hook('{"email": "new@work.test", "phone": "919876500001"}'), '403',
  'a phone does not excuse the invitation');
select public.invite_email('New@Work.test', pg_temp.t('owner'));
select public.invite_email('new@work.test', pg_temp.t('owner'));
select is(pg_temp.hook('{"email": "NEW@work.test"}'), 'ok', 'once invited, in any case');

---------------------------------------------------------------------------
-- Guessed codes
---------------------------------------------------------------------------
create function pg_temp.tries(p_key text, p_n int) returns text language sql as $$
  select string_agg(case when public.auth_attempt(p_key, 5, 900) then 'y' else 'n' end, '')
  from generate_series(1, p_n);
$$;
select is(pg_temp.tries('phone:a', 7), 'yyyyynn', 'five tries, then none');
select is(pg_temp.tries('phone:b', 1), 'y', 'another number is not affected');
select public.auth_attempt_settle('phone:a', 'unknown');
select is(pg_temp.tries('phone:a', 2), 'yn', 'a try Auth never judged is given back');
select public.auth_attempt_settle('phone:a', 'success');
select is(pg_temp.tries('phone:a', 6), 'yyyyyn', 'a right code starts the count again');
update public.rate_limits set window_start = window_start - interval '16 minutes'
where bucket = 'auth_verify';
select is(pg_temp.tries('phone:a', 1), 'y', 'and the lock lifts after fifteen minutes');

-- Link tokens: only of accounts that sign in by email.
update auth.users set confirmation_token = repeat('a', 56) where id = pg_temp.t('owner');
select set_config('t.phoneuser', tests.create_member('+919403000009')::text, true);
update auth.users set confirmation_token = repeat('b', 56) where id = pg_temp.t('phoneuser');
insert into auth.one_time_tokens (id, user_id, token_type, token_hash, relates_to)
values (gen_random_uuid(), pg_temp.t('safety'), 'recovery_token', 'pkce_' || repeat('c', 56),
        'safety@wp7.test');
select ok(public.email_link_allowed(repeat('a', 56)), 'a staff sign-in link');
select ok(public.email_link_allowed('pkce_' || repeat('c', 56)), 'also a PKCE one');
select ok(not public.email_link_allowed(repeat('b', 56)), 'never a hashed phone code');
select ok(not public.email_link_allowed(repeat('d', 56)), 'nor an unknown one');
select ok(not public.email_link_allowed(''), 'nor nothing');

---------------------------------------------------------------------------
-- Paid texts
---------------------------------------------------------------------------
delete from public.sms_sends;
delete from public.ops_alerts where kind like 'sms%';
update public.app_config set value = '5' where key = 'sms_daily_cap';
update public.app_config set value = '1000' where key = 'sms_ip_hourly_cap';
-- Nothing kept back for members here: 720_sign_in_text_share.sql is about that.
update public.app_config set value = '0' where key = 'sms_member_share_percent';

-- 'ok' a text goes out, 'held' counted with none to go, or why it was refused.
create function pg_temp.reserve(p_ip text default null) returns text language sql as $$
  select coalesce(x.r ->> 'refused', case when (x.r ->> 'send')::boolean then 'ok' else 'held' end)
  from (select public.sms_reserve('msg91', p_ip) as r) x;
$$;
create function pg_temp.alerts(p_kind text) returns int language sql as $$
  select count(*)::int from public.ops_alerts where kind = p_kind and resolved_at is null;
$$;

select is((select string_agg(pg_temp.reserve(), ' ') from generate_series(1, 2)), 'ok ok',
  'texts are counted');
select is(pg_temp.alerts('sms_cap_near'), 0, 'below half nothing is said');
select is(pg_temp.reserve(), 'ok', 'the third');
select is(pg_temp.alerts('sms_cap_near'), 1, 'past half of the day a warning is raised');
select is((select string_agg(pg_temp.reserve(), ' ') from generate_series(1, 2)), 'ok ok',
  'the fourth and fifth');
select is(pg_temp.alerts('sms_cap_reached'), 1, 'and someone is told at once');
select is(pg_temp.reserve(), 'held', 'no sixth text');
select is((select count(*)::int from generate_series(1, 20) where pg_temp.reserve() = 'held'),
  20, 'requests with no text to go cost nothing, however many');
insert into public.sms_sends (provider) select 'msg91' from generate_series(1, 5);
select is(pg_temp.reserve(), 'daily_cap', 'at twice the day''s limit of texts nobody may ask');
update public.sms_sends set created_at = now() - interval '25 hours';
select is(pg_temp.reserve(), 'ok', 'yesterday does not count');

delete from public.sms_sends;
update public.app_config set value = '1000' where key = 'sms_daily_cap';
update public.app_config set value = '2' where key = 'sms_ip_hourly_cap';
select is((select string_agg(pg_temp.reserve('ip-1'), ' ') from generate_series(1, 3)),
  'ok ok ip_limit', 'one address has its hourly share');
select is(pg_temp.reserve('ip-2') || ' ' || pg_temp.reserve(), 'ok ok', 'others are not affected');

delete from public.sms_sends;
update public.app_config set value = '1000' where key = 'sms_ip_hourly_cap';
create function pg_temp.send(p_ok boolean, p_n int) returns void language plpgsql as $$
begin
  for i in 1..p_n loop
    perform public.sms_result((public.sms_reserve('msg91') ->> 'id')::uuid, p_ok);
  end loop;
end $$;
select pg_temp.send(true, 18);
select pg_temp.send(false, 1);
select is(pg_temp.alerts('sms_failing'), 0, 'fewer than 20 sends prove nothing');
select pg_temp.send(false, 1);
select is(pg_temp.alerts('sms_failing'), 1, 'more than 5% of 20 failing raises an alert');
update public.sms_sends set created_at = now() - interval '20 minutes';
select pg_temp.send(true, 1);
select is(pg_temp.alerts('sms_failing'), 0, 'which clears once sends succeed again');

---------------------------------------------------------------------------
-- Staff and partner accounts
---------------------------------------------------------------------------
select set_config('t.new', tests.create_web_user('colleague@wp7.test')::text, true);
select is(public.account_by_email('Colleague@wp7.test'),
  jsonb_build_object('id', pg_temp.t('new'), 'has_phone', false, 'signed_in', false),
  'an account is found by its address');
select is(public.account_by_email('nobody@wp7.test'), null, 'or not at all');

create function pg_temp.grant_to(p_kind text, p_role public.staff_role, p_partner uuid default null)
returns text language sql as $$
  select public.grant_access(pg_temp.t('new'), p_kind, p_role, p_partner, pg_temp.t('owner'));
$$;
select is(pg_temp.grant_to('staff', 'support'), 'granted', 'a role is given');
select is(pg_temp.grant_to('staff', 'support'), 'already', 'once');
insert into public.partners (name, kind, city_code, contact_email)
values ('WP7 Cafe', 'cafe', 'blr', 'cafe@wp7.test');
select set_config('t.partner', (select id::text from public.partners where name = 'WP7 Cafe'), true);
select throws_ok($$ select pg_temp.grant_to('partner', null, gen_random_uuid()) $$,
  'P0001', 'not_found', 'the partner must exist');
select is(pg_temp.grant_to('partner', null, pg_temp.t('partner')), 'granted', 'a partner login');
select is(pg_temp.grant_to('partner', null, pg_temp.t('partner')), 'already', 'once');

select tests.authenticate(pg_temp.t('safety'));
select throws_ok($$ select public.admin_staff() $$, 'P0001', 'not_allowed',
  'only owners list staff');
select throws_ok(format($$ select public.admin_staff_revoke(%L, 'support') $$, pg_temp.t('new')),
  'P0001', 'not_allowed', 'or remove them');
select tests.authenticate(pg_temp.t('owner'));
select is(
  (select x -> 'roles' from jsonb_array_elements(public.admin_staff()) x
   where x ->> 'email' = 'colleague@wp7.test'),
  '["support"]'::jsonb, 'the list has each person''s roles');
select lives_ok(format($$ select public.admin_staff_revoke(%L, 'support') $$, pg_temp.t('new')),
  'a role is taken away');
select throws_ok(format($$ select public.admin_staff_revoke(%L, 'support') $$, pg_temp.t('new')),
  'P0001', 'not_found', 'once');
select tests.as_postgres();
select is(pg_temp.grant_to('staff', 'support'), 'granted', 'it can be given back');

-- Make this file's owner the only one, whatever else is in the database.
update public.staff_roles set revoked_at = now()
where role = 'owner' and user_id <> pg_temp.t('owner') and revoked_at is null;
select tests.authenticate(pg_temp.t('owner'));
select throws_ok(format($$ select public.admin_staff_revoke(%L, 'owner') $$, pg_temp.t('owner')),
  'P0001', 'last_owner', 'the last owner stays');
select tests.as_postgres();
insert into public.staff_roles (user_id, role) values (pg_temp.t('new'), 'owner');
select tests.authenticate(pg_temp.t('owner'));
select lives_ok(format($$ select public.admin_staff_revoke(%L, 'owner') $$, pg_temp.t('new')),
  'with two owners one can go');
select tests.as_postgres();

---------------------------------------------------------------------------
-- A manual check
---------------------------------------------------------------------------
select set_config('t.m', pg_temp.admitted('+919403000001')::text, true);
select set_config('t.other', pg_temp.admitted('+919403000002')::text, true);

select tests.authenticate(pg_temp.t('m'));
select is(public.get_verification() - 'call_window' - 'provider',
  '{"status": "none", "step": "start", "attempts_today": 0, "attempts_left": 3,
    "failure_reason": null, "started_at": null}'::jsonb, 'before the first try');
select is(public.get_verification() ->> 'call_window', '10:00-20:00', 'with the calling hours');
select tests.as_postgres();

select is(public.start_verification(pg_temp.t('m'), 'manual', 'm1')
  - 'verification_id' - 'provider_state',
  '{"ref": "m1", "step": "selfie", "reused": false}'::jsonb, 'a check starts');
select is(public.start_verification(pg_temp.t('m'), 'manual', 'm2')
  - 'verification_id' - 'provider_state',
  '{"ref": "m1", "step": "selfie", "reused": true}'::jsonb,
  'starting again carries on the same one');
select is((select count(*)::int from public.verifications where user_id = pg_temp.t('m')), 1,
  'without using another try');

select throws_ok(format($$ select public.verification_for_selfie(%L, 'm1') $$, pg_temp.t('other')),
  'P0001', 'not_found', 'nobody adds a selfie to another''s check');
select is(public.verification_for_selfie(pg_temp.t('m'), 'm1') ->> 'provider', 'manual',
  'their own is wanted');
select public.verification_step('m1', 'call', null, true);
select throws_ok(format($$ select public.verification_for_selfie(%L, 'm1') $$, pg_temp.t('m')),
  'P0001', 'already_done', 'once');
select set_config('t.v', (select id::text from public.verifications where provider_ref = 'm1'), true);

select tests.authenticate(pg_temp.t('m'));
select is(public.get_verification() ->> 'step', 'call', 'they are told staff will call');
select throws_ok($$ select public.admin_verification_queue() $$, 'P0001', 'not_allowed',
  'members don''t see the queue');
select tests.authenticate(pg_temp.t('reviewer'));
select throws_ok($$ select public.admin_verification_queue() $$, 'P0001', 'not_allowed',
  'nor do reviewers');

select tests.authenticate(pg_temp.t('safety'));
select is(
  (select x - 'waiting_since' from jsonb_array_elements(public.admin_verification_queue()) x
   where x ->> 'user_id' = pg_temp.t('m')::text),
  jsonb_build_object('verification_id', pg_temp.t('v'), 'user_id', pg_temp.t('m'),
    'first_name', null, 'phone_e164', '+919403000001', 'provider', 'manual', 'step', 'call',
    'selfie_path', pg_temp.t('m')::text || '/' || pg_temp.t('v')::text || '.jpg',
    'missed_calls', 0, 'last_call_at', null, 'call_note', null, 'call_note_by', null,
    'claim', null, 'call_window', '10:00-20:00',
    'attempts', 1, 'failure_reason', null),
  'safety staff see who to call, and the selfie');
select ok(
  (select (x ->> 'count')::int >= 1 from jsonb_array_elements(public.admin_home() -> 'queues') x
   where x ->> 'queue' = 'verification'), 'the home page counts it');
select set_config('t.calls', (select x ->> 'count'
  from jsonb_array_elements(public.admin_home() -> 'queues') x
  where x ->> 'queue' = 'verification'), true);
select tests.as_postgres();
select public.start_verification(pg_temp.admitted('+919403000091'), 'manual', 'h1');
select tests.authenticate(pg_temp.t('safety'));
select is((select x ->> 'count' from jsonb_array_elements(public.admin_home() -> 'queues') x
  where x ->> 'queue' = 'verification'), current_setting('t.calls'),
  'a check still without its selfie is not waiting for staff');

create function pg_temp.verify(p_fields jsonb, p_id uuid default current_setting('t.v')::uuid)
returns jsonb language sql as $$
  select public.admin_verify_member(p_id, p_fields ->> 'decision', (p_fields ->> 'dob')::date,
    p_fields ->> 'legal_name', p_fields ->> 'doc_kind', p_fields ->> 'doc_last4',
    (p_fields ->> 'face_matches')::boolean, p_fields ->> 'reason');
$$;
grant execute on function pg_temp.verify(jsonb, uuid) to authenticated;
create function pg_temp.says(p_fields jsonb, p_error text, p_what text) returns text
language sql as $$
  select throws_ok(format('select pg_temp.verify(%L)', p_fields), 'P0001', p_error, p_what);
$$;
grant execute on function pg_temp.says(jsonb, text, text) to authenticated;

select pg_temp.says('{"decision": "maybe"}', 'invalid_decision', 'pass or fail only');
select throws_ok($$ select pg_temp.verify('{"decision": "pass"}', gen_random_uuid()) $$,
  'P0001', 'not_pending', 'only a waiting check');
select pg_temp.says('{"decision": "pass"}', 'dob_required', 'the date of birth is needed');
select pg_temp.says('{"decision": "pass", "dob": "2090-01-01"}', 'dob_required', 'a real one');
select pg_temp.says('{"decision": "pass", "dob": "1996-02-03"}', 'doc_required', 'and the ID');
select pg_temp.says(
  '{"decision": "pass", "dob": "1996-02-03", "doc_kind": "pan", "doc_last4": "ABCDE1234F"}',
  'last4_only', 'never the whole number');
select pg_temp.says(
  '{"decision": "pass", "dob": "1996-02-03", "doc_kind": "pan", "doc_last4": "234F"}',
  'face_required', 'the face must be confirmed');
select pg_temp.says('{"decision": "fail"}', 'reason_required', 'a refusal says why');
select is(pg_temp.verify('{"decision": "fail", "reason": "Face did not match",
  "face_matches": false}'), '{"status": "failed", "state": "phone_verified"}'::jsonb,
  'a check can fail');
select pg_temp.says('{"decision": "pass"}', 'not_pending', 'and is then closed');

select tests.authenticate(pg_temp.t('m'));
select is(public.get_verification() ->> 'failure_reason', 'face_mismatch', 'the member learns why');
select is(public.get_verification() ->> 'step', 'start',
  'that check is over, and another can be taken');
select tests.as_postgres();

select set_config('t.v', pg_temp.waiting(pg_temp.t('m'), 'm3')::text, true);
select tests.authenticate(pg_temp.t('safety'));
select is(pg_temp.verify('{"decision": "pass", "dob": "1996-02-03", "legal_name": "Asha Rao",
  "doc_kind": "passport", "doc_last4": "7Z21", "face_matches": true}'),
  '{"status": "passed", "state": "id_verified"}'::jsonb, 'a pass verifies the member');
select tests.as_postgres();
select is(
  (select jsonb_build_object('birth', p.birth_date, 'last4', d.doc_last4, 'name', d.legal_name,
     'kind', v.doc_kind, 'by', v.reviewed_by, 'step', v.step, 'state', v.provider_state)
   from public.profiles p
   join public.private_details d on d.user_id = p.id
   join public.verifications v on v.id = pg_temp.t('v')
   where p.id = pg_temp.t('m')),
  jsonb_build_object('birth', '1996-02-03', 'last4', '7Z21', 'name', 'Asha Rao',
    'kind', 'passport', 'by', pg_temp.t('safety'), 'step', 'done', 'state', '{}'::jsonb),
  'what was seen is recorded, and no more');
select ok(exists (select 1 from public.audit_log where action = 'member_verified'
  and target_id = pg_temp.t('m')::text and actor_id = pg_temp.t('safety')), 'and audited');
select is((select name_match from public.verifications where id = pg_temp.t('v')), null,
  'with no first name yet there is nothing to compare');

-- Nobody checks themselves.
insert into public.staff_roles (user_id, role) values (pg_temp.t('other'), 'safety');
select set_config('t.v', pg_temp.waiting(pg_temp.t('other'), 'o1')::text, true);
select tests.authenticate(pg_temp.t('other'));
select pg_temp.says('{"decision": "pass", "dob": "1996-02-03", "doc_kind": "pan",
  "doc_last4": "234F", "face_matches": true}', 'not_allowed', 'staff cannot verify themselves');
select ok(not exists (select 1 from jsonb_array_elements(public.admin_verification_queue()) x
  where x ->> 'user_id' = pg_temp.t('other')::text), 'nor see themselves waiting');
select tests.as_postgres();
delete from public.staff_roles where user_id = pg_temp.t('other');

-- Under age, whichever button is pressed.
insert into auth.sessions (id, user_id, created_at, updated_at)
values (gen_random_uuid(), pg_temp.t('other'), now(), now());
select tests.authenticate(pg_temp.t('safety'));
select is(pg_temp.verify(jsonb_build_object('decision', 'pass',
  'dob', ((now() at time zone 'Asia/Kolkata')::date - interval '20 years')::date)),
  '{"status": "failed", "state": "removed"}'::jsonb, 'under 21 is removed');
select tests.as_postgres();
select is((select onboarding_state::text from public.profiles where id = pg_temp.t('other')),
  'deleted', 'closed at once');
select is((select count(*)::int from auth.sessions where user_id = pg_temp.t('other')), 0,
  'signed out');
select is((select dob from public.verifications where id = pg_temp.t('v')), null,
  'no date of birth is kept');
select is(
  (select x - 'id' from jsonb_array_elements(public.claim_access_changes(100)) x
   where x ->> 'user_id' = pg_temp.t('other')::text),
  jsonb_build_object('user_id', pg_temp.t('other'), 'action', 'erase_underage',
    'phone', '+919403000002'), 'and queued for erasure');
insert into public.blocked_phones (phone_hash, reason, expires_at)
values ('wp7-hash', 'banned', now() + interval '1 year');
select public.record_access_change(
  (select id from public.access_changes where user_id = pg_temp.t('other') and done_at is null),
  true, 'wp7-hash');
select ok(exists (select 1 from public.blocked_phones where phone_hash = 'wp7-hash'),
  'recording an erasure lifts no block');

-- Three tries a day, and a sandbox check is never carried on.
select set_config('t.n', pg_temp.admitted('+919403000003')::text, true);
select public.start_verification(pg_temp.t('n'), 'sandbox', 's1');
select is(public.start_verification(pg_temp.t('n'), 'sandbox', 's2') ->> 'ref', 's2',
  'the sandbox starts afresh');
update public.verifications set created_at = now() - interval '2 hours'
where user_id = pg_temp.t('n');
select is(public.start_verification(pg_temp.t('n'), 'manual', 'n1') ->> 'ref', 'n1',
  'a change of provider starts a new check');
select is((select string_agg(status::text, ',' order by provider_ref) from public.verifications
  where user_id = pg_temp.t('n')), 'pending,expired,expired', 'and drops the old ones');
select is(public.start_verification(pg_temp.t('n'), 'manual', 'n2') ->> 'ref', 'n1',
  'the check under way is still there when the day''s tries are used up');
select throws_ok(format($$ select public.start_verification(%L, 'cashfree', 'n3') $$,
  pg_temp.t('n')), 'P0001', 'too_many_attempts', 'three new tries a day in all');

---------------------------------------------------------------------------
-- A Cashfree check
---------------------------------------------------------------------------
select set_config('t.c', pg_temp.admitted('+919403000004')::text, true);
select public.start_verification(pg_temp.t('c'), 'cashfree', 'c1');
select public.verification_step('c1', null,
  '{"link_id": "L1", "digilocker_url": "https://x.test/L1"}');
select is((select step from public.verifications where provider_ref = 'c1'), 'selfie',
  'saving the link moves nothing');
select is(public.start_verification(pg_temp.t('c'), 'cashfree', 'c2') -> 'provider_state'
  ->> 'link_id', 'L1', 'and it is there on return');

create function pg_temp.claimed() returns jsonb language sql as $$
  select coalesce(jsonb_agg(x), '[]') from jsonb_array_elements(
    public.claim_verification_checks(100)) x where x ->> 'user_id' = current_setting('t.c');
$$;
select is(pg_temp.claimed(), '[]'::jsonb, 'nothing to ask before the selfie');
select public.verification_step('c1', 'digilocker', null, true);
select is((pg_temp.claimed() -> 0) - 'verification_id',
  jsonb_build_object('user_id', pg_temp.t('c'), 'ref', 'c1', 'first_name', null,
    'link_id', 'L1'), 'then the link is checked');
select is(pg_temp.claimed(), '[]'::jsonb, 'by one worker at a time');
update public.verifications set next_check_at = now() - interval '1 second'
where provider_ref = 'c1';
select is(jsonb_array_length(pg_temp.claimed()), 1, 'again within a minute');
update public.verifications set created_at = now() - interval '25 hours', next_check_at = null
where provider_ref = 'c1';
select is(pg_temp.claimed(), '[]'::jsonb, 'a day-old link is given up');
select is((select status::text from public.verifications where provider_ref = 'c1'), 'expired',
  'and the check expires');

---------------------------------------------------------------------------
-- Selfies go after 30 days, finished or not
---------------------------------------------------------------------------
update public.verifications set created_at = now() - interval '31 days', completed_at = null
where provider_ref = 'c1';
select ok(exists (select 1 from public.selfies_due_for_deletion(1000) d
  where d.user_id = pg_temp.t('c')), 'an abandoned check');
select ok(not exists (select 1 from public.selfies_due_for_deletion(1000) d
  where d.user_id = pg_temp.t('m')), 'not a recent one');

select * from finish();
rollback;
