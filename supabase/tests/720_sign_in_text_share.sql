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

-- 'ok' a text goes out, 'held' counted with none to go, or why it was refused.
create function pg_temp.reserve(p_user uuid default null, p_ip text default null)
returns text language sql as $$
  select coalesce(x.r ->> 'refused', case when (x.r ->> 'send')::boolean then 'ok' else 'held' end)
  from (select public.sms_reserve('msg91', p_ip, p_user) as r) x;
$$;
create function pg_temp.open_alerts() returns text language sql as $$
  select coalesce(string_agg(kind || ':' || severity, ' ' order by kind), '')
  from public.ops_alerts where kind like 'sms%' and resolved_at is null;
$$;
create function pg_temp.newcomers(p_n int) returns text language sql as $$
  select string_agg(pg_temp.reserve(), ' ') from generate_series(1, p_n);
$$;
create function pg_temp.members(p_n int) returns text language sql as $$
  select string_agg(pg_temp.reserve(current_setting('t.member')::uuid), ' ')
  from generate_series(1, p_n);
$$;

select is(pg_temp.newcomers(3), 'ok ok ok', 'new numbers are served');
select is(pg_temp.open_alerts(), '', 'and below half of their part nothing is said');
select is(pg_temp.reserve('00000000-0000-0000-0000-000000000082'), 'ok', 'the fourth');
select is(pg_temp.open_alerts(), 'sms_cap_near:warn', 'half of their part is a warning');
select is(pg_temp.newcomers(3), 'ok ok ok', 'up to seven of the ten');
select is(pg_temp.reserve(), 'held', 'no eighth text for a new number');
select is(pg_temp.reserve('00000000-0000-0000-0000-000000000082'), 'held',
  'nor for a number whose account was never confirmed');
select is(pg_temp.open_alerts(), 'sms_cap_near:warn sms_newcomers_full:p0',
  'someone is told at once');
select is(pg_temp.members(3), 'ok ok ok', 'a member can still sign in');
select is(pg_temp.open_alerts(), 'sms_cap_near:warn sms_cap_reached:p0 sms_newcomers_full:p0',
  'and the day''s limit of texts is told too');
select is(pg_temp.members(1), 'ok', 'a member is still texted past it');
select is((select count(*)::int from public.sms_sends where member), 4,
  'requests of members are marked');
-- Eleven texts so far, of twice ten. A request with none to go adds nothing.
select is(pg_temp.newcomers(10), 'held held held held held held held held held held',
  'however often new numbers ask');
select is(pg_temp.members(9), 'ok ok ok ok ok ok ok ok ok', 'up to twenty texts');
select is(pg_temp.members(1) || ' ' || pg_temp.newcomers(1), 'daily_cap daily_cap',
  'then nobody may ask, whoever they are');

-- Members' requests count towards the new numbers' part, as theirs do: otherwise
-- whether that part had filled would say which number was a member's.
delete from public.sms_sends;
delete from public.ops_alerts where kind like 'sms%';
select is(pg_temp.members(3), 'ok ok ok', 'three members first');
select is(pg_temp.newcomers(5), 'ok ok ok ok held', 'new numbers get the rest of the seven');

-- One number: five an hour, thirty seconds apart, whoever's it is.
delete from public.sms_sends;
update public.app_config set value = '1000' where key = 'sms_daily_cap';
create function pg_temp.ask(p_number text, p_user uuid default null, p_silent boolean default false)
returns text language plpgsql as $$
declare v jsonb;
begin
  -- Half a minute has passed since the last.
  update public.sms_sends set created_at = created_at - interval '31 seconds';
  v := public.sms_reserve('msg91', null, p_user, p_number, p_silent);
  return coalesce(v ->> 'refused', case when (v ->> 'send')::boolean then 'ok' else 'held' end);
end $$;
select is((select string_agg(pg_temp.ask('number-a', current_setting('t.member')::uuid), ' ')
           from generate_series(1, 6)), 'ok ok ok ok ok number_limit', 'a member''s number');
select is((select string_agg(pg_temp.ask('number-b'), ' ') from generate_series(1, 6)),
  'ok ok ok ok ok number_limit', 'and any other');
select is((select string_agg(pg_temp.ask('number-c', null, true), ' ') from generate_series(1, 6)),
  'held held held held held number_limit', 'and one that is never texted');
select is(public.sms_reserve('msg91', null, null, 'number-d') ->> 'send', 'true', 'once');
select is(public.sms_reserve('msg91', null, null, 'number-d') ->> 'refused', 'too_soon',
  'and not again for thirty seconds');
update public.sms_sends set created_at = now() - interval '61 minutes';
select is(pg_temp.ask('number-a'), 'ok', 'an hour on, again');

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

select ok(has_function_privilege('service_role', 'public.sms_reserve(text,text,uuid,text,boolean)', 'execute'),
  'the hook may take a send');
select ok(not has_function_privilege(r, 'public.sms_reserve(text,text,uuid,text,boolean)', 'execute'),
  r || ' may not')
from unnest(array['anon', 'authenticated']) as r;

select * from finish();
rollback;
