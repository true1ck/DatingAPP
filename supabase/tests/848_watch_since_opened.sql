-- A city opened too late for a round raises no alarm about that round.
-- 2027-01-07 is a Thursday; the drop is at 20:00 and the cut-off at 19:30.
begin;
select no_plan();

-- A running install has alerts of its own; all of this is rolled back.
delete from public.ops_alerts;
delete from public.match_runs;
update public.app_config set value = '4' where key = 'drop_weekday';
update public.app_config set value = '"20:00"' where key = 'drop_time';
update public.cities set weekly_matching_open = false;
update public.cities set is_open = true, weekly_matching_open = true where code = 'blr';

select is((select weekly_matching_since from public.cities where code = 'blr'), now(),
  'switching introductions on is noted');
update public.cities set weekly_matching_since = '2027-01-07 20:09+05:30' where code = 'blr';
update public.cities set weekly_matching_open = true where code = 'blr';
select is((select weekly_matching_since from public.cities where code = 'blr'),
  '2027-01-07 20:09+05:30'::timestamptz, 'saving it again is not switching it on');

create function pg_temp.alerts() returns text language sql as $$
  select coalesce(string_agg(dedupe_key, ',' order by dedupe_key), '') from public.ops_alerts
$$;

select public.drop_watch('2027-01-07 20:10+05:30');
select is(pg_temp.alerts(), '', 'opened just after the drop: nothing was missed');

update public.cities set weekly_matching_since = '2027-01-07 19:35+05:30' where code = 'blr';
select public.drop_watch('2027-01-07 20:10+05:30');
select is(pg_temp.alerts(), '', 'nor when opened after the cut-off');

update public.cities set weekly_matching_since = '2027-01-07 12:00+05:30' where code = 'blr';
select public.drop_watch('2027-01-07 20:10+05:30');
select is(pg_temp.alerts(), 'drop_run_missing:blr:2027-01-07:late',
  'open in time with no run is told');
select matches((select text from public.ops_alerts), 'has not gone.*Run it now\.$',
  'and says the drop did not go, not that it is coming');

---------------------------------------------------------------------------
-- The weekly run is asked for by the hour
---------------------------------------------------------------------------
delete from public.ops_alerts;
update public.cities set weekly_matching_since = '2027-01-07 10:00+05:30' where code = 'blr';
select public.match_run_watch('2027-01-07 10:05+05:30');
select is(pg_temp.alerts(), '', 'a city just switched on has not had its turn');
select public.match_run_watch('2027-01-07 11:35+05:30');
select is(pg_temp.alerts(), 'match_run_missing:blr:2027-01-07', 'after it, a missing run is told');

select * from finish();
rollback;
