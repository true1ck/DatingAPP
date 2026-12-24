-- A matching run that fails, is stopped part way or never starts reaches staff
-- the same day.
begin;
select no_plan();

-- Alerts still open, as "kind key".
create function pg_temp.open_alerts() returns text language sql as $$
  select coalesce(string_agg(kind || ' ' || dedupe_key, ', ' order by dedupe_key), '')
  from public.ops_alerts where resolved_at is null and kind like 'match\_run%'
$$;

create function pg_temp.run(p_kind text, p_status text, p_params jsonb default '{}',
  p_week date default '2030-01-10', p_started timestamptz default now())
returns uuid language sql as $$
  insert into public.match_runs (city_code, kind, week_start, status, params, started_at)
  values ('blr', p_kind, p_week, p_status, p_params, p_started) returning id
$$;

update public.cities set weekly_matching_open = false;

---------------------------------------------------------------------------
-- A run whose engine is gone
---------------------------------------------------------------------------
select set_config('t.run', pg_temp.run('weekly', 'running')::text, true);
-- What the engine holds for as long as its connection lives.
select pg_advisory_lock(hashtext('mila-run-alive'), hashtext(current_setting('t.run')));

select is(public.match_run_watch(now()), 0,
  'a run somebody is working on is left alone');
select is((select status from public.match_runs where id = current_setting('t.run')::uuid),
  'running', 'and still says running');
select is(pg_temp.open_alerts(), '', 'with nothing to tell');

select is(public.match_run_watch(now() + interval '2 hours'), 0, 'an hour later it is not stopped');
select is(pg_temp.open_alerts(), 'match_run_slow match_run_slow:' || current_setting('t.run'),
  'but staff hear that it is taking long');

select pg_advisory_unlock(hashtext('mila-run-alive'), hashtext(current_setting('t.run')));
select is(public.match_run_watch(now()), 1,
  'with its lock gone the run is over');
select results_eq(
  $$ select status, error, finished_at is not null from public.match_runs
     where id = current_setting('t.run')::uuid $$,
  $$ values ('failed'::text, 'stopped before it finished'::text, true) $$,
  'and marked as failed');
select is(pg_temp.open_alerts(), 'match_run_failed match_run_failed:blr:weekly:2030-01-10',
  'staff are told, and the slow warning is closed');
select is(public.match_run_watch(now()), 0, 'once');

---------------------------------------------------------------------------
-- Failures the engine reports, and the retry that works
---------------------------------------------------------------------------
select pg_temp.run('weekly', 'failed');
select is((select count(*)::int from public.ops_alerts
           where kind = 'match_run_failed' and resolved_at is null), 1,
  'a week that fails again is one alert');

select set_config('t.retry', pg_temp.run('weekly', 'running')::text, true);
update public.match_runs set status = 'proposed' where id = current_setting('t.retry')::uuid;
select is(pg_temp.open_alerts(), '', 'the run that succeeds closes it');

select pg_temp.run('manual', 'failed', '{"test": true}');
select is(pg_temp.open_alerts(), '', 'a test run is not an alarm');

select pg_temp.run('event', 'failed', '{"event_id": "e1", "test": false}', null);
select pg_temp.run('event', 'failed', '{"event_id": "e2", "test": false}', null);
select is(pg_temp.open_alerts(),
  'match_run_failed match_run_failed:event:e1, match_run_failed match_run_failed:event:e2',
  'each event is told on its own');
select pg_temp.run('event', 'approved', '{"event_id": "e1"}', null);
select is(pg_temp.open_alerts(), 'match_run_failed match_run_failed:event:e2',
  'and closed on its own');
select ok((select text !~* 'e2|@' and text ~ 'Bengaluru' from public.ops_alerts
           where dedupe_key = 'match_run_failed:event:e2'),
  'the alert names the city and nothing else');
update public.ops_alerts set resolved_at = now() where resolved_at is null;

---------------------------------------------------------------------------
-- A weekly run that never began
---------------------------------------------------------------------------
delete from public.match_runs;
update public.cities set weekly_matching_open = true where code = 'blr';

select public.match_run_watch('2030-01-09 23:10+05:30');
select is(pg_temp.open_alerts(), '', 'the engine has half an hour to begin');
select public.match_run_watch('2030-01-09 23:35+05:30');
select is(pg_temp.open_alerts(), 'match_run_missing match_run_missing:blr:2030-01-10',
  'then staff are told, on Wednesday night');
select public.match_run_watch('2030-01-10 09:00+05:30');
select is((select count(*)::int from public.ops_alerts
           where kind = 'match_run_missing' and resolved_at is null), 1, 'once');
select pg_temp.run('weekly', 'running');
select is(pg_temp.open_alerts(), '', 'a run that begins closes it');

delete from public.match_runs;
select public.match_run_watch('2030-01-10 19:45+05:30');
select public.match_run_watch('2030-01-11 09:00+05:30');
select is(pg_temp.open_alerts(), '', 'after the drop''s hold it is the drop watch''s business');

---------------------------------------------------------------------------
-- Who may run it, and when it runs
---------------------------------------------------------------------------
select ok(not has_function_privilege(r, 'public.match_run_watch(timestamptz)', 'execute'),
  r || ' cannot run the watch')
from unnest(array['anon', 'authenticated']) as r;
select is((select schedule from cron.job where jobname = 'match-run-watch'), '*/5 * * * *',
  'the watch runs every five minutes');

select * from finish();
rollback;
