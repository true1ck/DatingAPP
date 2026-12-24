-- The matching desk, and running the business: the waiting list, members by
-- where they got to, data copies and deletions for people who write in, and
-- what staff can see of events and settings.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

create function pg_temp.keep(p_name text, p_id uuid) returns void language sql as $$
  select set_config('t.' || p_name, p_id::text, true);
$$;

create function pg_temp.call(p_who text, p_sql text) returns jsonb language plpgsql as $$
declare v_result jsonb;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  execute p_sql into v_result;
  perform tests.as_postgres();
  return v_result;
end $$;

create function pg_temp.run(p_who text, p_sql text) returns void language plpgsql as $$
begin
  perform tests.authenticate(pg_temp.t(p_who));
  execute p_sql;
  perform tests.as_postgres();
end $$;

create function pg_temp.refused(p_who text, p_sql text, p_code text, p_what text)
returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  v_out := throws_ok(p_sql, 'P0001', p_code, p_what);
  perform tests.as_postgres();
  return v_out;
end $$;

grant execute on function pg_temp.t(text) to authenticated;

select pg_temp.keep('owner', tests.create_staff('own244@test.invalid', 'owner'));
select pg_temp.keep('reviewer', tests.create_staff('rev244@test.invalid', 'reviewer'));
select pg_temp.keep('safety', tests.create_staff('saf244@test.invalid', 'safety'));
select pg_temp.keep('support', tests.create_staff('sup244@test.invalid', 'support'));
select pg_temp.keep('asha', tests.create_member('+919724400001', 'approved'));
select pg_temp.keep('ravi', tests.create_member('+919724400002', 'active', 'man'));
select pg_temp.keep('mira', tests.create_member('+919724400003', 'active'));
update public.profiles set first_name = 'Zubeida' where id = pg_temp.t('asha');
update public.profiles set first_name = 'Zoravar' where id = pg_temp.t('ravi');

---------------------------------------------------------------------------
-- This week, notes, and runs waiting
---------------------------------------------------------------------------
select is(pg_temp.call('reviewer', 'select public.admin_week_run(''blr'')') ->> 'run_id', null,
  'no run yet for this week');
with run as (
  insert into public.match_runs (city_code, kind, week_start, status, params)
  values ('blr', 'weekly',
    (pg_temp.call('reviewer', 'select public.admin_week_run(''blr'')') ->> 'week_start')::date,
    'proposed', '{}')
  returning id)
select pg_temp.keep('run', id) from run;
select is(pg_temp.call('reviewer', 'select public.admin_week_run(''blr'')') ->> 'run_id',
  pg_temp.t('run')::text, 'and then it is named');
select is(extract(isodow from (pg_temp.call('reviewer',
  'select public.admin_week_run(''blr'')') ->> 'week_start')::date)::int, 4, 'a Thursday');

select pg_temp.keep('pair', tests.create_intro(pg_temp.t('asha'), pg_temp.t('ravi'),
  'proposed'));
update public.introductions set run_id = pg_temp.t('run') where id = pg_temp.t('pair');
select is((select x ->> 'waiting' from jsonb_array_elements(
    pg_temp.call('reviewer', 'select public.admin_runs(''blr'')')) x
  where x ->> 'id' = pg_temp.t('run')::text), '1', 'the run says how many wait');
select pg_temp.refused('reviewer', format(
  'select public.admin_pair_action(%L, ''approve'', note_for_a => '''', note_for_b => ''b'')',
  pg_temp.t('pair')), 'note_required', 'a cleared note is not brought back to approve');
select pg_temp.run('reviewer', format(
  'select public.admin_pair_action(%L, ''edit_note'', note_for_a => '''')', pg_temp.t('pair')));
select is((select coalesce(note_for_a, '-') || ' ' || note_for_b from public.introductions
  where id = pg_temp.t('pair')), '- note b', 'cleared stays cleared, the other untouched');

---------------------------------------------------------------------------
-- Finding people
---------------------------------------------------------------------------
select is(jsonb_array_length(pg_temp.call('reviewer',
  'select public.admin_match_search(''Zu'', ''blr'')')), 1, 'found by name');
select pg_temp.refused('reviewer', 'select public.admin_match_search(''Z'', ''blr'')',
  'too_short', 'two letters at least');
select pg_temp.refused('support', 'select public.admin_match_search(''Zu'', ''blr'')',
  'not_allowed', 'the desk''s roles only');
select is(pg_temp.call('reviewer', format('select public.admin_match_member(%L)',
  pg_temp.t('ravi'))) ->> 'city_code', 'blr', 'one person by id');
select ok((select bool_or(x ->> 'id' = pg_temp.t('mira')::text)
    and not bool_or(x ->> 'id' = pg_temp.t('asha')::text)
  from jsonb_array_elements(pg_temp.call('reviewer',
    'select public.admin_unmatched(''blr'')')) x),
  'who has had nobody this week');

---------------------------------------------------------------------------
-- The waiting list
---------------------------------------------------------------------------
insert into public.waitlist (phone_e164, city_code, gender)
values ('+919724400009', 'blr', 'man');
select pg_temp.keep('wait', (select id from public.waitlist
  where phone_e164 = '+919724400009'));
select ok((select bool_or(x ->> 'phone_e164' = '+919724400009') from jsonb_array_elements(
  pg_temp.call('support', 'select public.admin_waitlist(''blr'')') -> 'waiting') x),
  'support can see who is waiting');
select pg_temp.refused('support', format('select to_jsonb(public.admin_admit_one(%L))',
  pg_temp.t('wait')), 'not_allowed', 'only the owner lets someone in');
select pg_temp.run('owner', format('select public.admin_admit_one(%L)', pg_temp.t('wait')));
select ok((select admitted_at is not null from public.waitlist where id = pg_temp.t('wait')),
  'let in');
select pg_temp.refused('owner', format('select to_jsonb(public.admin_admit_one(%L))',
  pg_temp.t('wait')), 'not_found', 'once');

---------------------------------------------------------------------------
-- Members by state, and the member page
---------------------------------------------------------------------------
select ok((pg_temp.call('support', 'select public.admin_members_by_state()')
  -> 'counts' ->> 'approved')::int >= 1, 'counts by state');
select ok((select bool_or(x ->> 'id' = pg_temp.t('asha')::text) from jsonb_array_elements(
  pg_temp.call('support', 'select public.admin_members_by_state(''approved'')') -> 'members') x),
  'and the members in one');
select pg_temp.refused('support', 'select public.admin_members_by_state(''nonsense'')',
  'invalid_status', 'a listed state');
select ok(pg_temp.call('support', format('select public.admin_member(%L)', pg_temp.t('asha')))
  ?& array['incidents', 'no_shows', 'support'], 'the member page has the rest');

---------------------------------------------------------------------------
-- A copy and a deletion for someone who wrote in
---------------------------------------------------------------------------
update public.profiles set banned_from = 'active', onboarding_state = 'banned'
where id = pg_temp.t('mira');
select pg_temp.refused('support', format('select public.admin_request_export(%L, ''x'')',
  pg_temp.t('mira')), 'reason_required', 'say why');
select pg_temp.keep('export', (pg_temp.call('support', format(
  'select public.admin_request_export(%L, ''Asked by email.'')', pg_temp.t('mira')))
  ->> 'request_id')::uuid);
select pg_temp.refused('support', format(
  'select public.admin_request_export(%L, ''Asked again.'')', pg_temp.t('mira')),
  'request_pending', 'one at a time');
select pg_temp.refused('owner', format('select to_jsonb(public.admin_export_file(%L))',
  pg_temp.t('export')), 'not_found', 'nothing to fetch yet');
update public.data_requests set status = 'processing' where id = pg_temp.t('export');
select public.finish_export(pg_temp.t('export'), 'u/copy.json', null);
select is((select count(*)::int from public.notifications
  where user_id = pg_temp.t('mira') and kind = 'export_ready'), 0,
  'a closed account is not told by the app');
-- The copy holds their chats and answers: support asks for it, an owner sends it.
select pg_temp.refused('support', format('select to_jsonb(public.admin_export_file(%L))',
  pg_temp.t('export')), 'not_allowed', 'support may not read it');
select is(pg_temp.call('support', 'select to_jsonb(public.staff_may_read_export(''u/copy.json''))')
  #>> '{}', 'false', 'nor its file in storage');
select is((select (x ->> 'staff_can_download') || ' ' || (x ->> 'sent_by_staff')
  from jsonb_array_elements(pg_temp.call('support', 'select public.admin_data_requests()')
    -> 'exports') x where x ->> 'request_id' = pg_temp.t('export')::text),
  'false true', 'support sees that it waits for an owner');
select is((select x ->> 'staff_can_download'
  from jsonb_array_elements(pg_temp.call('owner', 'select public.admin_data_requests()')
    -> 'exports') x where x ->> 'request_id' = pg_temp.t('export')::text), 'true',
  'who may download it');
select is(pg_temp.call('owner', format('select to_jsonb(public.admin_export_file(%L))',
  pg_temp.t('export'))) #>> '{}', 'u/copy.json', 'and does');
select pg_temp.refused('safety', format('select to_jsonb(public.admin_export_file(%L))',
  pg_temp.t('export')), 'not_allowed', 'nobody else');
-- A copy someone asked for themselves stays theirs.
insert into public.data_requests (user_id, kind, status, file_path, completed_at)
values (pg_temp.t('asha'), 'export', 'done', 'u/own.json', now());
select ok((select not public.staff_may_read_export('u/own.json')), 'not one they made');

select ok((pg_temp.call('support', format(
  'select public.admin_delete_member(%L, ''Asked by email.'')', pg_temp.t('asha')))
  ? 'hard_delete_on'), 'a deletion is ordered');
select ok((select erase_after is not null from public.profiles where id = pg_temp.t('asha')),
  'and scheduled');
select pg_temp.refused('support', format(
  'select public.admin_delete_member(%L, ''Asked twice.'')', pg_temp.t('asha')),
  'already_ordered', 'once');
select pg_temp.refused('support', format(
  'select public.admin_delete_member(%L, ''A colleague.'')', pg_temp.t('safety')),
  'not_found', 'staff without a member account are not members');

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
with partner as (
  insert into public.partners (name, kind, city_code, contact_email)
  values ('Page Turners', 'community', 'blr', 'hosts244@test.invalid')
  returning id)
select pg_temp.keep('partner', id) from partner;
with event as (
  insert into public.events (partner_id, city_code, title, starts_at, ends_at, capacity,
    age_min, age_max, submitted_at, approved_at, picks_close_at)
  values (pg_temp.t('partner'), 'blr', 'Poetry night', now() + interval '3 days',
    now() + interval '3 days 2 hours', 20, 21, 40, now(), now(), now() + interval '5 days')
  returning id)
select pg_temp.keep('event', id) from event;
insert into public.event_rsvps (event_id, user_id, status)
values (pg_temp.t('event'), pg_temp.t('ravi'), 'going');

select is(pg_temp.call('safety', format('select public.admin_event_guests(%L)',
  pg_temp.t('event'))) #>> '{0,phone_e164}', '+919724400002', 'safety can reach the guests');
select pg_temp.refused('reviewer', format('select public.admin_event_guests(%L)',
  pg_temp.t('event')), 'not_allowed', 'reviewers don''t get numbers');
select pg_temp.run('reviewer', format(
  'select public.admin_event_edit(%L, ''Poetry evening'', ''Bring one poem.'')',
  pg_temp.t('event')));
select is((select title || ': ' || description from public.events
  where id = pg_temp.t('event')), 'Poetry evening: Bring one poem.', 'the words are corrected');
select pg_temp.refused('reviewer', format(
  'select to_jsonb(public.admin_event_edit(%L, ''Call 9876543210''))', pg_temp.t('event')),
  'contains_contact_details', 'without contact details');
update public.events set cancelled_at = now() where id = pg_temp.t('event');
select ok((select bool_or(x ->> 'event_id' = pg_temp.t('event')::text)
  from jsonb_array_elements(pg_temp.call('reviewer', 'select public.admin_events_past()')) x),
  'cancelled events are kept in view');

---------------------------------------------------------------------------
-- Settings, one slot warning, and the second sign-in step
---------------------------------------------------------------------------
select isnt(pg_temp.call('owner',
  'select to_jsonb(public.admin_config_check(''date_pass_price_paise'', ''"x"''))'), null,
  'a bad value is named before it is saved');
select is(pg_temp.call('owner',
  'select to_jsonb(public.admin_config_check(''date_pass_price_paise'', ''39900''))'), null,
  'a good one passes');
select pg_temp.refused('support',
  'select to_jsonb(public.admin_config_check(''date_pass_price_paise'', ''1''))',
  'not_allowed', 'the owner only');

update public.cities set weekly_matching_open = true where code = 'blr';
select public.check_slot_supply('blr');
select public.health_watch();
select is((select count(*)::int from public.ops_alerts
  where resolved_at is null and dedupe_key like '%slots_low:blr'), 1,
  'one warning about café times');

select ok((pg_temp.call('support', 'select to_jsonb(public.is_staff())') #>> '{}')::boolean,
  'staff without a second step');
insert into auth.mfa_factors (id, user_id, friendly_name, factor_type, status, created_at,
  updated_at, secret)
values (gen_random_uuid(), pg_temp.t('support'), 't', 'totp', 'verified', now(), now(), 'x');
select ok(not (pg_temp.call('support', 'select to_jsonb(public.is_staff())') #>> '{}')::boolean,
  'once set up it is asked for');

select * from finish();
rollback;
