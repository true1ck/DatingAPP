-- A code is checked by POST only, and the limit on wrong codes covers it.
begin;
select no_plan();

update public.cities set is_open = true where code = 'blr';
select set_config('t.host', tests.create_member('+919100000071', 'active', 'woman')::text, true);
select set_config('t.new', tests.create_member('+919100000072')::text, true);
select tests.authenticate(current_setting('t.host')::uuid);
select set_config('t.invite', public.create_invite() ->> 'code', true);
select tests.as_postgres();

-- How many wrong codes are on record for the address below.
create function pg_temp.counted() returns int language sql as $$
  select public.attempts_in_window(md5('ip:203.0.113.71')::uuid, 'code', 900)
$$;
select set_config('request.headers', '{"x-mila-client-ip":"203.0.113.71"}', true);

---------------------------------------------------------------------------
-- Only a POST is answered
---------------------------------------------------------------------------
create function pg_temp.asked_by(m text) returns setof text language plpgsql as $$
begin
  perform set_config('request.method', m, true);
  return next is(public.check_code(current_setting('t.invite')), public.check_code('NOPE2345'),
    m || ': a right code and a wrong one get the same answer');
  return next is(public.check_code('NOPE2345') ->> 'message', 'method_not_allowed',
    m || ' is refused');
  return next is(current_setting('response.status'), '405', m || ' says so in its status');
end $$;
select * from pg_temp.asked_by('GET');
select * from pg_temp.asked_by('HEAD');
select * from pg_temp.asked_by('PUT');
select is(pg_temp.counted(), 0, 'and there was nothing to count');

select set_config('request.method', 'POST', true);
select is(public.check_code('NOPE2345') ->> 'message', 'code_invalid', 'a POST is answered');
select is(public.check_code(current_setting('t.invite')) ->> 'kind', 'invite',
  'for a right code too');
select is(pg_temp.counted(), 1, 'and the wrong one is counted');

---------------------------------------------------------------------------
-- A cancelled event's code says what was cancelled
---------------------------------------------------------------------------
with p as (
  insert into public.partners (name, kind, city_code, contact_email)
  values ('Run Club', 'run_club', 'blr', 'run@codes.test') returning id)
select set_config('t.partner', id::text, true) from p;
with e as (
  insert into public.events (partner_id, city_code, title, starts_at, ends_at, capacity,
    approved_at, cancelled_at)
  values (current_setting('t.partner')::uuid, 'blr', 'Sunrise Run', now() + interval '1 day',
    now() + interval '2 days', 10, now(), now()) returning id)
select set_config('t.event', id::text, true) from e;
insert into public.partner_codes (code, partner_id, event_id, is_active)
values ('GONE1234', current_setting('t.partner')::uuid, current_setting('t.event')::uuid, false),
       ('OFFNOW12', current_setting('t.partner')::uuid, null, false);
select is(public.check_code('GONE1234') ->> 'message', 'code_expired',
  'the answer the app reads is unchanged');
select is(public.check_code('GONE1234') #>> '{cancelled_event,title}', 'Sunrise Run',
  'and it says what was cancelled');
select ok(not public.check_code('OFFNOW12') ? 'cancelled_event',
  'a code switched off for another reason says nothing more');

---------------------------------------------------------------------------
-- Redeeming is a write from its first step
---------------------------------------------------------------------------
create function pg_temp.read_only_redeem(p_code text) returns text language plpgsql as $$
begin
  begin
    set local transaction_read_only = on;
    raise exception 'answered %', public.redeem_code(p_code);
  exception when others then
    return sqlerrm;
  end;
end $$;
grant execute on function pg_temp.read_only_redeem(text) to authenticated;

select set_config('t.right', current_setting('t.invite'), true);
select set_config('request.method', 'GET', true);
select tests.authenticate(current_setting('t.new')::uuid);
select set_config('t.got_right', pg_temp.read_only_redeem(current_setting('t.right')), true);
select set_config('t.got_wrong', pg_temp.read_only_redeem('NOPE2345'), true);
select tests.as_postgres();
select is(current_setting('t.got_right'), current_setting('t.got_wrong'),
  'a read-only redeem says the same for a right code and a wrong one');
select matches(current_setting('t.got_right'), 'read-only transaction',
  'because it stops before looking');

select * from finish();
rollback;
