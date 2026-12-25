-- A time that falls through: each one turned down is named and texted to a
-- member without push, is not offered again, and the screens say which it was.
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
  update public.profiles set first_name = initcap(p_who) where id = pg_temp.t(p_who);
end $$;
create function pg_temp.card(p_who text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.get_date(%L)', pg_temp.t('d')));
$$;
create function pg_temp.options(p_who text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.get_date_options(%L)', pg_temp.t('d')));
$$;
create function pg_temp.offered() returns uuid[] language sql as $$
  select offered_slot_ids from public.dates where id = pg_temp.t('d');
$$;
create function pg_temp.pick(p_who text, p_slot uuid) returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.book_date(%L, %L)', pg_temp.t('d'), p_slot));
$$;
create function pg_temp.release(p_who text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.release_slot(%L)', pg_temp.t('d')));
$$;
create function pg_temp.when_is(p_slot uuid) returns text language sql as $$
  select public.format_day_when(starts_at) from public.venue_slots where id = p_slot;
$$;
create function pg_temp.texts(p_who text) returns int language sql as $$
  select count(*)::int from public.notifications
  where user_id = pg_temp.t(p_who) and channel = 'sms' and kind = 'date_changed';
$$;
create function pg_temp.last(p_who text) returns text language sql as $$
  select body from public.notifications
  where user_id = pg_temp.t(p_who) and channel = 'sms' and kind = 'date_changed'
  order by (sent_at is null) desc, scheduled_for desc limit 1;
$$;
create function pg_temp.sent(p_who text) returns void language sql as $$
  update public.notifications set sent_at = now()
  where user_id = pg_temp.t(p_who) and sent_at is null and channel = 'sms';
$$;
create function pg_temp.update_body(p_who text) returns text language sql as $$
  select title || ': ' || body from public.notifications
  where user_id = pg_temp.t(p_who) and kind = 'slot_released' and channel = 'push'
  order by split_part(payload ->> 'dedupe', ':', 2) = 'took_back' desc,
    nullif(split_part(payload ->> 'dedupe', ':', 2), 'took_back')::int desc limit 1;
$$;

update public.cities set is_open = true where code = 'blr';
select pg_temp.member(w, p, g::public.gender) from (values
  ('meera', '+919800091001', 'woman'), ('dev', '+919800091002', 'man'),
  ('nila', '+919800091003', 'woman'), ('om', '+919800091004', 'man')) as x(w, p, g);
with v as (
  insert into public.venues (name, city_code, area_id, address, location, first_date_menu)
  select 'Slow Cafe', 'blr', a.id, '1 Late Road',
    extensions.st_setsrid(extensions.st_makepoint(77.64, 12.97), 4326)::extensions.geography,
    'Two coffees'
  from public.areas a where a.city_code = 'blr' and a.name = 'Indiranagar' returning id
)
select pg_temp.keep('venue', id) from v;
-- Twelve times, a day apart from the day after tomorrow.
insert into public.venue_slots (venue_id, starts_at, capacity)
select pg_temp.t('venue'),
  ((now() at time zone 'Asia/Kolkata')::date + 2 + n / 3 + time '11:00' + (n % 3) * interval '4 hours')
    at time zone 'Asia/Kolkata', 4
from generate_series(0, 11) as n;

select pg_temp.keep('intro', tests.create_intro(pg_temp.t('meera'), pg_temp.t('dev'), 'mutual'));
select pg_temp.keep('d', public.create_date(pg_temp.t('intro')));
delete from public.notifications;

---------------------------------------------------------------------------
-- Turned down
---------------------------------------------------------------------------
select pg_temp.keep('s1', (pg_temp.offered())[1]);
select pg_temp.pick('dev', pg_temp.t('s1'));
select is(pg_temp.release('meera') ->> 'step', 'choose_slot', 'she says it does not work');
select is(pg_temp.texts('dev'), 1, 'he is texted');
select is(pg_temp.last('dev'),
  'Mila: your date on ' || pg_temp.when_is(pg_temp.t('s1'))
  || ' is off. Open Mila to pick a new time.', 'which time it was, with its date');
select is(pg_temp.update_body('dev'),
  'That time is off: Meera can''t make ' || pg_temp.when_is(pg_temp.t('s1'))
  || '. Pick another to keep your date.', 'and Updates says who and which');
select is(pg_temp.card('dev') #>> '{released,how}', 'declined', 'the date says it');
select is((pg_temp.card('dev') #>> '{released,starts_at}')::timestamptz,
  (select starts_at from public.venue_slots where id = pg_temp.t('s1')), 'which time');
select is(pg_temp.card('meera') ->> 'released', null, 'not to the one who turned it down');
select ok(not (pg_temp.t('s1') = any (pg_temp.offered())), 'it is not offered again');

-- He picks again and she turns that down too, within the hour.
select pg_temp.sent('dev');
select pg_temp.keep('s2', (pg_temp.offered())[1]);
select pg_temp.pick('dev', pg_temp.t('s2'));
select is(pg_temp.card('dev') ->> 'released', null, 'holding a time clears it');
select pg_temp.release('meera');
select is(pg_temp.texts('dev'), 2, 'every turned-down time is texted');
select alike(pg_temp.last('dev'), '%' || pg_temp.when_is(pg_temp.t('s2')) || ' is off.%',
  'the newer one');

-- One still waiting to go takes the newest time rather than adding a text.
select pg_temp.sent('dev');
select pg_temp.keep('s3', (pg_temp.offered())[1]);
select pg_temp.pick('dev', pg_temp.t('s3'));
select pg_temp.release('meera');
select is(pg_temp.texts('dev'), 3, 'a third');
select pg_temp.keep('s4', (pg_temp.offered())[1]);
select pg_temp.pick('dev', pg_temp.t('s4'));
select pg_temp.release('meera');
select is(pg_temp.texts('dev'), 3, 'one not yet sent covers the next');
select alike(pg_temp.last('dev'), '%' || pg_temp.when_is(pg_temp.t('s4')) || ' is off.%',
  'and says the newest time');

-- No time she turned down comes back: not by itself, not on asking.
select ok(not (pg_temp.offered() && array[pg_temp.t('s1'), pg_temp.t('s2'), pg_temp.t('s3'),
  pg_temp.t('s4')]), 'none of the four');
select pg_temp.call('dev', format('select public.request_new_times(%L)', pg_temp.t('d')));
select ok(not (pg_temp.offered() && array[pg_temp.t('s1'), pg_temp.t('s2'), pg_temp.t('s3'),
  pg_temp.t('s4')]), 'nor among other times');
select is(cardinality(public.pick_slots(pg_temp.t('intro'),
  array(select id from public.venue_slots where venue_id = pg_temp.t('venue')
        and id not in (pg_temp.t('s1'), pg_temp.t('s2'))))), 0,
  'not even when nothing else is left');

---------------------------------------------------------------------------
-- Taken back, or run out
---------------------------------------------------------------------------
select pg_temp.keep('s5', (pg_temp.offered())[1]);
select pg_temp.pick('dev', pg_temp.t('s5'));
select pg_temp.release('dev');
select is(pg_temp.card('meera') #>> '{released,how}', 'took_back', 'his own pick taken back');
select alike(pg_temp.update_body('meera'), '%: Dev took back %', 'is said as that');
select is((select pg_temp.t('s5') = any (declined_slot_ids) from public.dates
  where id = pg_temp.t('d')), false, 'and is not a refusal');

-- He holds a time and takes it back again and again, with each text gone before
-- the next: she hears of it once that day.
create function pg_temp.offs(p_who text) returns int language sql as $$
  select count(*)::int from public.notifications
  where user_id = pg_temp.t(p_who) and kind = 'slot_released' and channel = 'push';
$$;
create function pg_temp.take_back() returns void language plpgsql as $$
begin
  perform pg_temp.sent('meera');
  perform pg_temp.pick('dev', (pg_temp.offered())[1]);
  perform pg_temp.release('dev');
end $$;
select set_config('t.texts', pg_temp.texts('meera')::text, true);
select set_config('t.offs', pg_temp.offs('meera')::text, true);
select pg_temp.take_back() from generate_series(1, 4);
select is(pg_temp.texts('meera'), current_setting('t.texts')::int, 'no more texts');
select is(pg_temp.offs('meera'), current_setting('t.offs')::int, 'nor more notices');
select is(pg_temp.card('meera') #>> '{released,how}', 'took_back', 'the date still says it');
-- The next day it is news again.
update public.notifications set dedupe_key = replace(dedupe_key,
    ':took_back:' || (now() at time zone 'Asia/Kolkata')::date,
    ':took_back:' || (now() at time zone 'Asia/Kolkata')::date - 1)
where user_id = pg_temp.t('meera') and kind = 'slot_released';
select pg_temp.take_back();
select is(pg_temp.texts('meera'), current_setting('t.texts')::int + 1, 'once the next day');

select pg_temp.keep('s6', (pg_temp.offered())[1]);
select pg_temp.pick('dev', pg_temp.t('s6'));
update public.dates set held_until = now() - interval '1 minute' where id = pg_temp.t('d');
select public.date_clock();
select is(pg_temp.card('meera') #>> '{released,how}', 'lapsed', 'a hold that ran out');
select is(pg_temp.card('dev') #>> '{released,how}', 'lapsed', 'to both');
select is((select body from public.notifications where user_id = pg_temp.t('dev')
    and kind = 'booking_lapsed' and channel = 'push'),
  'The hold on ' || pg_temp.when_is(pg_temp.t('s6')) || ' ran out. Open Mila to see new times.',
  'named');

---------------------------------------------------------------------------
-- A time lost to one's own other date
---------------------------------------------------------------------------
select pg_temp.keep('other', tests.create_intro(pg_temp.t('dev'), pg_temp.t('nila'), 'mutual'));
select pg_temp.keep('s7', (pg_temp.offered())[1]);
insert into public.dates (intro_id, slot_id, offered_slot_ids, status, confirmed_at)
values (pg_temp.t('other'), pg_temp.t('s7'), array[pg_temp.t('s7')], 'booked', now());
select is((select o ->> 'available' || ' ' || coalesce(o ->> 'busy', 'free')
    from jsonb_array_elements(pg_temp.options('dev') -> 'options') o
    where o ->> 'slot_id' = pg_temp.t('s7')::text), 'false true', 'his other date is why');
select is((select o ->> 'available' || ' ' || coalesce(o ->> 'busy', 'free')
    from jsonb_array_elements(pg_temp.options('meera') -> 'options') o
    where o ->> 'slot_id' = pg_temp.t('s7')::text), 'false free', 'which she is not told');

---------------------------------------------------------------------------
-- Dates in texts
---------------------------------------------------------------------------
select is(public.text_when('2027-03-18 19:00+05:30', '2027-03-11 09:00+05:30'),
  'Thursday 18 Mar 7 PM', 'a day further off says which');
select is(public.text_when('2027-03-12 19:30+05:30', '2027-03-11 09:00+05:30'),
  'tomorrow 7:30 PM', 'tomorrow needs none');
select ok(length(public.format_day_when('2027-09-29 12:30+05:30')) <= 30,
  'the longest still fits a template');

select * from finish();
rollback;
