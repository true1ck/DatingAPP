-- WP0: test and real members kept apart, profile rules, suspension, the ignore
-- rule, public config, alerts, scheduled jobs and the engine's role.
begin;
select no_plan();

create function pg_temp.member(p_phone text, p_gender public.gender default 'woman',
  p_state public.onboarding_state default 'active', p_city text default 'blr'
) returns uuid language sql as $$
  select tests.create_member(p_phone, p_state, p_gender, p_city);
$$;

-- Runs a statement as the engine's role; returns 'ok' or the SQLSTATE.
create function pg_temp.engine_runs(p_sql text) returns text language plpgsql as $$
begin
  set local role mila_engine;
  execute p_sql;
  reset role;
  return 'ok';
exception when others then
  return sqlstate;  -- the role change is rolled back with the block
end $$;
grant mila_engine to postgres with set true;

update public.cities set is_open = true, weekly_matching_open = true where code = 'blr';

---------------------------------------------------------------------------
-- Which world a member belongs to
---------------------------------------------------------------------------
select set_config('t.real', pg_temp.member('+919700000001', 'woman')::text, true);
select set_config('t.man', pg_temp.member('+919700000002', 'man')::text, true);
select set_config('t.test', pg_temp.member('+910000070001', 'woman')::text, true);
select set_config('t.testman', pg_temp.member('+910000070002', 'man')::text, true);

select is((select string_agg(is_test::text, ',' order by d.phone_e164)
  from public.profiles p join public.private_details d on d.user_id = p.id
  where p.id in (current_setting('t.real')::uuid, current_setting('t.test')::uuid)),
  'true,false', 'only +91 00 numbers are test accounts');

set local role service_role;
select throws_ok(format($$ insert into public.introductions (city_code, a_id, b_id)
  values ('blr', least(%1$L::uuid, %2$L::uuid), greatest(%1$L::uuid, %2$L::uuid)) $$,
  current_setting('t.real'), current_setting('t.testman')),
  'P0001', 'mixed_world', 'not even the service role can pair a test and a real member');
reset role;

select set_config('t.pair', tests.create_intro(current_setting('t.real')::uuid,
  current_setting('t.man')::uuid, 'proposed')::text, true);
select throws_ok(format($$ update public.introductions
  set a_id = least(%1$L::uuid, %2$L::uuid), b_id = greatest(%1$L::uuid, %2$L::uuid)
  where id = %3$L $$, current_setting('t.man'), current_setting('t.test'),
  current_setting('t.pair')), 'P0001', 'mixed_world', 'nor can a pair be moved into one');
select lives_ok(format($$ select tests.create_intro(%L, %L, 'proposed') $$,
  current_setting('t.test'), current_setting('t.testman')), 'test members can meet each other');

-- A run releases only its own world's unsent pairs.
with r as (insert into public.match_runs (city_code, kind, week_start, params, status)
  values ('blr', 'manual', current_date - 7, '{}', 'proposed') returning id)
update public.introductions set run_id = r.id from r;
select is(public.cancel_stale_intros('blr', current_date, true), 1, 'a test run releases one pair');
select is((select status::text from public.introductions where id = current_setting('t.pair')::uuid),
  'proposed', 'and leaves the real one alone');
select is(public.cancel_stale_intros('blr', current_date), 1, 'a real run releases the real one');
update public.introductions set status = 'proposed', run_id = null
where id = current_setting('t.pair')::uuid;

-- Cafés and events
insert into public.venues (name, city_code, area_id, address, is_test)
select v.name, 'blr', a.id, '1 Road', v.is_test
from (values ('Real Cafe', false), ('Test Cafe', true)) v(name, is_test),
     lateral (select id from public.areas where city_code = 'blr' order by name limit 1) a;
with p as (insert into public.partners (name, kind, city_code, contact_email, share_months)
  values ('Run Club', 'run_club', 'blr', 'a@example.com', 6) returning id)
insert into public.events (partner_id, city_code, title, starts_at, ends_at, capacity,
  approved_at, is_test)
select p.id, 'blr', v.title, now() + interval '1 day', now() + interval '2 days', 10, now(),
  v.is_test
from p, (values ('Real Run', false), ('Test Run', true)) v(title, is_test);

select tests.authenticate(current_setting('t.real')::uuid);
select is((select string_agg(name, ',') from public.venues), 'Real Cafe',
  'a real member sees only real cafés');
select is((select string_agg(title, ',') from public.events), 'Real Run',
  'and only real events');
select tests.authenticate(current_setting('t.test')::uuid);
select is((select string_agg(name, ',') from public.venues), 'Test Cafe',
  'a test member sees only test cafés');
select is((select string_agg(title, ',') from public.events), 'Test Run',
  'and only test events');
select tests.as_postgres();

select throws_ok(format($$ insert into public.event_rsvps (event_id, user_id)
  select id, %L from public.events where title = 'Test Run' $$, current_setting('t.real')),
  'P0001', 'mixed_world', 'a real member can''t be put on a test event');
select lives_ok(format($$ insert into public.event_rsvps (event_id, user_id)
  select id, %L from public.events where title = 'Real Run' $$, current_setting('t.real')),
  'but can join a real one');

insert into public.venue_slots (venue_id, starts_at)
select id, now() + interval '3 days' from public.venues where name in ('Real Cafe', 'Test Cafe');
select throws_ok(format($$ insert into public.dates (intro_id, offered_slot_ids, status)
  select %L, array[s.id], 'pending_slot' from public.venue_slots s
  join public.venues v on v.id = s.venue_id where v.name = 'Test Cafe' $$,
  current_setting('t.pair')), 'P0001', 'mixed_world', 'real dates never use a test café');

---------------------------------------------------------------------------
-- What a member can read about themselves
---------------------------------------------------------------------------
select tests.authenticate(current_setting('t.real')::uuid);
select throws_ok(format('select %I from public.profiles', c), '42501', null,
  c || ' is not readable by the member')
from unnest(array['reliability', 'ignored_weeks', 'cooldown_until', 'is_reviewed',
  'last_intro_at', 'is_test', 'suspended_at', 'suspend_reason', 'suspended_by']) c;
select lives_ok($$ select id, first_name, gender, interested_in, birth_date, city_code,
  area_id, intent, job_title, company, education, height_cm, languages, religion, diet,
  smoking, drinking, has_children, wants_children, onboarding_state, private_photos,
  paused_at, invites_left, review_note, created_at, updated_at from public.profiles $$,
  'everything the app reads still is');

---------------------------------------------------------------------------
-- Profile text rules
---------------------------------------------------------------------------
select throws_ok(format('update public.profiles set %I = %L', f.col, f.val),
  'P0001', 'contains_contact_details', 'contact details refused in ' || f.col)
from (values
  ('first_name', 'call 9876543210'),
  ('job_title', 'dm @asha_runs'),
  ('company', 'whatsapp 98765 43210'),
  ('education', 'asha.example.in'),
  ('religion', 'insta: asharao'),
  ('languages', '{Hindi,98765,43210}')
) f(col, val);

select lives_ok($$ update public.profiles set education = 'B.Com, St. Joseph''s, 2015-2019' $$,
  'a degree and years are not a link and a phone number');
select lives_ok($$ update public.profiles set company = 'LinkedIn', job_title = 'Engineer' $$,
  'working at one of the apps is allowed');
select lives_ok($$ update public.profiles set languages = '{English,Hindi,Kannada}' $$,
  'ordinary languages are fine');

select throws_ok($$ update public.profiles set languages =
  array(select 'l' || g from generate_series(1, 11) g) $$,
  'P0001', 'too_many_languages', 'ten languages at most');
select throws_ok(format('update public.profiles set languages = %s', v), '23514', null,
  'malformed languages refused: ' || v)
from unnest(array[
  'array[repeat(''x'', 31)]', 'array[null]::text[]', '''{{a},{b}}''::text[]', 'array['' '']'
]) v;
select throws_ok($$ update public.profiles
  set interested_in = array[null]::public.gender[] $$, '23514', null,
  'a null in interested_in is refused');

select tests.as_postgres();
update public.profiles set is_reviewed = true where id = current_setting('t.real')::uuid;
select tests.authenticate(current_setting('t.real')::uuid);
select throws_ok($$ update public.profiles set first_name = 'Someone' $$,
  'P0001', 'name_locked', 'the name is fixed after approval');
select lives_ok($$ update public.profiles set first_name = first_name, job_title = 'Designer' $$,
  'other fields can still be edited');

select tests.as_postgres();
select set_config('t.sub', pg_temp.member('+919700000003', 'woman', 'profile_submitted')::text,
  true);
select tests.authenticate(current_setting('t.sub')::uuid);
update public.profiles set job_title = 'Changed while waiting';
update public.profiles set job_title = 'And again';
select tests.as_postgres();
select is((select string_agg(reason, ',') from public.moderation_queue
  where user_id = current_setting('t.sub')::uuid), 'edited_during_review',
  'an edit during review flags the profile once');

---------------------------------------------------------------------------
-- Suspension
---------------------------------------------------------------------------
select set_config('t.safety', tests.create_staff('safety@test.invalid', 'safety')::text, true);
select set_config('t.rev', tests.create_staff('rev@test.invalid', 'reviewer')::text, true);

select tests.authenticate(current_setting('t.man')::uuid);
select throws_ok(format($$ select public.admin_suspend(%L, 'because') $$,
  current_setting('t.real')), 'P0001', 'not_allowed', 'members cannot suspend');
select throws_ok(format($$ select public.admin_unsuspend(%L, 'because') $$,
  current_setting('t.real')), 'P0001', 'not_allowed', 'or unsuspend');
select tests.authenticate(current_setting('t.rev')::uuid);
select throws_ok(format($$ select public.admin_suspend(%L, 'because') $$,
  current_setting('t.real')), 'P0001', 'not_allowed', 'reviewers cannot suspend');
select tests.authenticate(current_setting('t.safety')::uuid);
select throws_ok(format($$ select public.admin_suspend(%L, 'no') $$,
  current_setting('t.man')), 'P0001', 'reason_required', 'a reason is required');
select throws_ok($$ select public.admin_suspend(gen_random_uuid(), 'because of reports') $$,
  'P0001', 'not_found', 'unknown members');

select tests.authenticate(current_setting('t.man')::uuid);
select public.set_pause(true);
select tests.authenticate(current_setting('t.safety')::uuid);
select is(public.admin_suspend(current_setting('t.man')::uuid, 'Looking into a report'),
  '{"suspended": true}'::jsonb, 'safety staff suspend');
select tests.authenticate(current_setting('t.man')::uuid);
select throws_ok($$ select public.set_pause(false) $$, 'P0001', 'suspended',
  'a suspended member cannot un-pause');
select is(public.set_pause(true) ->> 'state', 'paused', 'pausing is still allowed');

select tests.as_postgres();
select set_config('t.other', pg_temp.member('+919700000004', 'man')::text, true);
select ok(public.in_matching_pool(current_setting('t.other')::uuid), 'in the pool');
select tests.authenticate(current_setting('t.safety')::uuid);
select public.admin_suspend(current_setting('t.other')::uuid, 'Looking into a report');
select tests.as_postgres();
select ok(not public.member_is_safe(current_setting('t.other')::uuid)
  and not public.in_matching_pool(current_setting('t.other')::uuid),
  'suspended members are shown to nobody, paused or not');

select tests.authenticate(current_setting('t.safety')::uuid);
select throws_ok(format($$ select public.admin_unsuspend(%L, '') $$,
  current_setting('t.man')), 'P0001', 'reason_required', 'lifting needs a note');
select throws_ok($$ select public.admin_unsuspend(gen_random_uuid(), 'all clear') $$,
  'P0001', 'not_found', 'unknown members');
select throws_ok(format($$ select public.admin_unsuspend(%L, 'all clear') $$,
  current_setting('t.safety')), 'P0001', 'not_allowed', 'nobody lifts their own');
select is(public.admin_unsuspend(current_setting('t.man')::uuid, 'Report was mistaken'),
  '{"suspended": false}'::jsonb, 'suspension lifted');
select tests.authenticate(current_setting('t.man')::uuid);
select is(public.set_pause(false) ->> 'state', 'active', 'and the member can resume');
select tests.as_postgres();
select is((select count(*)::int from public.audit_log
  where action in ('member_suspended', 'member_unsuspended')), 3, 'each change is audited');

---------------------------------------------------------------------------
-- Ignoring: only an introduction someone really had the chance to answer
---------------------------------------------------------------------------
update public.app_config set value = 'true' where key = 'count_ignored_intros';
with r as (insert into public.match_runs (city_code, kind, week_start, params, status)
  values ('blr', 'manual', date '2027-02-04', '{}', 'sent') returning id)
select set_config('t.run', id::text, true) from r;

create temp table pairs (label text, quick uuid, silent uuid, intro uuid);
insert into pairs (label, quick, silent)
select l, pg_temp.member('+91970000001' || n, 'woman'), pg_temp.member('+91970000002' || n, 'man')
from (values ('early', 1), ('late', 2), ('expired', 3)) v(l, n);
update pairs set intro = tests.create_intro(quick, silent, 'sent');
update public.introductions i set run_id = current_setting('t.run')::uuid,
  sent_at = now() - case p.label when 'early' then interval '1 hour' else interval '30 hours' end
from pairs p where p.intro = i.id;
insert into public.intro_responses (intro_id, user_id, kind, pass_reason)
select intro, quick, 'pass', 'other' from pairs where label <> 'expired';
update public.introductions set status = 'closed'
where id in (select intro from pairs where label <> 'expired');
update public.introductions set status = 'expired'
where id in (select intro from pairs where label = 'expired');
select ok((select bool_and(closed_at is not null) from public.introductions i
  join pairs p on p.intro = i.id where i.status = 'closed'), 'closing is timestamped');
select public.settle_run(current_setting('t.run')::uuid);

select is((select string_agg(p.label || ':' || pr.ignored_weeks, ',' order by p.label)
  from pairs p join public.profiles pr on pr.id = p.silent),
  'early:0,expired:1,late:1',
  'passed on within a day costs nothing; a full day or expiry does');
select is((select reliability from public.profiles pr join pairs p on p.silent = pr.id
  where p.label = 'early'), 1.000, 'nor is reliability touched');

---------------------------------------------------------------------------
-- Counts stay inside one world
---------------------------------------------------------------------------
delete from auth.users where id in (select user_id from public.private_details);
select set_config('t.me', pg_temp.member('+919700000100', 'woman')::text, true);
select set_config('t.tme', pg_temp.member('+910000070100', 'woman')::text, true);
select pg_temp.member('+9197000001' || lpad(n::text, 2, '0'), 'man')
from generate_series(1, 20) n;
select pg_temp.member('+9100000701' || lpad(n::text, 2, '0'), 'man')
from generate_series(1, 3) n;
update public.profiles set
  interested_in = case gender when 'man' then '{woman}'::public.gender[] else '{man}' end,
  diet = 'veg', smoking = 'never',
  area_id = (select id from public.areas where city_code = 'blr' order by name limit 1);
update public.profiles p set diet = 'non_veg' from public.private_details d
where d.user_id = p.id and d.phone_e164 like '+9197000001%' and right(d.phone_e164, 2)::int <= 8;
update public.profiles p set smoking = 'often' from public.private_details d
where d.user_id = p.id and d.phone_e164 like '+9197000001%'
  and right(d.phone_e164, 2)::int between 7 and 12;

select tests.authenticate(current_setting('t.me')::uuid);
select set_config('t.shares', public.save_preferences('[
  {"attribute":"diet","importance":"must","value":{"any_of":["veg"]}},
  {"attribute":"smoking","importance":"must","value":{"any_of":["never"]}}
]')::text, true);
select is((current_setting('t.shares')::jsonb ->> 'pool_size')::int, 20,
  'test members are not counted for a real member');
select is((current_setting('t.shares')::jsonb ->> 'matching')::int, 8,
  'people who meet every must together');
select tests.authenticate(current_setting('t.tme')::uuid);
select set_config('t.tshares', public.save_preferences('[
  {"attribute":"diet","importance":"must","value":{"any_of":["veg"]}}
]')::text, true);
select is((current_setting('t.tshares')::jsonb ->> 'pool_size')::int, 3,
  'and real members are not counted for a test member');
select is(current_setting('t.tshares')::jsonb -> 'matching', 'null'::jsonb,
  'too few to say how many match');

---------------------------------------------------------------------------
-- Waitlist: each world has its own balance
---------------------------------------------------------------------------
select tests.as_postgres();
update public.cities set is_open = true where code = 'pnq';
select pg_temp.member('+91000007020' || n, 'woman', 'active', 'pnq') from generate_series(1, 4) n;
select set_config('t.w', tests.create_member('+919700000201', 'phone_verified', null, null)::text,
  true);
select set_config('t.tw', tests.create_member('+910000070210', 'phone_verified', null, null)::text,
  true);

select tests.authenticate(current_setting('t.w')::uuid);
select is(public.get_waitlist(), null::jsonb, 'not listed yet');
select is(public.join_waitlist('pnq', 'man'),
  '{"admitted": false, "position_band": "weeks"}'::jsonb,
  'test women make no room for a real man');
select set_config('t.wl', public.get_waitlist()::text, true);
select is(current_setting('t.wl')::jsonb - 'joined_at',
  '{"city_code": "pnq", "gender": "man", "position_band": "weeks", "admitted": false}'::jsonb,
  'the place survives a restart');
select ok(current_setting('t.wl')::jsonb ? 'joined_at', 'with when they joined');
select tests.authenticate(current_setting('t.tw')::uuid);
select is(public.join_waitlist('pnq', 'man') ->> 'admitted', 'true',
  'but they make room for a test man');
select tests.anonymous();
select throws_ok($$ select public.get_waitlist() $$, '42501', null, 'not for signed-out callers');

---------------------------------------------------------------------------
-- Event codes carry the event
---------------------------------------------------------------------------
select tests.as_postgres();
with p as (insert into public.partners (name, kind, city_code, contact_email, share_months)
  values ('Mixers', 'event_host', 'blr', 'm@example.com', 6) returning id),
e as (insert into public.events (partner_id, city_code, title, starts_at, ends_at, capacity)
  select id, 'blr', 'Coded', now() + interval '1 day', now() + interval '2 days', 10 from p
  returning id, partner_id),
c as (insert into public.partner_codes (code, partner_id, event_id)
  select 'MIXNIGHT', partner_id, id from e)
select set_config('t.event', id::text, true) from e;
select tests.anonymous();
select is(public.check_code('MIXNIGHT'),
  jsonb_build_object('kind', 'event', 'city_code', 'blr',
    'event_id', current_setting('t.event'), 'host', 'Mixers'),
  'an event code says which event and whose; one not yet approved is not described');

---------------------------------------------------------------------------
-- Public config
---------------------------------------------------------------------------
select set_config('t.cfg', public.get_public_config()::text, true);
select is(current_setting('t.cfg')::jsonb -> 'date_pass_free_genders', '["woman"]'::jsonb,
  'visitors can be told who isn''t charged');
select ok(current_setting('t.cfg')::jsonb ?& array['maintenance', 'maintenance_message',
  'min_app_version', 'store_url', 'min_join_age', 'consent_notice_version', 'drop_weekday',
  'drop_time', 'intro_window_hours', 'note_max_chars', 'date_pass', 'verification_mode',
  'site_url', 'support_email', 'privacy_contact', 'grievance_officer', 'emergency_number',
  'safety_phone'], 'signed-out callers get the whole public config');
select is(current_setting('t.cfg')::jsonb -> 'date_pass',
  '{"enabled": false, "price_paise": 39900}'::jsonb, 'payments are off');
select is(current_setting('t.cfg')::jsonb ->> 'emergency_number', '112', 'emergency number');
select throws_ok($$ select * from public.app_config $$, '42501', null,
  'the config table itself stays closed to them');

select tests.as_postgres();
update public.app_config set value = '"sandbox"' where key = 'verification_mode';
select is(public.get_public_config() ->> 'verification_mode', 'manual',
  'a database that does not say its stage is production: no sandbox');
select set_config('mila.env', 'local', true);
select is(public.get_public_config() ->> 'verification_mode', 'sandbox', 'local may say so');
select set_config('mila.env', 'staging', true);
select ok(public.is_production(), 'an unknown stage is production');
select set_config('mila.env', '', true);

---------------------------------------------------------------------------
-- Alerts
---------------------------------------------------------------------------
delete from public.ops_alerts;
select set_config('t.p0', public.raise_alert('sos', 'p0', 'sos:1', 'Someone needs help')::text,
  true);
select is(public.raise_alert('sos', 'p0', 'sos:1', 'Again')::text, current_setting('t.p0'),
  'an open alert is not raised twice');
select set_config('t.warn', public.raise_alert('disk', 'warn', 'disk', 'Disk is filling')::text,
  true);
select throws_ok($$ select public.raise_alert('x', 'urgent', 'x', 'x') $$, '23514', null,
  'only p0 and warn');

select is((select count(*)::int from public.claim_alerts()), 2, 'both are due');
select is((select count(*)::int from public.claim_alerts()), 0, 'and leased to one sender');
select public.record_alert_send(current_setting('t.p0')::uuid, false);
select is((select sent_count || ' ' || (next_send_at <= now() + interval '1 minute')
  from public.ops_alerts where id = current_setting('t.p0')::uuid), '0 true',
  'a failed P0 send is retried within a minute and not counted');
select public.record_alert_send(current_setting('t.p0')::uuid, true);
select is((select sent_count || ' ' || (next_send_at between now() + interval '3 minutes'
    and now() + interval '5 minutes')
  from public.ops_alerts where id = current_setting('t.p0')::uuid), '1 true',
  'a P0 repeats after 5 minutes');
select public.record_alert_send(current_setting('t.warn')::uuid, true);
select is((select next_send_at from public.ops_alerts
  where id = current_setting('t.warn')::uuid), null, 'a warning is sent once');

select public.record_alert_send(current_setting('t.p0')::uuid, true)
from generate_series(2, 11);
select isnt((select next_send_at from public.ops_alerts
  where id = current_setting('t.p0')::uuid), null, 'still repeating after 11 sends');
select public.record_alert_send(current_setting('t.p0')::uuid, true);
select is((select next_send_at from public.ops_alerts
  where id = current_setting('t.p0')::uuid), null, 'and stops at 12');

select public.resolve_alert('disk');
select isnt(public.raise_alert('disk', 'warn', 'disk', 'Full again')::text,
  current_setting('t.warn'), 'once resolved it can be raised again');

update public.ops_alerts set next_send_at = now(), sent_count = 1
where id = current_setting('t.p0')::uuid;
select set_config('t.analyst', tests.create_staff('an@test.invalid', 'analyst')::text, true);
select tests.authenticate(current_setting('t.me')::uuid);
select is((select count(*)::int from public.ops_alerts), 0, 'members see no alerts');
select throws_ok($$ insert into public.ops_alerts (kind, severity, dedupe_key, text)
  values ('x', 'p0', 'x', 'x') $$, '42501', null, 'nor can they write one');
select throws_ok($$ select public.raise_alert('x', 'p0', 'x', 'x') $$, '42501', null,
  'or raise one');
select throws_ok($$ select public.claim_alerts() $$, '42501', null, 'or claim them');
select throws_ok(format($$ select public.admin_ack_alert(%L) $$, current_setting('t.p0')),
  'P0001', 'not_allowed', 'or acknowledge them');
select throws_ok($$ select * from public.invited_emails $$, '42501', null,
  'the invited email list is closed to members');
select throws_ok($$ insert into public.invited_emails (email) values ('a@b.in') $$, '42501',
  null, 'and they cannot invite themselves');

select tests.authenticate(current_setting('t.analyst')::uuid);
select isnt((select count(*)::int from public.ops_alerts), 0, 'staff can read alerts');
select throws_ok($$ select public.admin_ack_alert(gen_random_uuid()) $$, 'P0001', 'not_found',
  'unknown alert');
select throws_ok(format($$ select public.admin_ack_alert(%L) $$, current_setting('t.p0')),
  'P0001', 'not_allowed', 'an analyst cannot quiet a P0');
select throws_ok(format($$ select public.admin_ack_alert(%L) $$,
  (select id from public.ops_alerts where dedupe_key = 'disk' and resolved_at is null)),
  'P0001', 'not_allowed', 'nor anything else: the role only reads');
select tests.as_postgres();
select set_config('t.oncall', tests.create_staff('sa@test.invalid', 'safety')::text, true);
select tests.authenticate(current_setting('t.oncall')::uuid);
select lives_ok(format($$ select public.admin_ack_alert(%L) $$, current_setting('t.p0')),
  'safety staff acknowledge a P0');
select lives_ok(format($$ select public.admin_ack_alert(%L) $$, current_setting('t.p0')),
  'twice is harmless');
select tests.as_postgres();
select is((select acked_by::text from public.ops_alerts
  where id = current_setting('t.p0')::uuid), current_setting('t.oncall'), 'who is recorded');
update public.ops_alerts set next_send_at = now() - interval '1 minute'
where id = current_setting('t.p0')::uuid;
select is((select count(*)::int from public.claim_alerts()
  where id = current_setting('t.p0')::uuid), 0, 'an acknowledged alert is never sent again');
select public.record_alert_send(current_setting('t.p0')::uuid, true);
select is((select next_send_at from public.ops_alerts
  where id = current_setting('t.p0')::uuid), null,
  'even a send that was in flight does not re-arm it');

---------------------------------------------------------------------------
-- Weekly run and drop watch: 2027-01-07 is a Thursday.
---------------------------------------------------------------------------
delete from public.introductions;
delete from public.match_runs;
delete from public.ops_alerts;
delete from vault.secrets where name in ('project_url', 'cron_secret');

select is(public.start_weekly_runs('2027-01-06 23:00+05:30'), 0,
  'without Vault secrets nothing is called');
select vault.create_secret('http://engine.test.invalid', 'project_url');
select vault.create_secret('test-secret', 'cron_secret');

select is(
  (select string_agg(public.start_weekly_runs(at::timestamptz)::text, ',' order by n)
   from unnest(array[
     '2027-01-06 22:59+05:30', '2027-01-06 23:00+05:30', '2027-01-07 19:29+05:30',
     '2027-01-07 19:30+05:30', '2027-01-08 09:00+05:30']) with ordinality as t(at, n)),
  '0,1,1,0,0', 'due from Wednesday 23:00 until Thursday 19:30 IST');
select is((select convert_from(body, 'utf8')::jsonb from net.http_request_queue
  order by id desc limit 1), '{"kind": "weekly", "city_code": "blr"}'::jsonb,
  'each open city is triggered through engine-trigger');

with r as (insert into public.match_runs (city_code, kind, week_start, params, status)
  values ('blr', 'weekly', date '2027-01-07', '{}', 'failed') returning id)
select set_config('t.week', id::text, true) from r;
select is(public.start_weekly_runs('2027-01-07 09:00+05:30'), 1, 'a failed run is retried');
update public.match_runs set status = 'proposed' where id = current_setting('t.week')::uuid;
select is(public.start_weekly_runs('2027-01-07 09:00+05:30'), 0, 'a finished one is not');

delete from public.match_runs;
-- The failed run above told staff itself; what follows is the drop watch alone.
delete from public.ops_alerts;
select public.drop_watch('2027-01-06 19:00+05:30');
select is((select count(*)::int from public.ops_alerts), 0, 'nothing on other days');
insert into public.match_runs (city_code, kind, week_start, params, status)
values ('blr', 'manual', date '2027-01-07', '{"test": true}', 'proposed');
select public.drop_watch('2027-01-07 19:00+05:30');
select is((select string_agg(kind, ',') from public.ops_alerts), 'drop_run_missing',
  'a test run does not count as this week''s run');

delete from public.ops_alerts;
select set_config('t.x', pg_temp.member('+919700000300', 'woman')::text, true);
select set_config('t.y', pg_temp.member('+919700000301', 'man')::text, true);
with r as (insert into public.match_runs (city_code, kind, week_start, params, status)
  values ('blr', 'weekly', date '2027-01-07', '{}', 'proposed') returning id)
select set_config('t.week', id::text, true) from r;
select set_config('t.unreviewed', tests.create_intro(current_setting('t.x')::uuid,
  current_setting('t.y')::uuid, 'proposed')::text, true);
update public.introductions set run_id = current_setting('t.week')::uuid
where id = current_setting('t.unreviewed')::uuid;
select public.drop_watch('2027-01-07 19:00+05:30');
select public.drop_watch('2027-01-07 19:00+05:30');
select is((select string_agg(kind || ':' || (context ->> 'pairs'), ',') from public.ops_alerts),
  'drop_unreviewed:1', 'unreviewed pairs are reported once, before they are held');

delete from public.ops_alerts;
select public.drop_watch('2027-01-07 20:10+05:30');
select is((select string_agg(kind, ',') from public.ops_alerts), 'drop_not_sent',
  'a drop that did not go out is reported');
delete from public.ops_alerts;
update public.match_runs set status = 'sent';
select public.drop_watch('2027-01-07 20:10+05:30');
select is((select count(*)::int from public.ops_alerts), 0, 'a sent drop is not');

select is((select string_agg(jobname, ',' order by jobname) from cron.job
  where jobname in ('weekly-runs', 'drop-watch-review', 'drop-watch-sent', 'ops-alert',
    'prune-cron-history')),
  'drop-watch-review,drop-watch-sent,ops-alert,prune-cron-history,weekly-runs',
  'the jobs are scheduled');

---------------------------------------------------------------------------
-- Recent runs
---------------------------------------------------------------------------
select tests.authenticate(current_setting('t.x')::uuid);
select throws_ok($$ select public.admin_runs() $$, 'P0001', 'not_allowed', 'staff only');
select tests.authenticate(current_setting('t.analyst')::uuid);
select throws_ok($$ select public.admin_runs() $$, 'P0001', 'not_allowed',
  'owner and reviewer only');
select tests.as_postgres();
select set_config('t.rev2', tests.create_staff('rev2@test.invalid', 'reviewer')::text, true);
update public.introductions set status = 'held';
select tests.authenticate(current_setting('t.rev2')::uuid);
select set_config('t.runs', public.admin_runs('blr')::text, true);
select ok(current_setting('t.runs')::jsonb -> 0 ?& array['id', 'city_code', 'kind',
  'week_start', 'status', 'pool_size', 'pairs_proposed', 'approved', 'held', 'error',
  'started_at'], 'with every field');
select is((select sum((r ->> 'held')::int)::int
  from jsonb_array_elements(current_setting('t.runs')::jsonb) r), 1, 'and counts');
select is(public.admin_runs('pnq'), '[]'::jsonb, 'by city');

---------------------------------------------------------------------------
-- The engine's role
---------------------------------------------------------------------------
select tests.as_postgres();
select is(pg_temp.engine_runs(q), 'ok', 'the engine can: ' || q)
from unnest(array[
  'select id, is_test, gender, reliability from public.profiles',
  'select user_id, question_id, embedding::text from public.interview_answers',
  'select public.in_matching_pool(gen_random_uuid())',
  'select public.cancel_stale_intros(''blr'', current_date)',
  'insert into public.match_runs (city_code, kind, params) values (''blr'', ''manual'', ''{}'')'
]) q;
select is(pg_temp.engine_runs(q), '42501', 'the engine cannot: ' || q)
from unnest(array[
  'select 1 from public.private_details',
  'select first_name from public.profiles',
  'select 1 from public.verifications',
  'select 1 from public.messages',
  'select 1 from public.payments',
  'select 1 from vault.decrypted_secrets',
  'update public.profiles set reliability = 1',
  'delete from public.introductions',
  'select public.audit(''system'', ''x'')',
  'select public.raise_alert(''x'', ''p0'', ''x'', ''x'')'
]) q;

select * from finish();
rollback;
