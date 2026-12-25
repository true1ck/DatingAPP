-- Asking for codes never tells a number with an account from one without, or a
-- blocked one: every order of requests is run against each, and everything the
-- one asking can see must be the same. Only requests with a text to go count
-- towards the day, so the one place it can differ is which request fills new
-- numbers' part of it: there the answers still match, but whether the asker's
-- own new number is texted may not.
begin;
select no_plan();

delete from public.sms_sends;
delete from public.ops_alerts where kind like 'sms%';
-- A small limit per address, so that a few requests reach it.
update public.app_config set value = '3' where key = 'sms_ip_hourly_cap';
update public.app_config set value = '1000' where key = 'sms_daily_cap';

select set_config('t.member', tests.create_member('+919100000901')::text, true);
select set_config('t.asker', tests.create_member('+919100000902')::text, true);

-- What is asked about the number in question, in each of its lives.
create function pg_temp.about_x(p_world text, p_ip text) returns jsonb language sql as $$
  select public.sms_reserve('msg91', p_ip,
    case when p_world in ('member', 'blocked member') then current_setting('t.member')::uuid end,
    'number-x',
    -- Blocked, or asked about on the website with no account to send to.
    p_world in ('blocked member', 'blocked', 'no account, none wanted'));
$$;

-- Runs the requests from nothing and undoes them. The result is all the asker
-- can tell: each refusal, whether a text reached their own numbers (unless
-- p_new_numbers says not to look at new ones), and what is left of every limit.
create function pg_temp.seen(p_world text, p_ops text[], p_new_numbers boolean default true)
returns text language plpgsql as $$
declare
  v_seen text := '';
  v_answer jsonb;
  v_op text;
  v_what text;
  v_ip text;
  n int := 0;
begin
  begin
    foreach v_op in array p_ops loop
      n := n + 1;
      v_what := split_part(v_op, '@', 1);
      v_ip := 'address-' || split_part(v_op, '@', 2);
      if v_what = 'wait' then
        update public.sms_sends set created_at = created_at - interval '31 seconds';
        continue;
      elsif v_what like 'had:%' then
        -- Earlier requests about the number, whoever it is.
        insert into public.sms_sends (provider, ip_hash, number_hash, created_at)
        select 'msg91', v_ip, 'number-x', now() - interval '10 minutes'
        from generate_series(1, split_part(v_what, ':', 2)::int);
        continue;
      end if;
      v_answer := case v_what
        when 'x' then pg_temp.about_x(p_world, v_ip)
        when 'own' then
          public.sms_reserve('msg91', v_ip, current_setting('t.asker')::uuid, 'number-own')
        else public.sms_reserve('msg91', v_ip, null, 'number-' || n)
      end;
      -- Whether the number in question was texted is for its owner alone.
      v_seen := v_seen || ' ' || coalesce(v_answer ->> 'refused',
        case when v_what = 'x' or (v_what = 'new' and not p_new_numbers) then 'sent'
             else v_answer ->> 'send' end);
    end loop;
    v_seen := v_seen || ' | ' || coalesce((
      select string_agg(concat_ws(':', s.number_hash, s.ip_hash), ','
                        order by s.number_hash, s.ip_hash)
      from public.sms_sends s), '');
    raise exception using errcode = 'P0002';
  exception when sqlstate 'P0002' then null;
  end;
  return v_seen;
end $$;

-- Every order of up to four, from a quiet start, with the number's five from
-- one address used, and with all but one of its fifteen.
create temporary table orders on commit drop as
with recursive o(ops) as (
  select array[]::text[]
  union all
  select o.ops || x from o, unnest(array['x@a', 'x@b', 'new@a', 'own@b', 'wait']) x
  where cardinality(o.ops) < 4
)
select cardinality(o.ops) as length, start.ops || o.ops as ops from o,
  (values (array[]::text[]),
          (array['had:5@a']),
          (array['had:5@c', 'had:5@d', 'had:4@e'])) as start(ops)
where cardinality(o.ops) >= 3;

create function pg_temp.run(p_length int, p_new_numbers boolean)
returns table (ops text[], member text, stranger text, website text, blocked text, banned text)
language sql as $$
  select ops, pg_temp.seen('member', ops, p_new_numbers),
    pg_temp.seen('no account', ops, p_new_numbers),
    pg_temp.seen('no account, none wanted', ops, p_new_numbers),
    pg_temp.seen('blocked', ops, p_new_numbers),
    pg_temp.seen('blocked member', ops, p_new_numbers)
  from orders where length = p_length;
$$;

create temporary table results on commit drop as select * from pg_temp.run(4, true);
select is((select count(*)::int from results), 1875, 'every order was tried');
select is_empty(
  $$select * from results
    where not (member = stranger and member = website and member = blocked
               and member = banned)
    limit 3$$,
  'no order of requests tells them apart');
-- The orders reach what they are meant to try.
select ok((select bool_or(member like '% ' || r || '%') from results),
  'some order ends in: ' || r)
from unnest(array['too_soon', 'number_limit', 'ip_limit', 'true']) r;

-- New numbers' part of the day used up before the first request: the same.
update public.app_config set value = '100' where key = 'sms_daily_cap';
update public.app_config set value = '99' where key = 'sms_member_share_percent';
insert into public.sms_sends (provider) values ('msg91');
create temporary table full_results on commit drop as select * from pg_temp.run(3, true);
select is_empty(
  $$select * from full_results
    where not (member = stranger and member = website and member = blocked
               and member = banned)
    limit 3$$,
  'nor once new numbers'' part is used');
select ok((select bool_or(member like '% false%') from full_results),
  'where new numbers are answered and not texted');

-- And filling in the middle of an order, every answer is still the same.
delete from public.sms_sends;
create temporary table filling on commit drop as select * from pg_temp.run(3, false);
select is_empty(
  $$select * from filling
    where not (member = stranger and member = website and member = blocked
               and member = banned)
    limit 3$$,
  'nor is any answer different while it fills');

---------------------------------------------------------------------------
-- A request with no text to go costs nobody anything
---------------------------------------------------------------------------
update public.app_config set value = '3' where key = 'sms_daily_cap';
update public.app_config set value = '50' where key = 'sms_member_share_percent';
delete from public.sms_sends;
delete from public.ops_alerts where kind like 'sms%';
-- Far more than the share (1) and the ceiling (6).
select is((select count(*)::int
    from (select public.sms_reserve('none', 'address-' || n, null, 'silent-' || n, true) as r
          from generate_series(1, 40) n) x where x.r ? 'id'), 40,
  'requests with no text are never refused for the day');
select is(public.sms_reserve('msg91', 'address-m', current_setting('t.member')::uuid, 'm')
  ->> 'send', 'true', 'a member is still texted');
delete from public.sms_sends where number_hash = 'm';
select is(public.sms_reserve('msg91', 'address-n', null, 'newcomer') ->> 'send', 'true',
  'and so is a new number');
select is((select count(*)::int from public.ops_alerts where kind like 'sms%'
    and kind <> 'sms_cap_near'), 0, 'with nothing for staff to deal with');
-- Texts do reach the ceiling, and then nobody may ask.
insert into public.sms_sends (provider) select 'msg91' from generate_series(1, 5);
select is(public.sms_reserve('msg91', 'address-m', current_setting('t.member')::uuid, 'm')
  ->> 'refused', 'daily_cap', 'at twice the day''s limit of texts nobody may ask');
select is(public.sms_reserve('none', 'address-n', null, 'other', true) ->> 'refused',
  'daily_cap', 'whoever they name');

---------------------------------------------------------------------------
-- Nobody else's requests use up a person's codes
---------------------------------------------------------------------------
update public.app_config set value = '1000' where key = 'sms_daily_cap';
update public.app_config set value = '100' where key = 'sms_ip_hourly_cap';
delete from public.sms_sends;
create function pg_temp.asks(p_ip text, p_silent boolean default true) returns text
language plpgsql as $$
declare v_answer jsonb;
begin
  -- Half a minute after the last.
  update public.sms_sends set created_at = created_at - interval '31 seconds';
  v_answer := public.sms_reserve('msg91', p_ip, null, 'target', p_silent);
  return coalesce(v_answer ->> 'refused', v_answer ->> 'send');
end $$;
select is((select string_agg(pg_temp.asks('stranger'), ' ') from generate_series(1, 6)),
  'false false false false false number_limit', 'one address has five an hour for a number');
select is(pg_temp.asks('owner', false), 'true', 'and the owner''s own code still goes');
select is((select string_agg(pg_temp.asks('second'), ' ') from generate_series(1, 5)),
  'false false false false false', 'a second address has five of its own');
select is((select string_agg(pg_temp.asks('third'), ' ') from generate_series(1, 5)),
  'false false false false number_limit', 'after fifteen an address that has asked gets no more');
-- So a few addresses can't keep the owner out.
select is(pg_temp.asks('at home', false) || ' ' || pg_temp.asks('at home', false),
  'true number_limit', 'one that has not asked about it gets one');
select is((select count(*)::int from generate_series(1, 14) n
    where pg_temp.asks('other-' || n) = 'false'), 14, 'up to thirty in the hour');
select is(pg_temp.asks('one more', false), 'number_limit', 'and then nobody');

-- The number in question gets its text exactly when it should.
update public.app_config set value = '3' where key = 'sms_daily_cap';
delete from public.sms_sends;
select is(pg_temp.about_x('member', 'address-a') ->> 'send', 'true', 'a member is texted');
delete from public.sms_sends;
select is(pg_temp.about_x('blocked member', 'address-a') ->> 'send', 'false',
  'not if the number is blocked');
delete from public.sms_sends;
insert into public.sms_sends (provider, held) select 'msg91', false from generate_series(1, 2);
select is(pg_temp.about_x('member', 'address-a') ->> 'send', 'true',
  'a member still is once new numbers'' part is used');
delete from public.sms_sends where number_hash is not null;
delete from public.ops_alerts where kind like 'sms%';
select is(pg_temp.about_x('no account', 'address-a') ->> 'send', 'false',
  'a number without an account is not, and is answered all the same');
select is((select severity from public.ops_alerts
           where kind = 'sms_newcomers_full' and resolved_at is null), 'p0', 'staff are told');

-- A request with nothing to send says nothing about the vendor's health.
delete from public.sms_sends;
delete from public.ops_alerts;
insert into public.sms_sends (provider, ok) select 'msg91', false from generate_series(1, 5);
insert into public.sms_sends (provider, held) select 'msg91', true from generate_series(1, 50);
select ok(public.health_watch() -> 'raised' ? 'otp_failures',
  'failing sends are seen among requests that sent nothing');

-- A sign-up nobody finished isn't kept, nor the number with it.
insert into auth.users (id, instance_id, aud, role, phone, created_at)
select ('00000000-0000-4000-8000-00000000090' || n)::uuid,
  '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
  '91910000091' || n, now() - make_interval(hours => h)
from (values (1, 25), (2, 23)) as x(n, h);
update auth.users set created_at = now() - interval '2 days'
where id = current_setting('t.member')::uuid;
do $$ begin
  execute (select command from cron.job where jobname = 'purge-unfinished-sign-ups');
end $$;
select is((select string_agg(ltrim(phone, '+'), ' ' order by ltrim(phone, '+')) from auth.users
    where phone like '91910000091%' or id = current_setting('t.member')::uuid),
  '919100000901 919100000912',
  'the day-old one is gone; a newer one and a finished one stay');

select * from finish();
rollback;
