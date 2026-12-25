-- The monthly fairness check, and the alert for a weekly run that proposes nobody.
begin;
select no_plan();

create function pg_temp.open_alerts(p_kind text) returns text language sql as $$
  select coalesce(string_agg(dedupe_key, ', ' order by dedupe_key), '')
  from public.ops_alerts where resolved_at is null and kind = p_kind
$$;

-- A member of the pool, approved long ago unless said otherwise.
create function pg_temp.member(p_n int, p_gender public.gender, p_area text,
  p_joined_days int default 60, p_city text default 'blr') returns uuid
language plpgsql as $$
declare v_id uuid;
begin
  v_id := tests.create_member('+9199' || lpad(p_n::text, 8, '0'), 'active', p_gender, p_city);
  update public.profiles set
    area_id = (select id from public.areas where city_code = p_city and name = p_area),
    birth_date = (current_date - interval '27 years 3 months')::date,
    created_at = now() - make_interval(days => p_joined_days)
  where id = v_id;
  return v_id;
end $$;

create function pg_temp.introduce(p_one uuid, p_two uuid, p_sent_days int default 1)
returns void language sql as $$
  insert into public.introductions (city_code, a_id, b_id, status, sent_at, expires_at)
  values ('blr', least(p_one, p_two), greatest(p_one, p_two), 'expired',
          now() - make_interval(days => p_sent_days), now())
$$;

update public.cities set weekly_matching_open = false;
update public.cities set weekly_matching_open = true where code = 'blr';
update public.cities set weekly_matching_since = now() - interval '90 days' where code = 'blr';

create temp table ids (who text primary key, id uuid not null);
grant select on ids to authenticated;
-- 10 women, 8 of them introduced; 6 men, 1 of them introduced.
insert into ids select 'w' || n, pg_temp.member(n, 'woman', 'Indiranagar') from generate_series(1, 10) n;
insert into ids select 'm1', pg_temp.member(101, 'man', 'Indiranagar');
insert into ids select 'm' || n, pg_temp.member(100 + n, 'man', 'Koramangala') from generate_series(2, 6) n;
select pg_temp.introduce((select id from ids where who = 'w' || n), (select id from ids where who = 'm1'))
  from generate_series(1, 8) n;
-- An introduction from before the four weeks does not count.
select pg_temp.introduce((select id from ids where who = 'w9'), (select id from ids where who = 'm2'), 40);
-- Left out: approved too recently, paused, a test number, a city with matching off.
insert into ids select 'new', pg_temp.member(201, 'man', 'Koramangala', 10);
insert into ids select 'paused', pg_temp.member(202, 'man', 'Koramangala');
insert into ids select 'test', pg_temp.member(203, 'man', 'Koramangala');
update public.profiles set paused_at = now() where id = (select id from ids where who = 'paused');
update public.profiles set is_test = true where id = (select id from ids where who = 'test');
select pg_temp.member(204, 'man', 'Baner', 60, 'pnq');

create function pg_temp.report() returns jsonb language sql as $$
  select public.fairness_report('blr')
$$;
create function pg_temp.group_row(p_by text, p_group text) returns jsonb language sql as $$
  select g from jsonb_array_elements(pg_temp.report() -> 'groups') g
  where g ->> 'by' = p_by and g ->> 'group' = p_group
$$;

select is(pg_temp.report() ->> 'eligible', '16', 'only settled, real members of the pool count');
select is(pg_temp.report() ->> 'missed', '7', 'seven had no introduction in four weeks');
select is(pg_temp.group_row('gender', 'man') ->> 'missed', '5', 'five of them men');
select is((pg_temp.group_row('gender', 'man') ->> 'over')::boolean, true,
  'men are over 1.5 times the average');
select is((pg_temp.group_row('gender', 'woman') ->> 'over')::boolean, false, 'women are not');
select is((pg_temp.group_row('area', 'Koramangala') ->> 'over')::boolean, true,
  'and the area they live in is');
select is((pg_temp.group_row('area', 'Indiranagar') ->> 'over')::boolean, false,
  'the other area is not');
select is((pg_temp.group_row('age', '25 to 29') ->> 'over')::boolean, false,
  'a group at the average is not');

-- A group of four is too small to say anything about.
update public.profiles set area_id = (select id from public.areas where city_code = 'blr'
  and name = 'HSR Layout') where id in (select id from ids where who in ('m2', 'm3', 'm4', 'm5'));
select is((pg_temp.group_row('area', 'HSR Layout') ->> 'over')::boolean, false,
  'four people are too few to flag');
update public.profiles set area_id = (select id from public.areas where city_code = 'blr'
  and name = 'Koramangala') where id in (select id from ids where who in ('m2', 'm3', 'm4', 'm5'));

-- A city that opened lately is not judged yet.
update public.cities set weekly_matching_since = now() - interval '10 days' where code = 'blr';
select is(public.fairness_watch(), 0, 'matching younger than four weeks is not judged');
update public.cities set weekly_matching_since = now() - interval '90 days' where code = 'blr';

select is(public.fairness_watch(), 1, 'the month is checked');
select is(public.fairness_watch(), 0, 'once a month');
select is((select count(*)::int from public.fairness_checks), 1, 'and recorded');
select is((select count(*)::int from public.ops_alerts where kind = 'fairness_gap'
           and resolved_at is null), 1, 'staff are alerted');
select matches((select text from public.ops_alerts where kind = 'fairness_gap'),
  'Bengaluru.*men.*Koramangala', 'the alert names the groups, and no member');
select is((select array_to_string(public.alert_roles('fairness_gap', 'warn'), ',')),
  'owner,reviewer', 'for those who review the pairs');

-- Next month everyone has been introduced, and the alert closes.
select pg_temp.introduce((select id from ids where who = p.w), (select id from ids where who = p.m), -31)
from (values ('w1', 'm2'), ('w2', 'm5'), ('w3', 'm6'), ('w4', 'm3'), ('w5', 'm4'), ('w6', 'm5'),
             ('w7', 'm6'), ('w8', 'm2'), ('w9', 'm1'), ('w10', 'm4'),
             -- Settled by then, so counted.
             ('w1', 'new')) p(w, m);
select is(public.fairness_watch(now() + interval '32 days'), 1, 'the next month is checked');
select is(pg_temp.open_alerts('fairness_gap'), '', 'and last month''s alert is closed');

-- The staff page: any staff role, no member.
select set_config('t.analyst', tests.create_staff('fair-analyst@example.test', 'analyst')::text, true);
select tests.authenticate(current_setting('t.analyst')::uuid);
select is((select c ->> 'city_code' from jsonb_array_elements(public.admin_fairness()) c limit 1),
  'blr', 'staff read the report');
select is((select jsonb_array_length(c -> 'checks') from jsonb_array_elements(public.admin_fairness()) c
           where c ->> 'city_code' = 'blr'), 2, 'with the monthly checks');
select tests.authenticate((select id from ids where who = 'w1'));
select throws_ok($$ select public.admin_fairness() $$, 'P0001', 'not_allowed', 'members cannot');
select tests.as_postgres();

---------------------------------------------------------------------------
-- A weekly run that proposes nobody
---------------------------------------------------------------------------
create function pg_temp.run(p_kind text, p_pairs int, p_params jsonb default '{}',
  p_week date default '2030-01-10', p_city text default 'blr') returns uuid language plpgsql as $$
declare v_id uuid;
begin
  insert into public.match_runs (city_code, kind, week_start, status, params)
  values (p_city, p_kind, p_week, 'running', p_params) returning id into v_id;
  update public.match_runs set status = 'proposed', pairs_proposed = p_pairs, pool_size = 3
  where id = v_id;
  return v_id;
end $$;

select pg_temp.run('weekly', 0, '{"test": true}');
select is(pg_temp.open_alerts('match_run_empty'), '', 'a test run is not told');
select pg_temp.run('manual', 0);
select is(pg_temp.open_alerts('match_run_empty'), '', 'nor an extra run that finds nobody left');
select pg_temp.run('weekly', 0, '{}', '2030-01-10', 'pnq');
select is(pg_temp.open_alerts('match_run_empty'), '', 'nor a city with weekly matching off');

select pg_temp.run('weekly', 0, '{}', '2030-01-17');
select is(pg_temp.open_alerts('match_run_empty'), 'match_run_empty:blr:2030-01-17',
  'a weekly run that proposed nobody is told');
select matches((select text from public.ops_alerts where dedupe_key = 'match_run_empty:blr:2030-01-17'),
  'Bengaluru.*no pairs.*3 members', 'with the pool');
select is((select array_to_string(public.alert_roles('match_run_empty', 'warn'), ',')),
  'owner,reviewer', 'to those who review the pairs');
select pg_temp.run('manual', 2, '{}', '2030-01-17');
select is(pg_temp.open_alerts('match_run_empty'), '', 'a run that proposes pairs closes it');

select * from finish();
rollback;
