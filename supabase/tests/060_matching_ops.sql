begin;
select no_plan();

---------------------------------------------------------------------------
-- A city with five active members and one run waiting for review
---------------------------------------------------------------------------
update public.cities set is_open = true, weekly_matching_open = true where code = 'blr';

create temporary table who (name text primary key, id uuid) on commit drop;
grant select on who to authenticated;
insert into who
select n, tests.create_member('+9194200000' || lpad(i::text, 2, '0'), 'active', g::public.gender)
from (values ('asha', 1, 'woman'), ('bala', 2, 'man'), ('chetan', 3, 'man'),
             ('divya', 4, 'woman'), ('eshan', 5, 'man')) as v(n, i, g);
update public.profiles p set first_name = initcap(w.name), birth_date = date '1996-01-01'
from who w where w.id = p.id;

create function pg_temp.id(p_name text) returns uuid language sql as
  $$ select id from who where name = p_name $$;
grant execute on function pg_temp.id(text) to authenticated;
create function pg_temp.pair_score(p_run uuid, p_one text, p_two text, p_final numeric)
returns void language sql as $$
  insert into public.pair_scores (run_id, a_id, b_id, score_ab, score_ba, mutual, final, parts)
  values (p_run, least(pg_temp.id(p_one), pg_temp.id(p_two)),
          greatest(pg_temp.id(p_one), pg_temp.id(p_two)),
          p_final, p_final, p_final, p_final, '{}')
$$;
create function pg_temp.intro(p_run uuid, p_one text, p_two text, p_final numeric,
  p_status public.intro_status default 'proposed', p_note text default 'You both cook.')
returns uuid language sql as $$
  insert into public.introductions
    (run_id, city_code, a_id, b_id, status, final_score, note_for_a, note_for_b)
  values (p_run, 'blr', least(pg_temp.id(p_one), pg_temp.id(p_two)),
          greatest(pg_temp.id(p_one), pg_temp.id(p_two)), p_status, p_final, p_note, p_note)
  returning id
$$;
create function pg_temp.new_run() returns uuid language sql as $$
  insert into public.match_runs (city_code, kind, week_start, params, status, pool_size)
  values ('blr', 'weekly', (now() at time zone 'Asia/Kolkata')::date, '{}', 'proposed', 5)
  returning id
$$;
create function pg_temp.status_of(p_one text, p_two text) returns text language sql as $$
  select status::text from public.introductions
  where a_id = least(pg_temp.id(p_one), pg_temp.id(p_two))
    and b_id = greatest(pg_temp.id(p_one), pg_temp.id(p_two))
  order by created_at desc, (status <> 'cancelled') desc limit 1
$$;

---------------------------------------------------------------------------
-- Pool rules
---------------------------------------------------------------------------
select ok((select bool_and(public.in_matching_pool(id)) from who), 'active members are in the pool');

savepoint rules;
update public.profiles set paused_at = now(), onboarding_state = 'paused'
where id = pg_temp.id('asha');
select ok(not public.in_matching_pool(pg_temp.id('asha')), 'not while paused');
update public.profiles set cooldown_until = now() + interval '1 day' where id = pg_temp.id('bala');
select ok(not public.in_matching_pool(pg_temp.id('bala')), 'not during a cooldown');
insert into public.reports (reporter_id, reported_id, context_type, category, priority)
values (pg_temp.id('asha'), pg_temp.id('chetan'), 'profile', 'safety', 'p1');
select ok(not public.in_matching_pool(pg_temp.id('chetan')), 'not with an open serious report');
insert into public.reports (reporter_id, reported_id, context_type, category)
values (pg_temp.id('asha'), pg_temp.id('divya'), 'profile', 'other');
select ok(public.in_matching_pool(pg_temp.id('divya')), 'one minor report is not enough');
insert into public.reports (reporter_id, reported_id, context_type, category)
values (pg_temp.id('bala'), pg_temp.id('divya'), 'profile', 'other');
select ok(not public.in_matching_pool(pg_temp.id('divya')), 'two open reports are');
update public.cities set weekly_matching_open = false where code = 'blr';
select ok(not public.in_matching_pool(pg_temp.id('eshan')), 'not before the city pool opens');
rollback to savepoint rules;

insert into public.blocks (blocker_id, blocked_id)
values (pg_temp.id('divya'), pg_temp.id('chetan'));
select ok(public.pair_is_excluded(pg_temp.id('chetan'), pg_temp.id('divya')),
  'a block works both ways');
select is((select count(*)::int from public.matching_excluded_pairs('blr')), 1,
  'and the engine is told');

---------------------------------------------------------------------------
-- Review
---------------------------------------------------------------------------
select set_config('t.run', pg_temp.new_run()::text, true);
insert into public.match_run_pool (run_id, user_id)
select current_setting('t.run')::uuid, id from who;
select pg_temp.pair_score(current_setting('t.run')::uuid, a, b, f)
from (values ('asha', 'bala', 0.82), ('asha', 'chetan', 0.70), ('asha', 'eshan', 0.68),
             ('divya', 'eshan', 0.78)) as v(a, b, f);
select set_config('t.ab', pg_temp.intro(current_setting('t.run')::uuid, 'asha', 'bala', 0.82)::text,
  true);
select set_config('t.de', pg_temp.intro(current_setting('t.run')::uuid, 'divya', 'eshan', 0.78,
  'proposed', null)::text, true);
select set_config('t.reviewer', tests.create_staff('rev@staff.test', 'reviewer')::text, true);
select set_config('t.support', tests.create_staff('sup@staff.test', 'support')::text, true);

select tests.authenticate(pg_temp.id('asha'));
select throws_ok($$ select public.admin_match_run(current_setting('t.run')::uuid) $$, 'P0001',
  'not_allowed', 'members cannot see a run');
select throws_ok($$ select public.send_drop(current_setting('t.run')::uuid) $$, '42501', null,
  'or send it');
select tests.authenticate(current_setting('t.support')::uuid);
select throws_ok($$ select public.admin_approve_all(current_setting('t.run')::uuid) $$, 'P0001',
  'not_allowed', 'support staff cannot review pairs');

select tests.authenticate(current_setting('t.reviewer')::uuid);
select is(jsonb_array_length(public.admin_match_run(current_setting('t.run')::uuid) -> 'pairs'), 2,
  'the reviewer sees both pairs');
select is(public.admin_match_run(current_setting('t.run')::uuid) #>> '{pairs,0,score_ab}', '0.8200',
  'with their scores');
select throws_ok($$ select public.admin_pair_action(current_setting('t.de')::uuid, 'approve') $$,
  'P0001', 'note_required', 'a pair without notes cannot be approved');
select throws_ok(
  $$ select public.admin_pair_action(current_setting('t.de')::uuid, 'edit_note',
       note_for_a => 'Call 98765 43210') $$,
  'P0001', 'contains_contact_details', 'notes carry no phone numbers');
select throws_ok(
  $$ select public.admin_pair_action(current_setting('t.de')::uuid, 'edit_note',
       note_for_a => repeat('long ', 60)) $$,
  'P0001', 'too_long', 'or essays');
select lives_ok(
  $$ select public.admin_pair_action(current_setting('t.de')::uuid, 'edit_note',
       note_for_a => 'You both read on Sundays.', note_for_b => 'You both walk a lot.') $$,
  'a reviewer can write them');
select tests.as_postgres();
select ok((select reviewed_by is null from public.introductions
  where id = current_setting('t.de')::uuid), 'and writing a note is not a decision');
select tests.authenticate(current_setting('t.reviewer')::uuid);
select is(public.admin_approve_all(current_setting('t.run')::uuid, 0.80),
  '{"approved": 1, "skipped_no_note": 0}'::jsonb, 'bulk approval takes only the high scores');
select throws_ok(
  $$ select public.admin_pair_action(current_setting('t.de')::uuid, 'approve',
       note_for_a => 'Mail me at a@b.co') $$,
  'P0001', 'contains_contact_details', 'approving checks the note in the box too');
select is(public.admin_pair_action(current_setting('t.de')::uuid, 'approve',
  note_for_a => 'You both sing.') ->> 'status', 'approved', 'the other is approved by hand');
select tests.as_postgres();
select is((select note_for_a from public.introductions where id = current_setting('t.de')::uuid),
  'You both sing.', 'and approval keeps the edited note');
select tests.authenticate(current_setting('t.reviewer')::uuid);

select is(jsonb_array_length(public.admin_swap_candidates(current_setting('t.ab')::uuid,
  (select id from who where name = 'asha'))), 2, 'two others were scored for Asha');
select throws_ok(
  $$ select public.admin_pair_action(current_setting('t.ab')::uuid, 'swap',
       swap_with => (select id from who where name = 'divya'),
       keep_id => (select id from who where name = 'asha')) $$,
  'P0001', 'invalid_swap', 'only someone the run scored can be swapped in');
select throws_ok(
  $$ select public.admin_pair_action(current_setting('t.ab')::uuid, 'swap',
       swap_with => (select id from who where name = 'eshan'),
       keep_id => (select id from who where name = 'asha')) $$,
  'P0001', 'at_cap', 'a man gets one a week');
select is(public.admin_pair_action(current_setting('t.ab')::uuid, 'swap',
    swap_with => (select id from who where name = 'chetan'),
    keep_id => (select id from who where name = 'asha')) ->> 'status',
  'proposed', 'swapping proposes the new pair');
select tests.as_postgres();
select is(pg_temp.status_of('asha', 'bala'), 'cancelled', 'and cancels the old one');
select is((select count(*)::int from public.audit_log
           where action like 'pair_%' and action <> 'pair_changed'), 4,
  'every change is in the audit log');

---------------------------------------------------------------------------
-- Send
---------------------------------------------------------------------------
select is(public.hold_unreviewed_pairs(), 1, 'what nobody reviewed is held');
select is(pg_temp.status_of('asha', 'chetan'), 'held', 'the swapped-in pair was never approved');
select public.send_due_drops();
select is(pg_temp.status_of('divya', 'eshan'), 'sent', 'the approved pair goes out');
select is((select extract(epoch from expires_at - sent_at)::int / 3600
  from public.introductions where id = current_setting('t.de')::uuid), 48, 'for 48 hours');
select is(pg_temp.status_of('asha', 'chetan'), 'held', 'the held one does not');
select is((select count(*)::int from public.notifications where kind = 'weekly_drop'), 2,
  'both are told');
select is((select array_agg(user_id) from public.notifications where kind = 'no_strong_match'),
  array[pg_temp.id('bala')],
  'who had no pair is told so, and who had an unreviewed one is told nothing');
select ok((select last_intro_at is not null from public.profiles where id = pg_temp.id('divya')),
  'their wait is reset');
select is(public.send_drop(current_setting('t.run')::uuid) ->> 'members', '0',
  'sending twice sends nothing');
select is((select count(*)::int from public.notifications), 5,
  'and tells nobody again: three notices, and texts for the two whose phones take no push');

select tests.authenticate(current_setting('t.reviewer')::uuid);
select throws_ok($$ select public.admin_pair_action(current_setting('t.de')::uuid, 'hold') $$,
  'P0001', 'already_sent', 'a sent pair cannot be changed');
select tests.authenticate(pg_temp.id('divya'));
select is((select count(*)::int from public.introductions), 1, 'the member now sees it');
select tests.as_postgres();

---------------------------------------------------------------------------
-- Close: who answered and who ignored it
---------------------------------------------------------------------------
select is((public.cfg('count_ignored_intros') #>> '{}')::boolean, true,
  'ignoring counts now that members can answer');
select public.close_expired_intros();
select is(pg_temp.status_of('divya', 'eshan'), 'sent', 'nothing closes early');

insert into public.intro_responses (intro_id, user_id, kind, pass_reason)
values (current_setting('t.de')::uuid, pg_temp.id('divya'), 'pass', 'timing');
update public.introductions set expires_at = now() - interval '1 minute'
where id = current_setting('t.de')::uuid;
select public.close_expired_intros();
select is(pg_temp.status_of('divya', 'eshan'), 'expired', 'then it expires');
select results_eq(
  $$ select reliability, ignored_weeks from public.profiles where id = pg_temp.id('divya') $$,
  $$ values (1.000::numeric(4,3), 0::smallint) $$, 'answering keeps full standing');
select results_eq(
  $$ select reliability, ignored_weeks from public.profiles where id = pg_temp.id('eshan') $$,
  $$ values (0.900::numeric(4,3), 1::smallint) $$, 'ignoring costs a little');
select public.close_expired_intros();
select is((select ignored_weeks::int from public.profiles where id = pg_temp.id('eshan')), 1,
  'a week is only counted once');

-- A second ignored week pauses them.
update public.match_runs set week_start = week_start - 7
where id = current_setting('t.run')::uuid;
select set_config('t.run2', pg_temp.new_run()::text, true);
select set_config('t.ae', pg_temp.intro(current_setting('t.run2')::uuid, 'asha', 'eshan', 0.68,
  'approved')::text, true);
select public.send_drop(current_setting('t.run2')::uuid);
update public.introductions set expires_at = now() - interval '1 minute'
where id = current_setting('t.ae')::uuid;
select public.close_expired_intros();
select is((select onboarding_state::text from public.profiles where id = pg_temp.id('eshan')),
  'paused', 'two ignored weeks pause introductions');
select is((select count(*)::int from public.notifications where kind = 'paused_for_inactivity'
  and user_id = pg_temp.id('eshan')), 1, 'and say so');

-- Blocked between approval and send.
update public.match_runs set week_start = week_start - 14
where id = current_setting('t.run2')::uuid;
select set_config('t.run3', pg_temp.new_run()::text, true);
select set_config('t.db', pg_temp.intro(current_setting('t.run3')::uuid, 'divya', 'bala', 0.9,
  'approved')::text, true);
insert into public.blocks (blocker_id, blocked_id) values (pg_temp.id('bala'), pg_temp.id('divya'));
select is(public.send_drop(current_setting('t.run3')::uuid),
  '{"members": 0, "cancelled": 1}'::jsonb, 'a pair blocked after approval is dropped');

-- What was never sent can be proposed again, unless a reviewer held it.
select is(pg_temp.status_of('asha', 'chetan'), 'held', 'an unreviewed pair is still held');
select ok((select count(*) from public.matching_excluded_pairs('blr')
  where (a_id, b_id) = (least(pg_temp.id('asha'), pg_temp.id('chetan')),
                        greatest(pg_temp.id('asha'), pg_temp.id('chetan')))) = 1,
  'so it is excluded this week');
select is(public.cancel_stale_intros('blr', (now() at time zone 'Asia/Kolkata')::date + 7), 1,
  'and released for a later one');
select is(pg_temp.status_of('asha', 'chetan'), 'cancelled', 'by cancelling it');

---------------------------------------------------------------------------
-- A re-run in the same week
---------------------------------------------------------------------------
delete from public.introductions;
delete from public.match_runs;
update public.profiles set onboarding_state = 'active', paused_at = null, ignored_weeks = 0,
  reliability = 1 where id in (select id from who);
select set_config('t.week', pg_temp.new_run()::text, true);
select set_config('t.w1', pg_temp.intro(current_setting('t.week')::uuid, 'asha', 'bala', 0.9,
  'approved')::text, true);
insert into public.match_runs (city_code, kind, week_start, params, status)
values ('blr', 'manual', (now() at time zone 'Asia/Kolkata')::date, '{}', 'proposed');
select set_config('t.again', (select id::text from public.match_runs where kind = 'manual'), true);
select set_config('t.m1', pg_temp.intro(current_setting('t.again')::uuid, 'asha', 'chetan', 0.8,
  'approved')::text, true);
select is(public.run_load(current_setting('t.week')::uuid, pg_temp.id('asha')), 2,
  'the limit counts the whole week');
select is(public.week_load(pg_temp.id('asha'), (now() at time zone 'Asia/Kolkata')::date), 2,
  'and the engine sees the same');
select public.send_due_drops();
select is((select count(*)::int from public.introductions where status = 'sent'), 2,
  'the drop sends the re-run too');
update public.introductions set expires_at = now() - interval '1 minute'
where id = current_setting('t.w1')::uuid;
select public.close_expired_intros();
select is((select count(*)::int from public.match_runs where settled_at is not null), 0,
  'the week is not judged while part of it is open');
update public.introductions set expires_at = now() - interval '1 minute';
select public.close_expired_intros();
select is((select ignored_weeks::int from public.profiles where id = pg_temp.id('asha')), 1,
  'and ignoring two runs is one ignored week');
select is((select count(*)::int from public.match_runs where settled_at is not null), 2,
  'both runs are settled');

select lives_ok('select public.start_event_runs()', 'the event job runs with nothing to do');

select * from finish();
rollback;
