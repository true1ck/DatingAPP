-- M1: phone sign-up, codes, waitlist ratio, consent and the onboarding router.
begin;
select no_plan();

---------------------------------------------------------------------------
-- Phone confirmation creates the member rows.
---------------------------------------------------------------------------
insert into auth.users (id, instance_id, aud, role, phone)
values ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-000000000000',
        'authenticated', 'authenticated', '919100000001');
select is((select count(*)::int from public.profiles
           where id = '00000000-0000-0000-0000-0000000000a1'), 0,
  'an unconfirmed phone creates no profile');
update auth.users set phone_confirmed_at = now()
where id = '00000000-0000-0000-0000-0000000000a1';
select is((select onboarding_state::text from public.profiles
           where id = '00000000-0000-0000-0000-0000000000a1'), 'phone_verified',
  'confirming the phone creates a phone_verified profile');
select is((select phone_e164 from public.private_details
           where user_id = '00000000-0000-0000-0000-0000000000a1'), '+919100000001',
  'the phone is stored in E.164 form');
select set_config('t.web', tests.create_web_user('staff@example.com')::text, true);
select is((select count(*)::int from public.profiles
           where id = current_setting('t.web')::uuid), 0,
  'email-only web users get no member profile');

-- A confirmed number can't be swapped from the app (account takeover).
select throws_ok(
  $$update auth.users set phone = '919100000002'
    where id = '00000000-0000-0000-0000-0000000000a1'$$,
  'P0001', 'phone_change_not_allowed', 'a confirmed phone cannot be changed');
select lives_ok(
  $$update auth.users set phone = '919100000001'
    where id = '00000000-0000-0000-0000-0000000000a1'$$,
  'writing the same number again is fine');
set local mila.allow_phone_change = 'on';
select lives_ok(
  $$update auth.users set phone = '919100000002'
    where id = '00000000-0000-0000-0000-0000000000a1'$$,
  'support can move an account to a new number from SQL');
set local mila.allow_phone_change = '';

---------------------------------------------------------------------------
-- Codes
---------------------------------------------------------------------------
update public.cities set is_open = true where code = 'blr';
select set_config('t.host', tests.create_member('+919100000010', 'active', 'woman')::text, true);
select set_config('t.new', tests.create_member('+919100000011')::text, true);
select set_config('t.other', tests.create_member('+919100000012')::text, true);

select tests.authenticate(current_setting('t.host')::uuid);
select set_config('t.invite', public.create_invite() ->> 'code', true);
select matches(current_setting('t.invite'), '^[2-9A-HJKMNP-Z]{8}$',
  'invite codes use the unambiguous alphabet');
select lives_ok($$ select public.create_invite() $$, 'a member has a second invite');
select throws_ok($$ select public.create_invite() $$, 'P0001', 'no_invites_left',
  'and no third one');
select throws_ok(format($$ select public.redeem_code(%L) $$, current_setting('t.invite')),
  'P0001', 'code_invalid', 'a member cannot redeem their own invite');

select tests.anonymous();
select is(public.check_code(lower(current_setting('t.invite'))) ->> 'kind', 'invite',
  'a signed-out visitor can check a code, typed in any case');
select is((select array_agg(k order by k)
           from jsonb_object_keys(public.check_code(current_setting('t.invite'))) k),
  array['city_code', 'event_id', 'kind'], 'a member''s invite names nobody');
select throws_ok($$ select public.check_code('NOPE2345') $$, 'P0001', 'code_invalid',
  'unknown codes are refused');
select throws_ok(format($$ select public.redeem_code(%L) $$, current_setting('t.invite')),
  '42501', null, 'a signed-out visitor cannot redeem');

select tests.authenticate(current_setting('t.new')::uuid);
select is(public.redeem_code(current_setting('t.invite')) ->> 'city_code', 'blr',
  'redeeming returns the city');
select is(public.redeem_code(current_setting('t.invite')) ->> 'already_member', 'true',
  'redeeming again is harmless');
select tests.as_postgres();
select is((select redeemed_by from public.invites where code = current_setting('t.invite')),
  current_setting('t.new')::uuid, 'the invite records who used it');
select tests.authenticate(current_setting('t.other')::uuid);
select throws_ok(format($$ select public.redeem_code(%L) $$, current_setting('t.invite')),
  'P0001', 'code_used', 'an invite works once');

select tests.as_postgres();
insert into public.invites (code, inviter_id, expires_at)
values ('OLDCODE2', current_setting('t.host')::uuid, now() - interval '1 day');
select tests.authenticate(current_setting('t.other')::uuid);
select throws_ok($$ select public.redeem_code('OLDCODE2') $$, 'P0001', 'code_expired',
  'expired invites are refused');

-- Partner codes attribute the member for the partner's share window.
select tests.as_postgres();
with p as (
  insert into public.partners (name, kind, city_code, contact_email, share_months)
  values ('Run Club', 'run_club', 'blr', 'a@example.com', 6),
         ('Poona Mixers', 'event_host', 'pnq', 'b@example.com', 6)
  returning id, city_code)
select set_config('t.p1', (select id::text from p where city_code = 'blr'), true),
       set_config('t.p2', (select id::text from p where city_code = 'pnq'), true);
insert into public.partner_codes (code, partner_id, max_uses) values
  ('RUNCLUB', current_setting('t.p1')::uuid, 1),
  ('POONA', current_setting('t.p2')::uuid, null);

select tests.authenticate(current_setting('t.other')::uuid);
select throws_ok($$ select public.redeem_code('POONA') $$, 'P0001', 'city_closed',
  'codes for a closed city are refused');
select is(public.redeem_code('run-club') ->> 'kind', 'partner',
  'partner codes work, ignoring dashes and case');
select tests.as_postgres();
select is((select partner_id from public.partner_members
           where user_id = current_setting('t.other')::uuid),
  current_setting('t.p1')::uuid, 'the member is attributed to the partner');
select ok((select share_until between now() + interval '6 months' - interval '1 day'
                              and now() + interval '6 months' + interval '1 day'
           from public.partner_members where user_id = current_setting('t.other')::uuid),
  'attribution lasts the partner''s share months');
select is((select uses from public.partner_codes where code = 'RUNCLUB'), 1,
  'the code counts the use');
select set_config('t.third', tests.create_member('+919100000013')::text, true);
select tests.authenticate(current_setting('t.third')::uuid);
select throws_ok($$ select public.redeem_code('RUNCLUB') $$, 'P0001', 'code_used',
  'a capped partner code stops at its limit');

---------------------------------------------------------------------------
-- Waitlist and the ratio cap (0.6 by default).
---------------------------------------------------------------------------
select tests.as_postgres();
delete from auth.users where id in (select user_id from public.private_details);
update public.cities set is_open = true where code = 'pnq';
-- Two verified women in Pune: men may be admitted while men/(men+women) <= 0.6, so three.
select tests.create_member('+919200000001', 'active', 'woman', 'pnq');
select tests.create_member('+919200000002', 'id_verified', 'woman', 'pnq');

create temp table men (n int, id uuid);
insert into men select n, tests.create_member('+9192000001' || lpad(n::text, 2, '0'),
  'phone_verified', null, null) from generate_series(1, 5) n;
grant select on men to authenticated;
create temp table results (n int, result jsonb);
grant insert, select on results to authenticated;

do $$
declare r record;
begin
  for r in select * from men order by n loop
    perform tests.authenticate(r.id);
    insert into results values (r.n, public.join_waitlist('pnq', 'man'));
    perform tests.as_postgres();
  end loop;
end $$;

select is((select string_agg(result ->> 'admitted', ',' order by n) from results),
  'true,true,true,false,false', 'men are admitted only up to the city''s male share');
select is((select result ->> 'position_band' from results where n = 4), 'weeks',
  'a waiting man gets an honest band, not a fake number');

select tests.authenticate((select id from men where n = 4));
select throws_ok($$ select public.join_waitlist('pnq', 'man') $$, 'P0001', 'already_listed',
  'joining twice is refused');
select throws_ok($$ select public.join_waitlist('del', 'man') $$, 'P0001', 'unknown_city',
  'unknown cities are refused');

select tests.as_postgres();
select set_config('t.woman', tests.create_member('+919200000050', 'phone_verified', null,
  null)::text, true);
select tests.authenticate(current_setting('t.woman')::uuid);
select is(public.join_waitlist('pnq', 'woman') ->> 'admitted', 'true',
  'women are admitted straight away');

-- Two more verified women make room for three more men; only two are waiting.
select tests.as_postgres();
select tests.create_member('+919200000003', 'active', 'woman', 'pnq');
select tests.create_member('+919200000004', 'active', 'woman', 'pnq');
update public.waitlist set created_at = created_at - interval '2 hours';
select is(public.admit_waitlist('pnq'), 2, 'the hourly job admits men as room opens');
select is((select count(*)::int from public.notifications where kind = 'waitlist_admitted'), 2,
  'people admitted later get a message');
select is((select channel::text || ':' || critical::text from public.notifications
           where kind = 'waitlist_admitted' limit 1), 'push:true',
  'as a push that falls back to SMS');

---------------------------------------------------------------------------
-- Consent and onboarding routes
---------------------------------------------------------------------------
-- The version the server asks for.
create function pg_temp.v() returns text language sql security invoker as
$$ select public.get_public_config() ->> 'consent_notice_version' $$;
grant execute on function pg_temp.v() to authenticated;
select set_config('t.m', tests.create_member('+919300000001', p_consented => false)::text, true);
select tests.authenticate(current_setting('t.m')::uuid);
select is(public.get_onboarding() ->> 'next_route', '/consent', 'consent comes first');
select throws_ok($$ select public.join_waitlist('blr', 'woman') $$, 'P0001',
  'consent_required', 'nothing is collected before consent');
select throws_ok($$ select public.redeem_code('ANYCODE1') $$, 'P0001',
  'consent_required', 'nor can a code be used');
select throws_ok($$ select public.accept_consents('v0', '{core_service}') $$, 'P0001',
  'notice_outdated', 'an old notice version is refused');
select throws_ok($$ select public.accept_consents(pg_temp.v(), '{analytics}') $$, 'P0001',
  'core_service_required', 'core consent is required');
select throws_ok($$ select public.accept_consents(pg_temp.v(), '{core_service,ads}') $$, 'P0001',
  'invalid_purpose', 'unknown purposes are refused');
select lives_ok($$ select public.accept_consents(pg_temp.v(), '{core_service,marketing}') $$,
  'consent is recorded');
select lives_ok($$ select public.accept_consents(pg_temp.v(), '{core_service,marketing}') $$,
  'and recording it again is harmless');
select is((select count(*)::int from public.consents), 4, 'one row per purpose, not per call');
select is((select marketing_opt_in from public.private_details), true,
  'marketing opt-in follows consent');
select is(public.get_onboarding() ->> 'next_route', '/join', 'then a code or the waitlist');

select tests.as_postgres();
insert into public.waitlist (phone_e164, city_code, gender, admitted_at)
values ('+919300000001', 'blr', 'woman', now());
select tests.authenticate(current_setting('t.m')::uuid);
select is(public.get_onboarding() ->> 'next_route', '/onboarding/verify', 'then verification');

select tests.as_postgres();
update public.profiles set onboarding_state = 'id_verified'
where id = current_setting('t.m')::uuid;
select tests.authenticate(current_setting('t.m')::uuid);
select is(public.get_onboarding() ->> 'next_route', '/onboarding/basics',
  'then the basics');
select is(public.get_onboarding() -> 'missing', '["basics"]'::jsonb, 'named as missing');

select tests.as_postgres();
update public.profiles set interested_in = '{man}', intent = 'serious',
  area_id = (select id from public.areas where city_code = 'blr' order by name limit 1)
where id = current_setting('t.m')::uuid;
select tests.authenticate(current_setting('t.m')::uuid);
select is(public.get_onboarding() ->> 'next_route', '/onboarding/interview/1',
  'then the first interview question');

select tests.as_postgres();
insert into public.interview_answers (user_id, question_id, choice_ids)
select current_setting('t.m')::uuid, id, '{x}' from public.interview_questions
where kind <> 'written' order by sort limit 2;
select tests.authenticate(current_setting('t.m')::uuid);
select is(public.get_onboarding() ->> 'next_route', '/onboarding/interview/3',
  'resuming where it stopped');

select tests.as_postgres();
insert into public.interview_answers (user_id, question_id, choice_ids)
select current_setting('t.m')::uuid, id, '{x}' from public.interview_questions
where kind <> 'written' on conflict do nothing;
select tests.authenticate(current_setting('t.m')::uuid);
select is(public.get_onboarding() ->> 'next_route', '/onboarding/written/1',
  'then the written answers');

select tests.as_postgres();
update public.profiles set onboarding_state = 'approved'
where id = current_setting('t.m')::uuid;
select tests.authenticate(current_setting('t.m')::uuid);
select is(public.get_onboarding() ->> 'next_route', '/intros', 'approved members land on intros');

---------------------------------------------------------------------------
-- Notifications and rate limits
---------------------------------------------------------------------------
select tests.as_postgres();
select set_config('t.n1', public.enqueue_notification(current_setting('t.m')::uuid, 'x', '{}',
  'push', '2027-03-10 23:00+05:30')::text, true);
select set_config('t.n2', public.enqueue_notification(current_setting('t.m')::uuid, 'x', '{}',
  'push', '2027-03-10 06:00+05:30')::text, true);
select set_config('t.n3', public.enqueue_notification(current_setting('t.m')::uuid, 'x', '{}',
  'push', '2027-03-10 23:00+05:30', true)::text, true);
select is((select scheduled_for from public.notifications
           where id = current_setting('t.n1')::uuid), '2027-03-11 08:00+05:30'::timestamptz,
  'late-evening messages wait until 8 next morning');
select is((select scheduled_for from public.notifications
           where id = current_setting('t.n2')::uuid), '2027-03-10 08:00+05:30'::timestamptz,
  'early-morning messages wait until 8');
select is((select scheduled_for from public.notifications
           where id = current_setting('t.n3')::uuid), '2027-03-10 23:00+05:30'::timestamptz,
  'urgent messages ignore quiet hours');

select is(
  (select string_agg(public.consume_rate_limit(current_setting('t.m')::uuid, 'otp', 3, 3600)::text,
                     ',') from generate_series(1, 4)),
  'true,true,true,false', 'the rate limit stops the call after the limit');

select * from finish();
rollback;
