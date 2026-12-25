-- Cancelling late takes from reliability, two cancellations in 30 days pause
-- new introductions, and the member is told both before and after.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
create function pg_temp.keep(p_name text, p_id uuid) returns void language sql as $$
  select set_config('t.' || p_name, p_id::text, true);
$$;
grant execute on function pg_temp.t(text) to authenticated;
create function pg_temp.call(p_who text, p_sql text) returns jsonb language plpgsql as $$
declare v_result jsonb;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  execute p_sql into v_result;
  perform tests.as_postgres();
  return v_result;
end $$;
create function pg_temp.member(p_who text, p_phone text, p_gender public.gender)
returns void language sql as $$
  select pg_temp.keep(p_who, tests.create_member(p_phone, 'active', p_gender));
$$;
-- A date with an agreed time this far ahead.
create function pg_temp.booked(p_name text, p_one text, p_two text, p_in interval)
returns void language plpgsql as $$
declare
  v_intro uuid := tests.create_intro(pg_temp.t(p_one), pg_temp.t(p_two), 'mutual');
  v_slot uuid; v_date uuid;
begin
  insert into public.venue_slots (venue_id, starts_at, capacity)
  values (pg_temp.t('venue'), now() + p_in, 9) returning id into v_slot;
  insert into public.dates (intro_id, slot_id, offered_slot_ids, status, confirmed_at)
  values (v_intro, v_slot, array[v_slot], 'booked', now()) returning id into v_date;
  perform pg_temp.keep(p_name, v_date);
end $$;
create function pg_temp.cancel(p_who text, p_date text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format(
    'select public.cancel_date(%L, expected_refund => %L)', pg_temp.t(p_date), 'not_applicable'));
$$;
create function pg_temp.warning(p_who text, p_date text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.cancel_warning(%L)', pg_temp.t(p_date)));
$$;
create function pg_temp.standing(p_who text) returns jsonb language sql as $$
  select pg_temp.call(p_who, 'select public.get_standing()');
$$;
create function pg_temp.p(p_who text) returns public.profiles language sql as $$
  select * from public.profiles where id = pg_temp.t(p_who);
$$;
create function pg_temp.told(p_who text) returns text language sql as $$
  select string_agg(body, ' | ' order by body) from public.notifications
  where user_id = pg_temp.t(p_who) and kind = 'cancel_penalty';
$$;

update public.cities set weekly_matching_open = true where code = 'blr';
with v as (
  insert into public.venues (name, city_code, area_id, address)
  select 'Cancel Cafe', 'blr', id, '1 Road' from public.areas
  where city_code = 'blr' and name = 'Indiranagar' returning id)
select pg_temp.keep('venue', id) from v;

select pg_temp.member('ana', '+919100093001', 'woman');
select pg_temp.member('ben', '+919100093002', 'man');
select pg_temp.member('cal', '+919100093003', 'man');
select pg_temp.member('dev', '+919100093004', 'man');
select pg_temp.member('eli', '+919100093005', 'man');
select pg_temp.member('fay', '+919100093006', 'woman');

select pg_temp.booked('one', 'ana', 'ben', interval '3 days');
select pg_temp.booked('two', 'ana', 'cal', interval '3 days 1 hour');

select is(pg_temp.warning('ana', 'one'),
  '{"counts": true, "late": false, "pauses": false}'::jsonb,
  'a first cancellation days ahead costs nothing yet');
select pg_temp.cancel('ana', 'one');
select is((select (p).reliability from pg_temp.p('ana') p), 1.000::numeric,
  'and takes nothing off');
select ok((select (p).cooldown_until is null from pg_temp.p('ana') p), 'and pauses nothing');
select is(pg_temp.told('ana'), null, 'nothing to tell');
select ok(public.in_matching_pool(pg_temp.t('ana')), 'still in the pool');

select pg_temp.cancel('ana', 'one');
select is((select count(*)::int from public.date_cancellations where user_id = pg_temp.t('ana')), 1,
  'a repeat of the same cancellation is not counted again');

select is(pg_temp.warning('ana', 'two') ->> 'pauses', 'true',
  'the second is said to pause before it is made');
select pg_temp.cancel('ana', 'two');
select ok((select (p).cooldown_until between now() + interval '6 days 23 hours'
                                          and now() + interval '7 days 1 minute'
           from pg_temp.p('ana') p), 'two in 30 days pause introductions for a week');
select is((select (p).reliability from pg_temp.p('ana') p), 1.000::numeric,
  'neither was late');
select ok(pg_temp.told('ana') like 'That is two cancellations in 30 days, so new introductions are paused until %',
  'and the member is told until when');
select ok(not public.in_matching_pool(pg_temp.t('ana')), 'out of the pool meanwhile');
select is(pg_temp.standing('ana') -> 'pause' ->> 'reason', 'cancellations',
  'the app is told why');
select ok(pg_temp.call('ana', 'select public.get_week_intros()') ? 'paused_until',
  'and the week says until when');

-- Late: less than six hours ahead, the same line as the refund.
select pg_temp.booked('late', 'ben', 'fay', interval '5 hours 50 minutes');
select is(pg_temp.warning('ben', 'late'),
  '{"counts": true, "late": true, "pauses": false}'::jsonb, 'said before it is made');
select pg_temp.cancel('ben', 'late');
select is((select (p).reliability from pg_temp.p('ben') p), 0.850::numeric,
  'a late cancellation takes 0.15 off');
select ok((select (p).cooldown_until is null from pg_temp.p('ben') p), 'one alone pauses nothing');
select ok(pg_temp.told('ben') like 'You cancelled less than 6 hours ahead%',
  'and the member is told');
select is((select (p).reliability from pg_temp.p('fay') p), 1.000::numeric,
  'nothing for the one cancelled on');
select ok((select count(*) = 0 from public.date_cancellations where user_id = pg_temp.t('fay')),
  'and nothing counted against them');

-- Late and second at once, and the floor.
update public.profiles set reliability = 0.55 where id = pg_temp.t('cal');
insert into public.date_cancellations (user_id, date_id, late)
values (pg_temp.t('cal'), gen_random_uuid(), false);
select pg_temp.booked('both', 'cal', 'fay', interval '2 hours');
select pg_temp.cancel('cal', 'both');
select is((select (p).reliability from pg_temp.p('cal') p), 0.500::numeric, 'never below 0.5');
select ok(pg_temp.told('cal') like 'You cancelled less than 6 hours ahead%paused until%',
  'both are said');

-- What does not count.
insert into public.date_cancellations (user_id, date_id, late, cancelled_at)
values (pg_temp.t('dev'), gen_random_uuid(), false, now() - interval '31 days');
select pg_temp.booked('old', 'dev', 'fay', interval '2 days');
select pg_temp.cancel('dev', 'old');
select ok((select (p).cooldown_until is null from pg_temp.p('dev') p),
  'one older than 30 days is forgotten');

select pg_temp.booked('blocked', 'eli', 'fay', interval '1 hour');
select pg_temp.call('eli', format('select to_jsonb(public.block_user(%L))', pg_temp.t('fay')));
select is((select status::text from public.dates where id = pg_temp.t('blocked')), 'cancelled',
  'a block closes the date');
select ok((select count(*) = 0 from public.date_cancellations where user_id = pg_temp.t('eli')),
  'and costs nothing');

with i as (select tests.create_intro(pg_temp.t('eli'), pg_temp.t('ben'), 'mutual') as id),
d as (insert into public.dates (intro_id, offered_slot_ids, status)
      select id, '{}', 'pending_slot' from i returning id)
select pg_temp.keep('unconfirmed', id) from d;
select is(pg_temp.warning('eli', 'unconfirmed') ->> 'counts', 'false',
  'a time never agreed is not counted');
select pg_temp.cancel('eli', 'unconfirmed');
select ok((select count(*) = 0 from public.date_cancellations where user_id = pg_temp.t('eli')),
  'closing it costs nothing');

select throws_ok(format($$ select pg_temp.warning('dev', 'one') $$), 'P0001', 'not_found',
  'someone else''s date is not theirs to ask about');

-- A missed date says so, and staff can lift a pause.
update public.profiles set cooldown_until = now() + interval '14 days' where id = pg_temp.t('fay');
select is(pg_temp.standing('fay') -> 'pause' ->> 'reason', 'missed_date', 'a no-show pause');
select pg_temp.keep('safety', tests.create_staff('safety@cancel.test', 'safety'));
select tests.authenticate(pg_temp.t('safety'));
select public.admin_lift_penalty(pg_temp.t('ana'), 'A family emergency.');
select is(jsonb_array_length(public.admin_member_standing(pg_temp.t('ana')) -> 'cancellations'), 2,
  'staff see the cancellations');
select tests.as_postgres();
select ok(not pg_temp.standing('ana') ? 'pause', 'and the pause is gone once lifted');

select tests.authenticate(pg_temp.t('ana'));
select throws_ok($$ select * from public.date_cancellations $$, '42501', null,
  'members cannot read the table');
select tests.as_postgres();

select * from finish();
rollback;
