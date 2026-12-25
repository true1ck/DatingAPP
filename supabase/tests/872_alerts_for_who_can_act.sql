-- Late identity calls have their own alert, for those who make calls; the drop
-- alert after the hour says it is overdue; settings are named in words.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

select set_config('t.w', tests.create_member('919800008721', 'phone_verified')::text, true);
insert into public.verifications (user_id, provider, provider_ref, status, step, created_at,
  selfie_at)
values (pg_temp.t('w'), 'manual', 't872', 'pending', 'call', now() - interval '30 hours',
  now() - interval '30 hours');
select public.health_watch();
select ok(exists (select 1 from public.ops_alerts where kind = 'calls_late'
  and resolved_at is null and text = 'Waiting over a day: 1 identity calls.'),
  'late calls are their own alert');
select ok(not exists (select 1 from public.ops_alerts where kind = 'review_late'
  and resolved_at is null), 'with nothing late for reviewers');
select is(public.alert_roles('calls_late', 'warn')::text, '{owner,safety}',
  'for those who make calls');
select is(public.alert_roles('review_late', 'warn')::text, '{owner,reviewer}',
  'and reviews for reviewers');
update public.verifications set status = 'passed' where user_id = pg_temp.t('w');
select public.health_watch();
select ok(not exists (select 1 from public.ops_alerts where kind = 'calls_late'
  and resolved_at is null), 'closed once the call is made');

---------------------------------------------------------------------------
-- The drop
---------------------------------------------------------------------------
delete from public.ops_alerts;
delete from public.match_runs;
update public.cities set weekly_matching_open = (code = 'blr');
-- Thursday 7 January 2027, drop at 20:00.
select public.drop_watch('2027-01-07 19:05+05:30');
select matches((select text from public.ops_alerts where resolved_at is null),
  '^No matching run for Bengaluru yet. The drop is due', 'before: it is due');
select public.drop_watch('2027-01-07 20:15+05:30');
select is((select count(*)::int from public.ops_alerts where resolved_at is null
  and kind = 'drop_run_missing'), 1, 'one notice at a time');
select matches((select text from public.ops_alerts where resolved_at is null),
  '^The Bengaluru drop was due Thursday 8 PM IST and has not gone', 'after: it is overdue');
select public.drop_watch('2027-01-07 20:25+05:30');
select is((select count(*)::int from public.ops_alerts where resolved_at is null), 1,
  'told once');

---------------------------------------------------------------------------
-- Settings in words
---------------------------------------------------------------------------
select public.raise_alert('sms_ip_near', 'warn', 't872-ip', 'Busy; raise sms_ip_hourly_cap.');
select public.raise_alert('sms_cap_near', 'warn', 't872-cap', 'Busy; raise sms_daily_cap.');
select is((select text from public.ops_alerts where dedupe_key = 't872-ip'),
  'Busy; raise the "SMS IP hourly cap" setting.', 'by the name the page gives it');
select is((select text from public.ops_alerts where dedupe_key = 't872-cap'),
  'Busy; raise the "SMS daily cap" setting.', 'both of them');

select * from finish();
rollback;
