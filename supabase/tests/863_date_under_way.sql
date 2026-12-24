-- While a date's check-in hours are on, the account of either of the two is not
-- erased: the other's check-ins and the link their friend follows go with the
-- date. Closing still happens at once.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
grant execute on function pg_temp.t(text) to authenticated;

-- A booked date between two members, p_offset from now.
create function pg_temp.pair(p_one text, p_two text, p_offset interval) returns void
language plpgsql as $$
declare v_date uuid;
begin
  v_date := tests.create_date(
    tests.create_intro(pg_temp.t(p_one), pg_temp.t(p_two), 'mutual'));
  perform set_config('t.' || p_two || '_date', v_date::text, true);
  update public.venue_slots set starts_at = now() + p_offset, booked = 1
  where id = (select slot_id from public.dates where id = v_date);
end $$;

-- Runs one call as a member.
create function pg_temp.as_member(p_who text, p_sql text) returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  begin
    execute p_sql into v_out;
  exception when sqlstate 'P0001' then
    get stacked diagnostics v_out = message_text;
  end;
  perform tests.as_postgres();
  return v_out;
end $$;

-- Closed as under age, and then what member-access does: true if erased at once.
create function pg_temp.close(p_who text) returns boolean language plpgsql as $$
begin
  insert into public.verifications (user_id, provider, provider_ref, status, dob,
    completed_at, step)
  values (pg_temp.t(p_who), 'manual', 't863-' || p_who, 'passed', date '1997-05-01', now(), 'done');
  perform pg_temp.as_member('safety', format(
    'select public.admin_close_underage(%L, ''Said on a call that she is 19'')',
    pg_temp.t(p_who)));
  return public.record_underage(pg_temp.t(p_who), 'hash-863-' || p_who);
end $$;

-- What the nightly run would take, an hour or more after closing.
create function pg_temp.due(p_who text) returns boolean language plpgsql as $$
begin
  update public.profiles set erasing_at = now() - interval '2 hours' where id = pg_temp.t(p_who);
  return public.claim_erasures(100) ? current_setting('t.' || p_who);
end $$;

delete from public.ops_alerts where kind = 'erasure_held';
update public.app_config set value = '"https://mila.example"' where key = 'site_url';
select set_config('t.safety', tests.create_staff('safety@t863.test', 'safety')::text, true);
select set_config('t.' || x.name, tests.create_member(x.phone, 'active', x.gender)::text, true)
from (values ('asha', '919800008631', 'woman'::public.gender), ('ravi', '919800008632', 'man'),
  ('meera', '919800008633', 'woman'), ('kiran', '919800008634', 'man'),
  ('nina', '919800008635', 'woman'), ('om', '919800008636', 'man')) as x(name, phone, gender);

---------------------------------------------------------------------------
-- A date under way
---------------------------------------------------------------------------
select pg_temp.pair('asha', 'ravi', interval '-30 minutes');
select set_config('t.token', split_part(pg_temp.as_member('ravi', format(
  'select public.create_share_link(%L) ->> ''url''', pg_temp.t('ravi_date'))), '/s/', 2), true);

select is(pg_temp.close('asha'), false, 'the erasure waits for the date');
select is((select onboarding_state::text from public.profiles where id = pg_temp.t('asha')),
  'deleted', 'the account is closed all the same');
select ok(not pg_temp.due('asha'), 'the nightly run leaves it');
select throws_ok(format('select public.erase_member(%L)', pg_temp.t('asha')), 'P0001', 'not_due',
  'and nothing else erases it');
select is((select count(*)::int from public.ops_alerts
    where kind = 'erasure_held' and resolved_at is null), 0,
  'with no safety case, staff are not asked to close one');
select is(public.get_shared_date(current_setting('t.token')) ->> 'venue_name', 'Test Cafe',
  'the link his friend follows still works');
select is(pg_temp.as_member('ravi', format(
    'select public.checkin(%L, ''all_good'') #>> ''{checkin,answer}''', pg_temp.t('ravi_date'))),
  'all_good', 'and he can check in');

-- Twelve hours after it started, the check-in hours are over.
update public.venue_slots set starts_at = now() - interval '13 hours'
where id = (select slot_id from public.dates where id = pg_temp.t('ravi_date'));
select ok(pg_temp.due('asha'), 'then it is erased');
select is(public.erase_member(pg_temp.t('asha')), true, 'as any account is');

---------------------------------------------------------------------------
-- About to start: called off, and he may be there already
---------------------------------------------------------------------------
select pg_temp.pair('meera', 'kiran', interval '40 minutes');
select is(pg_temp.close('meera'), false, 'the erasure waits');
select is((select status::text from public.dates where id = pg_temp.t('kiran_date')),
  'cancelled', 'the date is off all the same');
select ok(not pg_temp.due('meera'), 'and kept');
select is(pg_temp.as_member('kiran', format(
    'select public.checkin(%L, ''need_help'') #>> ''{checkin,answer}''', pg_temp.t('kiran_date'))),
  'need_help', 'so that he can still ask for help about it');
select ok(not pg_temp.due('meera'), 'still kept');
select is((select count(*)::int from public.ops_alerts
    where kind = 'erasure_held' and resolved_at is null), 1,
  'and as that is a safety case, staff are told');

---------------------------------------------------------------------------
-- Further off than the check-in hours: nothing to wait for
---------------------------------------------------------------------------
select pg_temp.pair('nina', 'om', interval '3 hours');
select is(pg_temp.close('nina'), true, 'a date to come holds nothing');

select ok(not has_function_privilege(r, f, 'execute'), r || ' may not call ' || f)
from unnest(array['anon', 'authenticated']) as r,
  unnest(array['public.date_under_way(uuid)', 'public.safety_case_open(uuid)']) as f;

select * from finish();
rollback;
