-- The drop happens on the day and at the time the settings say: the run, the
-- cut-off, the send, the watches and what members are told. A week that has had
-- its round gets no second one when the day is changed part way through it.
-- 2027-01-07 is a Thursday, 2027-01-09 a Saturday.
begin;
select no_plan();

-- A running install has alerts of its own; all of this is rolled back.
delete from public.ops_alerts;
update public.cities set is_open = true, weekly_matching_open = true,
  require_pair_review = true where code = 'blr';
delete from vault.secrets where name in ('project_url', 'cron_secret');
select vault.create_secret('http://engine.test.invalid', 'project_url');
select vault.create_secret('test-secret', 'cron_secret');

create temporary table who (name text primary key, id uuid) on commit drop;
grant select on who to authenticated;
insert into who
select n, tests.create_member('+9194500000' || lpad(i::text, 2, '0'), 'active', g::public.gender)
from (values ('asha', 1, 'woman'), ('bala', 2, 'man'), ('divya', 3, 'woman'),
             ('eshan', 4, 'man')) as v(n, i, g);
create function pg_temp.id(p_name text) returns uuid language sql as
  $$ select id from who where name = p_name $$;
grant execute on function pg_temp.id(text) to authenticated;

create function pg_temp.set_drop(p_day int, p_time text) returns void language sql as $$
  update public.app_config set value = to_jsonb(p_day) where key = 'drop_weekday';
  update public.app_config set value = to_jsonb(p_time) where key = 'drop_time';
$$;
create function pg_temp.run(p_week date, p_status text default 'proposed',
  p_kind text default 'weekly') returns uuid language sql as $$
  insert into public.match_runs (city_code, kind, week_start, params, status,
    started_at, finished_at)
  values ('blr', p_kind, p_week, '{}', p_status,
    ((p_week - 1) + time '18:00') at time zone 'Asia/Kolkata',
    ((p_week - 1) + time '18:05') at time zone 'Asia/Kolkata')
  returning id
$$;
create function pg_temp.intro(p_run uuid, p_one text, p_two text,
  p_status public.intro_status) returns uuid language sql as $$
  insert into public.introductions (run_id, city_code, a_id, b_id, status, final_score,
    note_for_a, note_for_b)
  values (p_run, 'blr', least(pg_temp.id(p_one), pg_temp.id(p_two)),
    greatest(pg_temp.id(p_one), pg_temp.id(p_two)), p_status, 0.8, 'n', 'n')
  returning id
$$;
create function pg_temp.status(p_id uuid) returns text language sql as
  $$ select status::text from public.introductions where id = p_id $$;
create function pg_temp.kicked(p_at timestamptz) returns int language sql as
  $$ select public.start_weekly_runs(p_at) $$;
create function pg_temp.alerts() returns text language sql as $$
  select coalesce(string_agg(dedupe_key, ',' order by dedupe_key), '') from public.ops_alerts
$$;
grant execute on function pg_temp.alerts() to authenticated;

---------------------------------------------------------------------------
-- A changed day and time
---------------------------------------------------------------------------
select is(public.weekly_drop_date('blr', '2027-01-06 12:00+05:30'), date '2027-01-07',
  'as the settings come: Thursday');
select pg_temp.set_drop(6, '10:00');
select is(public.weekly_drop_date('blr', '2027-01-06 12:00+05:30'), date '2027-01-09',
  'changed: Saturday');
select is(public.weekly_drop_date('blr', '2027-01-09 10:00+05:30'), date '2027-01-16',
  'at the time itself it is the week after');
select is(public.next_drop_at('2027-01-06 12:00+05:30'), '2027-01-09 10:00+05:30'::timestamptz,
  'members are told the same');

select is(
  (select string_agg(pg_temp.kicked(at::timestamptz)::text, ',' order by n)
   from unnest(array[
     '2027-01-06 23:00+05:30', '2027-01-08 12:59+05:30', '2027-01-08 13:00+05:30',
     '2027-01-09 09:29+05:30', '2027-01-09 09:30+05:30']) with ordinality as t(at, n)),
  '0,0,1,1,0', 'the run is due from 21 hours before until the cut-off');

select public.match_run_watch('2027-01-07 00:00+05:30');
select is(pg_temp.alerts(), '', 'nothing is missing on the old day');
select public.match_run_watch('2027-01-08 13:35+05:30');
select is(pg_temp.alerts(), 'match_run_missing:blr:2027-01-09', 'a run not made is told');
select matches((select text from public.ops_alerts), 'due Saturday 10 AM IST',
  'with the day and time it is due');
delete from public.ops_alerts;

select public.drop_watch('2027-01-07 19:05+05:30');
select is(pg_temp.alerts(), '', 'the drop watch ignores the old day');
select public.drop_watch('2027-01-09 09:05+05:30');
select is(pg_temp.alerts(), 'drop_run_missing:blr:2027-01-09', 'and watches the new one');
delete from public.ops_alerts;

select set_config('t.run', pg_temp.run('2027-01-09')::text, true);
select set_config('t.ab', pg_temp.intro(current_setting('t.run')::uuid, 'asha', 'bala',
  'approved')::text, true);
select set_config('t.de', pg_temp.intro(current_setting('t.run')::uuid, 'divya', 'eshan',
  'proposed')::text, true);
delete from public.ops_alerts;
select public.drop_watch('2027-01-09 09:05+05:30');
select matches((select text from public.ops_alerts where kind = 'drop_unreviewed'),
  'held Saturday 9:30 AM IST', 'the cut-off said is the one kept');
delete from public.ops_alerts;

select public.drop_clock('2027-01-07 20:00+05:30');
select is(pg_temp.status(current_setting('t.ab')::uuid), 'approved',
  'nothing goes on the old day');
select public.drop_clock('2027-01-09 09:29+05:30');
select is(pg_temp.status(current_setting('t.de')::uuid), 'proposed', 'nor is held too soon');
select public.drop_clock('2027-01-09 09:30+05:30');
select is(pg_temp.status(current_setting('t.de')::uuid), 'held', 'held at the cut-off');
select is(pg_temp.status(current_setting('t.ab')::uuid), 'approved', 'not yet sent');
select public.drop_watch('2027-01-09 10:10+05:30');
select is(pg_temp.alerts(), 'drop_not_sent:blr:2027-01-09', 'ten minutes late is told');
delete from public.ops_alerts;
select public.drop_clock('2027-01-09 10:00+05:30');
select is(pg_temp.status(current_setting('t.ab')::uuid), 'sent', 'sent at the new time');

---------------------------------------------------------------------------
-- A change part way through a week that has had its round
---------------------------------------------------------------------------
delete from public.introductions;
delete from public.match_runs;
select pg_temp.set_drop(4, '20:00');
select set_config('t.done', pg_temp.run('2027-01-07', 'sent')::text, true);
select pg_temp.set_drop(6, '10:00');
select is(public.weekly_drop_date('blr', '2027-01-07 21:00+05:30'), date '2027-01-16',
  'not again two days later');
select is(public.next_drop_at('2027-01-07 21:00+05:30'), '2027-01-09 10:00+05:30'::timestamptz,
  'someone with no city is told the plain next one');
-- Signed in, as get_week_intros asks on a member's behalf.
select set_config('request.jwt.claims',
  json_build_object('sub', pg_temp.id('asha'), 'role', 'authenticated')::text, true);
select is(public.next_drop_at('2027-01-07 21:00+05:30'), '2027-01-16 10:00+05:30'::timestamptz,
  'a member is told the round they will get');
select tests.as_postgres();
select is(pg_temp.kicked('2027-01-08 13:00+05:30'), 0, 'no second run is asked for');
select set_config('t.again', pg_temp.run('2027-01-09')::text, true);
select set_config('t.ab', pg_temp.intro(current_setting('t.again')::uuid, 'asha', 'bala',
  'approved')::text, true);
select public.drop_clock('2027-01-09 10:00+05:30');
select is(pg_temp.status(current_setting('t.ab')::uuid), 'approved',
  'and one made anyway is not sent by itself');
delete from public.introductions;
delete from public.match_runs where id = current_setting('t.again')::uuid;
select pg_temp.set_drop(1, '10:00');
select is(public.weekly_drop_date('blr', '2027-01-07 21:00+05:30'), date '2027-01-11',
  'Monday is the next week, four days on');
select pg_temp.set_drop(7, '10:00');
select is(public.weekly_drop_date('blr', '2027-01-07 21:00+05:30'), date '2027-01-17',
  'Sunday is still this week');

---------------------------------------------------------------------------
-- A round waiting to be sent moves with the setting
---------------------------------------------------------------------------
delete from public.match_runs;
select pg_temp.set_drop(4, '20:00');
select set_config('t.pending', pg_temp.run(
  public.weekly_drop_date('blr', now() + interval '30 minutes'))::text, true);
select set_config('t.old', pg_temp.run((now() at time zone 'Asia/Kolkata')::date - 21,
  'sent')::text, true);
select pg_temp.set_drop(
  (extract(isodow from now() at time zone 'Asia/Kolkata')::int + 1) % 7 + 1, '20:00');
select is((select week_start from public.match_runs where id = current_setting('t.pending')::uuid),
  (now() at time zone 'Asia/Kolkata')::date + 2, 'it moves to the new day');
select is((select week_start from public.match_runs where id = current_setting('t.old')::uuid),
  (now() at time zone 'Asia/Kolkata')::date - 21, 'one already sent stays');
select pg_temp.set_drop(extract(isodow from now() at time zone 'Asia/Kolkata')::int, '00:00');
select is((select week_start from public.match_runs where id = current_setting('t.pending')::uuid),
  (now() at time zone 'Asia/Kolkata')::date + 7,
  'a time already gone today sends nothing at once: it goes next week');

select is((select count(*)::int from cron.job where jobname in
  ('hold-unreviewed', 'send-drop', 'drop-watch-review', 'drop-watch-sent')), 0,
  'nothing is left on fixed Thursday times');

select * from finish();
rollback;
