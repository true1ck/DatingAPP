-- While a report or a suspension holds one of the two back, the other is not
-- offered times with them nor asked to pick one.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
create function pg_temp.keep(p_name text, p_id uuid) returns void language sql as $$
  select set_config('t.' || p_name, p_id::text, true);
$$;
create function pg_temp.call(p_who text, p_sql text) returns jsonb language plpgsql as $$
declare v_result jsonb;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  execute p_sql into v_result;
  perform tests.as_postgres();
  return v_result;
end $$;
grant execute on function pg_temp.t(text) to authenticated;
create function pg_temp.member(p_who text, p_phone text, p_gender public.gender)
returns void language plpgsql as $$
begin
  perform pg_temp.keep(p_who, tests.create_member(p_phone, 'active', p_gender));
end $$;
create function pg_temp.options(p_who text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.get_date_options(%L)', pg_temp.t('d')));
$$;
create function pg_temp.card(p_who text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.get_date(%L)', pg_temp.t('d')));
$$;
create function pg_temp.told(p_who text, p_kind text) returns int language sql as $$
  select count(*)::int from public.notifications
  where user_id = pg_temp.t(p_who) and kind = p_kind and channel = 'push';
$$;

update public.cities set is_open = true where code = 'blr';
select pg_temp.member('nisha', '+919800091401', 'woman');
select pg_temp.member('farhan', '+919800091402', 'man');
with v as (
  insert into public.venues (name, city_code, area_id, address, location, first_date_menu)
  select 'Held Cafe', 'blr', a.id, '1 Late Road',
    extensions.st_setsrid(extensions.st_makepoint(77.64, 12.97), 4326)::extensions.geography,
    'Two coffees'
  from public.areas a where a.city_code = 'blr' and a.name = 'Indiranagar' returning id
)
select pg_temp.keep('venue', id) from v;
insert into public.venue_slots (venue_id, starts_at, capacity)
select pg_temp.t('venue'),
  ((now() at time zone 'Asia/Kolkata')::date + 2 + n + time '19:00') at time zone 'Asia/Kolkata', 4
from generate_series(0, 4) as n;
select pg_temp.keep('d', public.create_date(
  tests.create_intro(pg_temp.t('nisha'), pg_temp.t('farhan'), 'mutual')));
select is(jsonb_array_length(pg_temp.options('nisha') -> 'options'), 2, 'times to begin with');
select pg_temp.keep('s', (select offered_slot_ids[1] from public.dates where id = pg_temp.t('d')));
select pg_temp.call('nisha', format('select public.book_date(%L, %L)', pg_temp.t('d'), pg_temp.t('s')));

update public.profiles set suspended_at = now() where id = pg_temp.t('farhan');
delete from public.notifications;

select is(pg_temp.card('nisha') ->> 'step', 'no_slots_yet', 'nothing to confirm or pick');
select is(pg_temp.card('nisha') ->> 'on_hold', 'true', 'and the date says so');
select is(pg_temp.card('farhan') ->> 'step', 'no_slots_yet', 'for the one held back too');
select is(pg_temp.card('farhan') ->> 'on_hold', 'true', 'likewise');
select is(pg_temp.options('nisha') -> 'options', '[]'::jsonb, 'no times are offered');
select is(pg_temp.options('farhan') -> 'options', '[]'::jsonb, 'to either');

-- A hold running out asks nobody to pick again.
update public.dates set held_until = now() - interval '1 minute' where id = pg_temp.t('d');
select public.date_clock();
select is(pg_temp.told('nisha', 'booking_lapsed'), 0, 'not asked to pick another');
select is(pg_temp.card('nisha') ->> 'released', null, 'nor told which to replace');

-- A café taking a time back: she hears it is off, not that she should pick.
update public.dates set status = 'booked', slot_id = pg_temp.t('s'), confirmed_at = now()
where id = pg_temp.t('d');
delete from public.notifications;
select public.withdraw_slot(pg_temp.t('s'));
select is(pg_temp.told('nisha', 'date_changed'), 0, 'no "pick another"');
select is(pg_temp.told('nisha', 'date_cancelled'), 1, 'the time is off');
select ok(public.text_is_moot('pick_time', pg_temp.t('nisha'), '{}'), 'no text to pick either');

-- Once the hold is lifted the date can be arranged again.
update public.profiles set suspended_at = null where id = pg_temp.t('farhan');
select is(pg_temp.card('nisha') ->> 'on_hold', null, 'no longer on hold');
select is(pg_temp.card('nisha') ->> 'step', 'choose_slot', 'and times can be picked');

select * from finish();
rollback;
