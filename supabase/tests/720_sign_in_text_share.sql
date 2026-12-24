-- Part of the day's sign-in texts is kept for numbers that have an account, and
-- staff hear well before a limit is reached.
begin;
select no_plan();

delete from public.sms_sends;
delete from public.ops_alerts where kind like 'sms%';

select is((select value #>> '{}' from public.app_config where key = 'sms_member_share_percent'),
  '30', 'three texts in ten are kept for members');
select is((select value #>> '{}' from public.app_config where key = 'sms_ip_hourly_cap'),
  '100', 'one address may ask for a hundred codes an hour');

select set_config('t.member', tests.create_member('+919100000081')::text, true);
-- Someone who has asked for a code and not yet typed it.
insert into auth.users (id, instance_id, aud, role, phone)
values ('00000000-0000-0000-0000-000000000082', '00000000-0000-0000-0000-000000000000',
        'authenticated', 'authenticated', '919100000082');

update public.app_config set value = '10' where key = 'sms_daily_cap';
update public.app_config set value = '1000' where key = 'sms_ip_hourly_cap';

create function pg_temp.reserve(p_user uuid default null, p_ip text default null)
returns text language sql as $$
  select coalesce(public.sms_reserve('msg91', p_ip, p_user) ->> 'refused', 'ok');
$$;
create function pg_temp.open_alerts() returns text language sql as $$
  select coalesce(string_agg(kind || ':' || severity, ' ' order by kind), '')
  from public.ops_alerts where kind like 'sms%' and resolved_at is null;
$$;
create function pg_temp.newcomers(p_n int) returns text language sql as $$
  select string_agg(pg_temp.reserve(), ' ') from generate_series(1, p_n);
$$;

select is(pg_temp.newcomers(3), 'ok ok ok', 'new numbers are served');
select is(pg_temp.open_alerts(), '', 'and below half of their part nothing is said');
select is(pg_temp.reserve('00000000-0000-0000-0000-000000000082'), 'ok', 'the fourth');
select is(pg_temp.open_alerts(), 'sms_cap_near:warn', 'half of their part is a warning');
select is(pg_temp.newcomers(3), 'ok ok ok', 'up to seven of the ten');
select is(pg_temp.reserve(), 'daily_cap', 'no eighth for a new number');
select is(pg_temp.reserve('00000000-0000-0000-0000-000000000082'), 'daily_cap',
  'nor for a number whose account was never confirmed');
select is(pg_temp.open_alerts(), 'sms_cap_near:warn sms_newcomers_full:p0',
  'someone is told at once');
select is((select string_agg(pg_temp.reserve(current_setting('t.member')::uuid), ' ')
           from generate_series(1, 3)), 'ok ok ok', 'a member can still sign in');
select is(pg_temp.reserve(current_setting('t.member')::uuid), 'daily_cap',
  'until the day''s limit itself');
select is(pg_temp.open_alerts(), 'sms_cap_near:warn sms_cap_reached:p0 sms_newcomers_full:p0',
  'which is told too');
select is((select count(*)::int from public.sms_sends where member), 3,
  'sends to members are marked');

-- Members' texts don't eat into what new numbers may use.
delete from public.sms_sends;
delete from public.ops_alerts where kind like 'sms%';
select is((select string_agg(pg_temp.reserve(current_setting('t.member')::uuid), ' ')
           from generate_series(1, 3)), 'ok ok ok', 'three members first');
select is(pg_temp.newcomers(8), 'ok ok ok ok ok ok ok daily_cap', 'new numbers still get seven');

-- One address.
delete from public.sms_sends;
delete from public.ops_alerts where kind like 'sms%';
update public.app_config set value = '1000' where key = 'sms_daily_cap';
update public.app_config set value = '4' where key = 'sms_ip_hourly_cap';
select is(pg_temp.reserve(null, 'hash-of-one-address'), 'ok', 'one text to an address');
select is(pg_temp.open_alerts(), '', 'says nothing');
select is(pg_temp.reserve(null, 'hash-of-one-address'), 'ok', 'the second of four');
select is(pg_temp.open_alerts(), 'sms_ip_near:warn', 'half of its hour is a warning');
select is((select string_agg(pg_temp.reserve(null, 'hash-of-one-address'), ' ')
           from generate_series(1, 3)), 'ok ok ip_limit', 'then the limit');
select is((select count(*)::int from public.ops_alerts where kind = 'sms_ip_near'), 1,
  'told once');
select ok((select text !~ 'hash-of' from public.ops_alerts where kind = 'sms_ip_near'),
  'without the address in the text');

select is(public.config_problem('sms_member_share_percent', '30'), null, 'a share is a setting');
select isnt(public.config_problem('sms_member_share_percent', '91'), null, 'but not nearly all');

select ok(has_function_privilege('service_role', 'public.sms_reserve(text,text,uuid)', 'execute'),
  'the hook may take a send');
select ok(not has_function_privilege(r, 'public.sms_reserve(text,text,uuid)', 'execute'),
  r || ' may not')
from unnest(array['anon', 'authenticated']) as r;

select * from finish();
rollback;
