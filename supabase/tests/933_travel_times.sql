-- Imported travel times: written by the server only, never over what the owner
-- typed, with the areas page told where they came from.
begin;
select no_plan();

create temp table ids (who text primary key, id uuid not null);
grant select on ids to authenticated;
insert into ids select 'ind', id from public.areas where city_code = 'blr' and name = 'Indiranagar';
insert into ids select 'kor', id from public.areas where city_code = 'blr' and name = 'Koramangala';
insert into ids select 'white', id from public.areas where city_code = 'blr' and name = 'Whitefield';
insert into ids select 'owner', tests.create_staff('travel-owner@example.test', 'owner');
insert into ids select 'support', tests.create_staff('travel-support@example.test', 'support');
create function pg_temp.id(p text) returns uuid language sql as $$
  select id from ids where who = p
$$;
grant execute on function pg_temp.id(text) to authenticated;
create function pg_temp.pair(a text, b text) returns text language sql as $$
  select minutes || ' ' || source from public.area_travel_minutes
  where from_area = pg_temp.id(a) and to_area = pg_temp.id(b)
$$;
grant execute on function pg_temp.pair(text, text) to authenticated;

select is(jsonb_array_length(public.travel_areas()), (select count(*)::int from public.areas),
  'every area is asked about');
select matches(pg_temp.pair('ind', 'kor'), 'estimate$', 'the seed''s times are estimates');

-- The owner types one.
select tests.authenticate(pg_temp.id('owner'));
select public.admin_travel_set(jsonb_build_array(jsonb_build_object(
  'from_area_id', pg_temp.id('ind'), 'to_area_id', pg_temp.id('kor'), 'minutes', 33,
  'both_ways', false)));
select is(pg_temp.pair('ind', 'kor'), '33 staff', 'a typed time is the owner''s');
select tests.as_postgres();

select is(public.save_travel_minutes('google', jsonb_build_array(
    jsonb_build_object('from', pg_temp.id('ind'), 'to', pg_temp.id('kor'), 'minutes', 50),
    jsonb_build_object('from', pg_temp.id('ind'), 'to', pg_temp.id('white'), 'minutes', 62),
    jsonb_build_object('from', pg_temp.id('ind'), 'to', pg_temp.id('ind'), 'minutes', 1),
    jsonb_build_object('from', gen_random_uuid(), 'to', pg_temp.id('kor'), 'minutes', 5))),
  1, 'an import writes what it can');
select is(pg_temp.pair('ind', 'white'), '62 google', 'the provider''s time');
select is(pg_temp.pair('ind', 'kor'), '33 staff', 'never over the owner''s');
select is(pg_temp.pair('ind', 'ind'), '10 estimate', 'nor within one area');
select is(has_function_privilege('authenticated', 'public.save_travel_minutes(text, jsonb)',
  'execute'), false, 'staff cannot write imports');

-- A failure is told; a later success closes it.
select public.record_travel_import('ola', 0, 0, 'ola maps answered 403');
select is((select count(*)::int from public.ops_alerts
           where kind = 'travel_times_failed' and resolved_at is null), 1, 'a failed import alerts');
select public.record_travel_import('google', 1, 0);
select is((select count(*)::int from public.ops_alerts
           where kind = 'travel_times_failed' and resolved_at is null), 0, 'and a good one clears it');

select tests.authenticate(pg_temp.id('owner'));
select is(public.admin_travel_status('blr') #>> '{last,source}', 'google', 'the last import');
select is(public.admin_travel_status('blr') #>> '{pairs,staff}', '1', 'typed pairs counted');
select is(public.admin_travel_status('blr') #>> '{pairs,google}', '1', 'imported pairs counted');
select tests.authenticate(pg_temp.id('support'));
select throws_ok($$ select public.admin_travel_status('blr') $$, 'P0001', 'not_allowed',
  'the owner''s page');
select tests.as_postgres();

select * from finish();
rollback;
