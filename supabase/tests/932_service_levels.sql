-- Service levels: what the host reports, the alerts for falling short, and the
-- staff page.
begin;
select no_plan();

create function pg_temp.open_alerts() returns text language sql as $$
  select coalesce(string_agg(kind, ',' order by kind), '') from public.ops_alerts
  where resolved_at is null and kind in ('api_slow', 'api_errors', 'slow_queries')
$$;
create function pg_temp.report(p_at timestamptz, p_api int, p_quick int, p_errors int default 0,
  p_slow int default 0, p_healthy int default 5) returns void language sql as $$
  select public.report_service_sample(5, p_api * 2, p_errors, p_api, p_quick,
    case when p_api > 0 then 120 end, p_healthy, p_slow, p_at)
$$;

delete from public.service_samples;
select pg_temp.report(now() - interval '2 hours', 100, 10);
select is(pg_temp.open_alerts(), 'api_slow', 'slow answers are told');
select pg_temp.report(now() - interval '10 minutes', 60, 60);
select is(pg_temp.open_alerts(), '', 'over the last hour, not the one before; 60 quick ones clear it');
select pg_temp.report(now() - interval '5 minutes', 60, 45);
select is(pg_temp.open_alerts(), 'api_slow', '15 of 120 over 400 ms is more than 1 in 20');
select pg_temp.report(now() - interval '4 minutes', 0, 0, 4);
select is(pg_temp.open_alerts(), 'api_slow', 'four errors are not yet a pattern');
select pg_temp.report(now() - interval '3 minutes', 0, 0, 1, 2);
select is(pg_temp.open_alerts(), 'api_errors,api_slow,slow_queries',
  'five in 240 requests, and slow database requests');
select is((select severity from public.ops_alerts where kind = 'api_errors' and resolved_at is null),
  'warn', 'as warnings');
select pg_temp.report(now() + interval '2 hours', 200, 200);
select is(pg_temp.open_alerts(), '', 'a good hour clears them all');

select throws_ok($$ select public.report_service_sample(5, -1, 0, 0, 0, null, 5, 0) $$,
  '23514', null, 'counts cannot be negative');
select pg_temp.report(now() - interval '100 days', 1, 1);
select pg_temp.report(now() - interval '1 minute', 0, 0, 0, 0, 0);
select is((select count(*)::int from public.service_samples where at < now() - interval '90 days'),
  0, 'samples are kept 90 days');

delete from public.service_samples where at > now();
select set_config('t.analyst', tests.create_staff('sla@example.test', 'analyst')::text, true);
select tests.authenticate(current_setting('t.analyst')::uuid);
select set_config('t.levels', public.admin_service_levels()::text, true);
select tests.as_postgres();
-- 25 healthy minutes over the 2 hours and 5 minutes since the first report.
select ok((current_setting('t.levels')::jsonb #>> '{month,uptime}')::numeric between 0.19 and 0.21,
  'the minutes with no report, or a failed check, count as down');
select ok(jsonb_array_length(current_setting('t.levels')::jsonb -> 'days') >= 1, 'day by day');
select is(current_setting('t.levels')::jsonb #>> '{hour,slow_queries}', '2', 'and the last hour');
select tests.authenticate(tests.create_member('+919870000009', 'active'));
select throws_ok($$ select public.admin_service_levels() $$, 'P0001', 'not_allowed',
  'members cannot read them');
select tests.as_postgres();
select is(has_function_privilege('authenticated',
  'public.report_service_sample(int, int, int, int, int, int, int, int, timestamptz)',
  'execute'), false, 'only the server reports');

select * from finish();
rollback;
