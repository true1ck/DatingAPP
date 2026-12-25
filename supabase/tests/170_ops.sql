-- WP10: settings, flags, cities and areas; the KPIs against figures worked out
-- by hand; health checks; and what is kept for how long.
begin;
select no_plan();

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
create function pg_temp.call(p_user uuid, p_sql text) returns jsonb language plpgsql as $$
declare v_result jsonb;
begin
  perform tests.authenticate(p_user);
  execute p_sql into v_result;
  perform tests.as_postgres();
  return v_result;
end $$;

create function pg_temp.refused(p_user uuid, p_sql text, p_code text, p_what text)
returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(p_user);
  v_out := throws_ok(p_sql, 'P0001', p_code, p_what);
  perform tests.as_postgres();
  return v_out;
end $$;

-- A staff session that has used its authenticator.
create function pg_temp.second_factor(p_user uuid, p_sql text) returns jsonb
language plpgsql as $$
declare v_result jsonb;
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_user, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v_result;
  perform tests.as_postgres();
  return v_result;
end $$;

create function pg_temp.v(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

create function pg_temp.keep(p_name text, p_id uuid) returns void language sql as $$
  select set_config('t.' || p_name, p_id::text, true);
$$;

select pg_temp.keep('owner', tests.create_staff('owner@ops.test', 'owner'));
select pg_temp.keep('reviewer', tests.create_staff('reviewer@ops.test', 'reviewer'));
select pg_temp.keep('analyst', tests.create_staff('analyst@ops.test', 'analyst'));
update public.app_config set value = 'false' where key = 'staff_mfa_required';

---------------------------------------------------------------------------
-- Every setting has a rule
---------------------------------------------------------------------------
select is(
  (select array_agg(c.key order by c.key) from public.app_config c
   where public.config_problem(c.key, c.value) is not null),
  array['host_services', 'payments_keys_present'],
  'every setting as it stands passes its own rule; only the reported ones are refused');
select is(
  (select array_agg(c.key order by c.key) from public.app_config c
   where public.config_problem(c.key, '["!"]'::jsonb) is null),
  null, 'no setting takes nonsense');
select is((select count(*)::int from public.app_config where description = ''), 0,
  'every setting says what it is for');
select is(public.config_problem('made_up', '1'), 'unknown_key', 'an unknown key is unknown');
select is(public.config_problem('photo_auto_moderation', 'true'), 'not_supported',
  'what is not built cannot be switched on');

select ok(public.config_problem(k, v::jsonb) is not null, format('refused: %s = %s', k, v))
from (values
  ('drop_weekday', '8'), ('drop_weekday', '4.5'), ('drop_weekday', '"4"'),
  ('drop_time', '"24:00"'), ('date_pass_price_paise', '50'),
  ('min_join_age', '17'), ('note_max_chars', '141'),
  ('explore_share', '1.2'), ('verification_call_window', '"20:00-10:00"'),
  ('verification_mode', '"face"'), ('site_url', '"http://mila.example"'),
  ('site_url', '"https://mila.example/"'), ('support_email', '"nobody"'),
  ('matching_age_range', '{"min": 30, "max": 25}'),
  ('matching_age_range', '{"min": 21}'),
  ('max_intros_by_gender', '{"woman": 2, "man": 1}'),
  ('min_app_version', '{"ios": "1.0", "android": "1.0.0"}'),
  ('weights', '{"values": 0.5, "nice_to_haves": 0.25, "lifestyle": 0.15, "written": 0.15, "taste": 0.1}'),
  ('date_pass_free_genders', '["woman", "woman"]'),
  ('grievance_officer', '{"name": "A", "email": "a@b"}'),
  ('store_url', '{"ios": "apps.apple.com/x", "android": null}')
) as bad(k, v);

select is(public.config_problem(k, v::jsonb), null, format('taken: %s = %s', k, v))
from (values
  ('date_pass_price_paise', '0'), ('site_url', '"https://mila.example"'),
  ('site_url', '"http://localhost:3000"'), ('api_url', 'null'),
  ('weights', '{"values": 0.4, "nice_to_haves": 0.2, "lifestyle": 0.15, "written": 0.15, "taste": 0.1}'),
  ('store_url', '{"ios": "https://apps.apple.com/x", "android": null}'),
  ('maintenance_message', '"Back at 10"'), ('safety_phone', '"+918012345678"'),
  ('gstin', '"29ABCDE1234F1Z5"'), ('verification_call_window', '"09:30-18:00"')
) as good(k, v);

---------------------------------------------------------------------------
-- Changing settings
---------------------------------------------------------------------------
select pg_temp.refused(pg_temp.v('reviewer'),
  $$ select public.admin_config() $$, 'not_allowed', 'only owners read the settings');
select pg_temp.refused(pg_temp.v('reviewer'),
  $$ select public.admin_config_set('drop_weekday', '5') $$, 'not_allowed',
  'only owners change them');
select pg_temp.refused(pg_temp.v('owner'),
  $$ select public.admin_config_set('made_up', '5') $$, 'unknown_key', 'unknown setting');
select pg_temp.refused(pg_temp.v('owner'),
  $$ select public.admin_config_set('drop_weekday', '9') $$, 'invalid_value', 'bad value');
select pg_temp.refused(pg_temp.v('owner'),
  $$ select public.admin_config_set('payments_keys_present', 'true') $$, 'not_supported',
  'the server reports that one itself');
select pg_temp.refused(pg_temp.v('owner'),
  $$ select public.admin_config_set('drop_weekday', null) $$, 'invalid_value',
  'nothing is not a day');
select is(pg_temp.call(pg_temp.v('owner'),
    $$ select public.admin_config_set('drop_weekday', '5') $$) ->> 'value', '5', 'changed');
select is(public.cfg('drop_weekday'), '5'::jsonb, 'and in force');
select is(
  (select meta from public.audit_log where action = 'config_set' and target_id = 'drop_weekday'),
  '{"before": 4, "after": 5}'::jsonb, 'with what it was and what it is in the audit log');
select pg_temp.call(pg_temp.v('owner'),
  $$ select public.admin_config_set('safety_phone', null) $$);
select is(public.cfg('safety_phone'), 'null'::jsonb, 'a setting can be emptied');

-- The second factor can't be demanded by someone who has not used theirs.
select pg_temp.refused(pg_temp.v('owner'),
  $$ select public.admin_config_set('staff_mfa_required', 'true') $$, 'mfa_needed',
  'an owner without a second factor cannot require it');
select is(pg_temp.second_factor(pg_temp.v('owner'),
    $$ select public.admin_config_set('staff_mfa_required', 'true') $$) ->> 'value', 'true',
  'one signed in with it can');
select pg_temp.refused(pg_temp.v('owner'),
  $$ select public.admin_config_set('staff_mfa_required', 'false') $$, 'not_allowed',
  'and then a password alone cannot turn it off');
select is(pg_temp.second_factor(pg_temp.v('owner'),
    $$ select public.admin_config_set('staff_mfa_required', 'false') $$) ->> 'value', 'false',
  'with the second factor it can');

select is(
  pg_temp.call(pg_temp.v('owner'), $$ select public.admin_config() $$)
    -> 'history' -> 0 ->> 'by', 'owner@ops.test', 'the history says who');

-- Flags
select pg_temp.refused(pg_temp.v('owner'),
  $$ select public.admin_flag_set('man_first_mode', null, true) $$, 'not_supported',
  'an unbuilt flag cannot be switched');
select pg_temp.refused(pg_temp.v('owner'),
  $$ select public.admin_flag_set('nope', null, true) $$, 'unknown_key', 'unknown flag');
select pg_temp.refused(pg_temp.v('owner'),
  $$ select public.admin_flag_set('same_gender_intros', 'xyz', true) $$, 'invalid_value',
  'unknown city');
select pg_temp.refused(pg_temp.v('owner'),
  $$ select public.admin_flag_set('same_gender_intros', null, null) $$, 'invalid_value',
  'the global value cannot be removed');
select pg_temp.call(pg_temp.v('owner'),
  $$ select public.admin_flag_set('same_gender_intros', 'blr', true) $$);
select ok(public.flag('same_gender_intros', 'blr')
          and not public.flag('same_gender_intros', 'pnq'), 'on in one city only');
select pg_temp.call(pg_temp.v('owner'),
  $$ select public.admin_flag_set('same_gender_intros', 'blr', null) $$);
select is((select count(*)::int from public.feature_flags
           where key = 'same_gender_intros' and city_code is not null), 0,
  'and back to following the rest');
select is(
  (select count(*)::int from jsonb_array_elements(
     pg_temp.call(pg_temp.v('owner'), $$ select public.admin_config() $$) -> 'flags') f
   where not (f ->> 'supported')::boolean), 4, 'the unbuilt flags are marked');

-- Cities
select pg_temp.keep('approved', tests.create_member('+919100070099', 'approved', 'woman', 'pnq'));
update public.cities set is_open = false, weekly_matching_open = false where code = 'pnq';
select pg_temp.refused(pg_temp.v('owner'),
  $$ select public.admin_city_set('pnq', weekly_matching_open => true) $$, 'invalid_value',
  'weekly introductions need an open city');
select pg_temp.refused(pg_temp.v('owner'),
  $$ select public.admin_city_set('pnq', max_male_share => 1.5) $$, 'invalid_value',
  'a share is at most 1');
select pg_temp.refused(pg_temp.v('owner'),
  $$ select public.admin_city_set('xyz', is_open => true) $$, 'invalid_value', 'unknown city');
select is(
  pg_temp.call(pg_temp.v('owner'),
    $$ select public.admin_city_set('pnq', true, true, false, 0.55) $$),
  '{"code": "pnq", "name": "Pune", "is_open": true, "weekly_matching_open": true,
    "require_pair_review": false, "max_male_share": 0.55}'::jsonb, 'the city is switched');
select is((select onboarding_state::text from public.profiles where id = pg_temp.v('approved')),
  'active', 'and its approved members are now in matching');

-- Areas and travel times
select pg_temp.keep('area', (pg_temp.call(pg_temp.v('owner'),
  $$ select public.admin_area_save('blr', 'Ulsoor', 12.98, 77.62) $$) ->> 'area_id')::uuid);
select is((select count(*)::int from public.area_travel_minutes
           where from_area = pg_temp.v('area') or to_area = pg_temp.v('area')),
  2 * (select count(*)::int from public.areas where city_code = 'blr') - 1,
  'a new area gets an estimate to and from every other');
select pg_temp.refused(pg_temp.v('owner'),
  $$ select public.admin_area_save('blr', 'ulsoor', 12.98, 77.62) $$, 'invalid_value',
  'two areas cannot share a name');
select pg_temp.refused(pg_temp.v('owner'),
  $$ select public.admin_area_save('blr', 'Greenwich', 51.47, 0) $$, 'invalid_value',
  'an area is in India');
select pg_temp.refused(pg_temp.v('owner'),
  format($$ select public.admin_area_save('pnq', 'Elsewhere', 18.5, 73.8, %L) $$,
         pg_temp.v('area')), 'not_found', 'an area cannot be moved to another city');
select pg_temp.call(pg_temp.v('owner'), format(
  $$ select public.admin_area_save('blr', 'Halasuru', 12.981, 77.621, %L) $$, pg_temp.v('area')));
select is((select name from public.areas where id = pg_temp.v('area')), 'Halasuru', 'renamed');

select pg_temp.keep('indiranagar',
  (select id from public.areas where city_code = 'blr' and name = 'Indiranagar'));
select is(pg_temp.call(pg_temp.v('owner'), format(
    $$ select public.admin_travel_set('[{"from_area_id": "%s", "to_area_id": "%s",
       "minutes": 14}, {"from_area_id": "%s", "to_area_id": "%s", "minutes": 8}]') $$,
    pg_temp.v('area'), pg_temp.v('indiranagar'), pg_temp.v('area'), pg_temp.v('area')))
  ->> 'updated', '3', 'measured times replace the estimates, both ways');
select is((select array_agg(minutes order by from_area) from public.area_travel_minutes
           where (from_area, to_area) in ((pg_temp.v('area'), pg_temp.v('indiranagar')),
                                          (pg_temp.v('indiranagar'), pg_temp.v('area')))),
  array[14, 14]::smallint[], 'in both directions');
select pg_temp.refused(pg_temp.v('owner'), format(
  $$ select public.admin_travel_set('[{"from_area_id": "%s", "to_area_id": "%s",
     "minutes": 301}]') $$, pg_temp.v('area'), pg_temp.v('indiranagar')),
  'invalid_value', 'at most five hours');
select pg_temp.refused(pg_temp.v('owner'), format(
  $$ select public.admin_travel_set('[{"from_area_id": "%s", "to_area_id": "%s",
     "minutes": 30}]') $$, pg_temp.v('area'),
  (select id from public.areas where city_code = 'pnq' limit 1)),
  'invalid_value', 'not between two cities');
select ok(jsonb_array_length(pg_temp.call(pg_temp.v('owner'),
    $$ select public.admin_areas('blr') $$) -> 'areas') >= 19, 'the areas are listed');

-- Nobody outside the server reaches the machinery.
select tests.authenticate(pg_temp.v('owner'));
select throws_ok($$ select public.health_watch() $$, '42501', null, 'not health_watch');
select throws_ok($$ select public.retention_sweep() $$, '42501', null, 'not retention_sweep');
select throws_ok($$ select public.report_host_health(1) $$, '42501', null,
  'not report_host_health');
select throws_ok($$ select * from public.kpi_members $$, '42501', null, 'not the KPI views');
select throws_ok($$ select * from public.host_health $$, '42501', null, 'not host_health');
select tests.as_postgres();

---------------------------------------------------------------------------
-- The numbers, over four weeks of June 2026 in Pune
---------------------------------------------------------------------------
create function pg_temp.person(
  p_name text, p_phone text, p_gender public.gender, p_verified timestamptz,
  p_approved timestamptz default null, p_test boolean default false
) returns uuid language plpgsql as $$
declare v_id uuid := tests.create_member(p_phone, 'active', p_gender, 'pnq');
begin
  update public.profiles set is_test = p_test where id = v_id;
  update public.private_details set phone_e164 = p_phone where user_id = v_id;
  if p_verified is not null then
    insert into public.verifications (user_id, provider, provider_ref, status, completed_at)
    values (v_id, 'manual', 'kpi-' || p_name, 'passed', p_verified);
  end if;
  if p_approved is not null then
    insert into public.audit_log (actor_kind, action, target_type, target_id, created_at)
    values ('staff', 'profile_approve', 'profile', v_id::text, p_approved);
  end if;
  perform pg_temp.keep(p_name, v_id);
  return v_id;
end $$;

create function pg_temp.pair(
  p_one text, p_two text, p_sent timestamptz, p_mutual timestamptz default null
) returns uuid language sql as $$
  insert into public.introductions (city_code, a_id, b_id, status, note_for_a, note_for_b,
    sent_at, expires_at, mutual_at)
  values ('pnq', least(pg_temp.v(p_one), pg_temp.v(p_two)),
    greatest(pg_temp.v(p_one), pg_temp.v(p_two)),
    case when p_mutual is null then 'expired' else 'mutual' end::public.intro_status,
    'a', 'b', p_sent, p_sent + interval '48 hours', p_mutual)
  returning id;
$$;

select pg_temp.person('w1', '+919100070001', 'woman', '2026-06-02 10:00+05:30',
  '2026-06-02 12:00+05:30');
select pg_temp.person('w2', '+919100070002', 'woman', '2026-06-03 10:00+05:30',
  '2026-06-03 12:00+05:30');
select pg_temp.person('m1', '+919100070003', 'man', '2026-06-02 10:00+05:30',
  '2026-06-02 12:00+05:30');
select pg_temp.person('m2', '+919100070004', 'man', '2026-06-01 10:00+05:30',
  '2026-06-01 12:00+05:30');
select pg_temp.person('m3', '+919100070005', 'man', '2026-06-02 10:00+05:30',
  '2026-06-12 12:00+05:30');
select pg_temp.person('unverified', '+919100070006', 'woman', null);
select pg_temp.person('later', '+919100070007', 'woman', '2026-07-10 10:00+05:30');
select pg_temp.person('tw', '+919100070008', 'woman', '2026-06-02 10:00+05:30',
  '2026-06-02 12:00+05:30', true);
select pg_temp.person('tm', '+919100070009', 'man', '2026-06-02 10:00+05:30',
  '2026-06-02 12:00+05:30', true);

-- Three waited in June (one of them test, one never joined), one in May.
insert into public.waitlist (phone_e164, city_code, gender, created_at) values
  ('+919100070002', 'pnq', 'woman', '2026-06-01 09:00+05:30'),
  ('+919100070003', 'pnq', 'man', '2026-06-20 09:00+05:30'),
  ('+919100079999', 'pnq', 'man', '2026-06-21 09:00+05:30'),
  ('+910000070001', 'pnq', 'man', '2026-06-21 09:00+05:30'),
  ('+919100070004', 'pnq', 'man', '2026-05-30 09:00+05:30');

do $$
declare
  v_venue uuid;
  v_i1 uuid;
  v_i2 uuid;
  v_slot1 uuid;
  v_slot2 uuid;
  v_partner uuid;
  v_event uuid;
begin
  insert into public.venues (name, city_code, area_id, address)
  select 'KPI Cafe', 'pnq', id, '1 Road' from public.areas
  where city_code = 'pnq' and name = 'Camp' returning id into v_venue;
  insert into public.venue_slots (venue_id, starts_at)
  values (v_venue, '2026-06-08 19:00+05:30') returning id into v_slot1;
  insert into public.venue_slots (venue_id, starts_at)
  values (v_venue, '2026-06-09 19:00+05:30') returning id into v_slot2;

  v_i1 := pg_temp.pair('w1', 'm1', '2026-06-04 12:00+05:30', '2026-06-05 12:00+05:30');
  v_i2 := pg_temp.pair('w2', 'm2', '2026-06-04 12:00+05:30', '2026-06-05 12:00+05:30');
  perform pg_temp.pair('w1', 'm2', '2026-06-11 12:00+05:30', '2026-06-12 12:00+05:30');
  perform pg_temp.pair('w2', 'm1', '2026-06-11 12:00+05:30');
  perform pg_temp.pair('w1', 'm3', '2026-06-18 12:00+05:30');
  perform pg_temp.pair('tw', 'tm', '2026-06-11 12:00+05:30', '2026-06-12 12:00+05:30');

  insert into public.dates (intro_id, slot_id, offered_slot_ids, status, confirmed_at,
    a_showed, b_showed, meet_again_both)
  values (v_i1, v_slot1, '{}', 'completed', '2026-06-05 15:00+05:30', true, true, true),
         (v_i2, v_slot2, '{}', 'completed', '2026-06-05 15:00+05:30', true, false, false);
  insert into public.payments (user_id, date_id, purpose, amount_paise, status,
    idempotency_key, invoice_number, created_at)
  select pg_temp.v('m1'), d.id, 'date_pass', 39900, 'captured', 'kpi-1', 'KPI-1',
         '2026-06-05 14:00+05:30'
  from public.dates d where d.intro_id = v_i1;

  insert into public.partners (name, kind, city_code, contact_email, share_months)
  values ('Run Club', 'community', 'pnq', 'run@ops.test', 6) returning id into v_partner;
  insert into public.events (partner_id, city_code, title, starts_at, ends_at, capacity,
    approved_at)
  values (v_partner, 'pnq', 'Sunday run', '2026-06-10 07:00+05:30', '2026-06-10 09:00+05:30',
    20, '2026-06-01 09:00+05:30') returning id into v_event;
  insert into public.events (partner_id, city_code, title, starts_at, ends_at, capacity,
    approved_at, cancelled_at)
  values (v_partner, 'pnq', 'Rained off', '2026-06-17 07:00+05:30', '2026-06-17 09:00+05:30',
    20, '2026-06-01 09:00+05:30', '2026-06-15 09:00+05:30');
  insert into public.partner_codes (code, partner_id, event_id)
  values ('KPIRUN', v_partner, v_event);
  insert into public.partner_members (user_id, partner_id, code, attributed_at, share_until)
  values (pg_temp.v('m3'), v_partner, 'KPIRUN', '2026-06-01 10:00+05:30', now()),
         (pg_temp.v('unverified'), v_partner, 'KPIRUN', '2026-06-09 10:00+05:30', now());
  perform pg_temp.keep('partner', v_partner);
end $$;

select set_config('t.kpi', pg_temp.call(pg_temp.v('analyst'),
  $$ select public.admin_metrics('pnq', '2026-06-01', '2026-06-28') $$)::text, true);

create function pg_temp.tile(p_key text) returns jsonb language sql as $$
  select t - 'target' - 'key' from jsonb_array_elements(
    current_setting('t.kpi')::jsonb -> 'tiles') t where t ->> 'key' = p_key;
$$;

select is(pg_temp.tile('women_share'),
  '{"value": 0.4000, "numerator": 2, "denominator": 5}'::jsonb,
  'women are 2 of the 5 verified');
select is(pg_temp.tile('waitlist_to_verified'),
  '{"value": 0.6667, "numerator": 2, "denominator": 3}'::jsonb,
  '2 of the 3 who waited in June are verified');
select is(pg_temp.tile('mutual_rate'),
  '{"value": 0.6000, "numerator": 3, "denominator": 5}'::jsonb, '3 of 5 sent were mutual');
select is(pg_temp.tile('booked_rate'),
  '{"value": 0.6667, "numerator": 2, "denominator": 3}'::jsonb, '2 of 3 mutual were booked');
select is(pg_temp.tile('show_up_rate'),
  '{"value": 0.5000, "numerator": 1, "denominator": 2}'::jsonb, 'both came to 1 of 2');
select is(pg_temp.tile('meet_again_rate'),
  '{"value": 0.5000, "numerator": 1, "denominator": 2}'::jsonb,
  '1 of 2 dates would be repeated');
select is(pg_temp.tile('paying_men'),
  '{"value": 0.5000, "numerator": 1, "denominator": 2}'::jsonb,
  '1 of the 2 men with a match bought a pass');
select is(pg_temp.tile('verified_per_event'),
  '{"value": 1.0000, "numerator": 1, "denominator": 1}'::jsonb,
  'one new verified member for one event');
select is(pg_temp.tile('days_to_first_intro'),
  '{"value": 2.00, "numerator": 2.00, "denominator": 5}'::jsonb,
  'the median of 1, 2, 2, 3 and 6 days');
select is(pg_temp.tile('dates_booked') ->> 'value', '2', 'two dates booked');
select is(pg_temp.tile('passes_sold') ->> 'value', '1', 'one pass sold');
select is(current_setting('t.kpi')::jsonb -> 'weeks', '[
  {"week": "2026-06-01", "sent": 2, "mutual": 2, "booked": 2, "completed": 2,
   "both_showed": 1, "meet_again": 1},
  {"week": "2026-06-08", "sent": 2, "mutual": 1, "booked": 0, "completed": 0,
   "both_showed": 0, "meet_again": 0},
  {"week": "2026-06-15", "sent": 1, "mutual": 0, "booked": 0, "completed": 0,
   "both_showed": 0, "meet_again": 0},
  {"week": "2026-06-22", "sent": 0, "mutual": 0, "booked": 0, "completed": 0,
   "both_showed": 0, "meet_again": 0}]'::jsonb, 'the weekly funnel');
select is(
  (select p - 'partner_id' from jsonb_array_elements(
     current_setting('t.kpi')::jsonb -> 'partners') p
   where p ->> 'partner_id' = pg_temp.v('partner')::text),
  '{"name": "Run Club", "city_code": "pnq", "events": 1, "members_brought": 2,
    "verified": 1, "passes": 0, "share_paise": 0}'::jsonb, 'the host''s figures');
select is(
  (select t ->> 'value' from jsonb_array_elements(pg_temp.call(pg_temp.v('analyst'),
     $$ select public.admin_metrics('blr', '2026-06-01', '2026-06-28') $$) -> 'tiles') t
   where t ->> 'key' = 'mutual_rate'), null,
  'another city has none of it, and no rate without a count');
select pg_temp.refused(pg_temp.v('analyst'),
  $$ select public.admin_metrics(null, '2026-06-28', '2026-06-01') $$, 'invalid_value',
  'the period must run forwards');
select pg_temp.refused(pg_temp.v('analyst'),
  $$ select public.admin_metrics('xyz') $$, 'invalid_value', 'unknown city');
select pg_temp.refused(pg_temp.v('w1'),
  $$ select public.admin_metrics() $$, 'not_allowed', 'members see no numbers');

---------------------------------------------------------------------------
-- Health
---------------------------------------------------------------------------
create function pg_temp.raised() returns text[] language sql as $$
  select array(select jsonb_array_elements_text(public.health_watch() -> 'raised'));
$$;

delete from cron.job_run_details;
insert into cron.job_run_details (jobid, runid, status, start_time, command, database,
  username)
select j.jobid, 990000000 + j.jobid, case when j.jobname = 'date-clock' then 'failed'
         else 'succeeded' end,
  case when j.jobname = 'notify-email' then now() - interval '1 hour' else now() end,
  'x', 'postgres', 'postgres'
from cron.job j where j.jobname in ('date-clock', 'notify-email', 'chat-close');

insert into public.notifications (user_id, kind, channel, payload, scheduled_for, title, body)
values (pg_temp.v('w1'), 'verified', 'push', '{}', now() - interval '20 minutes', 't', 'b');
insert into public.sms_sends (ip_hash, provider, ok)
select null, 'msg91', g > 3 from generate_series(1, 6) g;
insert into public.payments (user_id, date_id, purpose, amount_paise, status,
  idempotency_key, invoice_number, updated_at)
select pg_temp.v('m2'), date_id, 'date_pass', 39900, 'captured', 'kpi-stuck', 'KPI-2',
       now() - interval '20 minutes'
from public.payments where idempotency_key = 'kpi-1';
update public.dates set status = 'pending_payment'
where id = (select date_id from public.payments where idempotency_key = 'kpi-1');
insert into public.moderation_queue (item_type, item_id, user_id, reason, created_at)
values ('profile', pg_temp.v('w1'), pg_temp.v('w1'), 'name_mismatch',
        now() - interval '30 hours');
insert into net._http_response (id, status_code, created)
select 990000000 + g, 500, now() from generate_series(1, 3) g;
set local role service_role;
select public.report_host_health(96, now() - interval '3 days');
reset role;

select set_config('t.raised', to_jsonb(pg_temp.raised())::text, true);
select ok(current_setting('t.raised')::jsonb ? k, 'raised: ' || k)
from unnest(array['cron_failed:date-clock', 'cron_stale:notify-email', 'edge_errors',
  'outbox_stuck', 'captured_not_booked', 'otp_failures', 'slots_low:pnq', 'review_late',
  'disk_full', 'backup_old']) k;
select ok(not current_setting('t.raised')::jsonb ? 'cron_stale:chat-close',
  'a job that ran is not reported');
select ok(not current_setting('t.raised')::jsonb ? 'host_silent', 'the host just reported');
select is((select severity from public.ops_alerts
           where dedupe_key = 'health:disk_full' and resolved_at is null), 'p0',
  'a nearly full disk pages');
select pg_temp.raised();
select is((select count(*)::int from public.ops_alerts
           where dedupe_key = 'health:outbox_stuck'), 1, 'one alert however often it looks');

update public.notifications set sent_at = now() where sent_at is null;
delete from public.sms_sends;
update public.dates set status = 'completed'
where id = (select date_id from public.payments where idempotency_key = 'kpi-1');
update public.moderation_queue set status = 'approved', decided_at = now()
where status = 'pending';
delete from net._http_response where id > 990000000;
update cron.job_run_details set status = 'succeeded', start_time = now();
select public.report_host_health(40, now());
select set_config('t.raised', to_jsonb(pg_temp.raised())::text, true);
select is(
  (select count(*)::int from unnest(array['cron_failed:date-clock', 'cron_stale:notify-email',
     'edge_errors', 'outbox_stuck', 'captured_not_booked', 'otp_failures', 'disk_full',
     'backup_old']) k
   join public.ops_alerts a on a.dedupe_key = 'health:' || k and a.resolved_at is null), 0,
  'what is put right closes its own alert');
update public.host_health set reported_at = now() - interval '2 hours';
select ok('host_silent' = any (pg_temp.raised()), 'a silent host is noticed');

---------------------------------------------------------------------------
-- Money notices carry no contact details
---------------------------------------------------------------------------
select public.record_payment_event('evt_ops_1', '{"event": "payment.failed", "payload":
  {"payment": {"entity": {"id": "pay_ops", "order_id": "order_none", "amount": 39900,
   "status": "failed", "contact": "+919100070001", "email": "w1@example.test",
   "vpa": "w1@upi", "card": {"last4": "1111"}, "method": "upi"}}}}');
select is(
  (select payload #> '{payload,payment,entity}' from public.payment_events
   where provider_event_id = 'evt_ops_1'),
  '{"id": "pay_ops", "order_id": "order_none", "amount": 39900, "status": "failed",
    "method": "upi"}'::jsonb, 'who paid how is not stored');

---------------------------------------------------------------------------
-- Retention
---------------------------------------------------------------------------
insert into public.notifications (user_id, kind, channel, payload, scheduled_for, sent_at,
  title, body, dedupe_key)
values (pg_temp.v('w1'), 'verified', 'push', '{}', now() - interval '91 days', now(), 'old',
  'b', 'ops-old'),
  (pg_temp.v('w1'), 'verified', 'push', '{}', now() - interval '89 days', now(), 'kept', 'b',
  'ops-new');
insert into public.support_requests (reference, user_id, topic, message, status, respond_by,
  closed_at)
values ('ML-OPSOLD', pg_temp.v('w1'), 'help', 'an old question', 'closed', now(),
  now() - interval '400 days'),
  ('ML-OPSNEW', pg_temp.v('w1'), 'help', 'a new question', 'closed', now(), now());
insert into public.devices (user_id, fcm_token, platform, app_version, last_seen_at)
values (pg_temp.v('w1'), 'ops-old-' || repeat('x', 30), 'android', '1.0.0',
  now() - interval '300 days'),
  (pg_temp.v('w1'), 'ops-new-' || repeat('x', 30), 'android', '1.0.0', now());
insert into public.waitlist (phone_e164, city_code, gender, admitted_at)
values ('+919100071111', 'pnq', 'man', now() - interval '400 days'),
       ('+919100071112', 'pnq', 'man', now() - interval '10 days');
insert into public.moderation_queue (item_type, item_id, user_id, reason, status, decided_at)
values ('profile', pg_temp.v('m1'), pg_temp.v('m1'), 'ops_old', 'approved',
  now() - interval '400 days'),
  ('profile', pg_temp.v('m1'), pg_temp.v('m1'), 'did_not_match_photos', 'approved',
  now() - interval '400 days');
insert into public.ops_alerts (kind, severity, dedupe_key, text, resolved_at)
values ('ops_old', 'warn', 'ops-old-alert', 'old', now() - interval '200 days');

select ok((public.retention_sweep() ->> 'notifications')::int >= 1, 'the sweep runs');
select is((select array_agg(title) from public.notifications
           where dedupe_key in ('ops-old', 'ops-new')), array['kept'],
  'notices are kept 90 days');
select is((select array_agg(reference) from public.support_requests
           where reference like 'ML-OPS%'), array['ML-OPSNEW'],
  'closed support requests a year');
select is((select count(*)::int from public.devices where fcm_token like 'ops-%'), 1,
  'phones unused for nine months are forgotten');
select is((select array_agg(phone_e164) from public.waitlist
           where phone_e164 like '+9191000711%'), array['+919100071112'],
  'an admitted place nobody took is kept a year');
select is((select array_agg(reason) from public.moderation_queue
           where user_id = pg_temp.v('m1')), array['did_not_match_photos'],
  'photo complaints stay, being counted from');
select is((select count(*)::int from public.ops_alerts where dedupe_key = 'ops-old-alert'), 0,
  'old resolved alerts go');
select ok((select count(*) = 2 from cron.job
           where jobname in ('health-watch', 'retention-sweep')), 'both are scheduled');

select * from finish();
rollback;
