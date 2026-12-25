-- WP3: cafés, offering, holding, confirming, paying, cancelling, the clock and
-- the owner's café screens.
begin;
select no_plan();
-- An installed server has its own address set; all of this is rolled back.
update public.app_config set value = 'null' where key = 'api_url';

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
create function pg_temp.area(p_name text) returns uuid language sql as $$
  select id from public.areas where city_code = 'blr' and name = p_name;
$$;

create function pg_temp.member(p_phone text, p_name text, p_gender public.gender)
returns uuid language plpgsql as $$
declare v_id uuid := tests.create_member(p_phone, 'active', p_gender);
begin
  update public.profiles set first_name = p_name, area_id = pg_temp.area('Indiranagar'),
    interested_in = array[case p_gender when 'woman' then 'man' else 'woman' end]::public.gender[]
  where id = v_id;
  return v_id;
end $$;

create function pg_temp.venue(p_name text, p_area text, p_test boolean default false)
returns uuid language sql as $$
  insert into public.venues (name, city_code, area_id, address, is_test, location,
    first_date_menu)
  values (p_name, 'blr', pg_temp.area(p_area), '1 ' || p_name || ' Road', p_test,
    extensions.st_setsrid(extensions.st_makepoint(77.64, 12.97), 4326)::extensions.geography,
    'Two coffees and a slice')
  returning id;
$$;

-- A clock time in India, some days from today.
create function pg_temp.at(p_days int, p_time time) returns timestamptz language sql as $$
  select ((now() at time zone 'Asia/Kolkata')::date + p_days + p_time)
         at time zone 'Asia/Kolkata';
$$;

create function pg_temp.slot(p_venue uuid, p_at timestamptz, p_capacity int default 1)
returns uuid language sql as $$
  insert into public.venue_slots (venue_id, starts_at, capacity)
  values (p_venue, p_at, p_capacity) returning id;
$$;

-- A mutual yes: the introduction and its date.
create function pg_temp.match(p_one uuid, p_two uuid) returns uuid language plpgsql as $$
declare v_intro uuid := tests.create_intro(p_one, p_two, 'mutual');
begin
  update public.introductions set mutual_at = now() where id = v_intro;
  return public.create_date(v_intro);
end $$;

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

-- Run one call as a member and come back.
create function pg_temp.call(p_user uuid, p_sql text) returns jsonb language plpgsql as $$
declare v_result jsonb;
begin
  perform tests.authenticate(p_user);
  execute p_sql into v_result;
  perform tests.as_postgres();
  return v_result;
end $$;

create function pg_temp.card(p_user uuid, p_date uuid) returns jsonb language sql as $$
  select pg_temp.call(p_user, format('select public.get_date(%L)', p_date));
$$;

create function pg_temp.book(p_user uuid, p_date uuid, p_slot uuid) returns jsonb
language sql as $$
  select pg_temp.call(p_user, format('select public.book_date(%L, %L)', p_date, p_slot));
$$;

-- throws_ok as a member.
create function pg_temp.refused(p_user uuid, p_sql text, p_code text, p_what text)
returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(p_user);
  v_out := throws_ok(p_sql, 'P0001', p_code, p_what);
  perform tests.as_postgres();
  return v_out;
end $$;

create function pg_temp.booked(p_slot uuid) returns int language sql as $$
  select booked::int from public.venue_slots where id = p_slot;
$$;

create function pg_temp.told(p_user uuid, p_kind text) returns int language sql as $$
  select count(*)::int from public.notifications where user_id = p_user and kind = p_kind;
$$;

create function pg_temp.reset() returns void language plpgsql as $$
begin
  delete from public.refunds where true;
  delete from public.payments where true;
  delete from public.dates where true;
  delete from public.introductions where true;
  delete from public.venue_slots where true;
  delete from public.notifications where true;
  delete from public.ops_alerts where true;
end $$;

-- The owner's screens are tested while acting as a client, which may use these.
grant execute on function pg_temp.area(text), pg_temp.t(text), pg_temp.at(int, time)
  to authenticated;

update public.cities set is_open = true where code = 'blr';
update public.app_config set value = 'false' where key = 'payments_enabled';

select set_config('t.asha', pg_temp.member('+919800000101', 'Asha', 'woman')::text, true);
select set_config('t.ravi', pg_temp.member('+919800000102', 'Ravi', 'man')::text, true);
select set_config('t.meera', pg_temp.member('+919800000103', 'Meera', 'woman')::text, true);
select set_config('t.kiran', pg_temp.member('+919800000104', 'Kiran', 'man')::text, true);
select set_config('t.outsider', pg_temp.member('+919800000105', 'Omar', 'man')::text, true);
select set_config('t.test_a', pg_temp.member('+910000000101', 'Tara', 'woman')::text, true);
select set_config('t.test_b', pg_temp.member('+910000000102', 'Tej', 'man')::text, true);
select set_config('t.owner', tests.create_staff('own100@example.com', 'owner')::text, true);
select set_config('t.reviewer', tests.create_staff('rev100@example.com', 'reviewer')::text, true);

---------------------------------------------------------------------------
-- No times yet, then times
---------------------------------------------------------------------------
select set_config('t.d', pg_temp.match(pg_temp.t('asha'), pg_temp.t('ravi'))::text, true);
select is((select offered_slot_ids from public.dates where id = pg_temp.t('d')), '{}'::uuid[],
  'with no café times, nothing is offered');
select ok((select no_slots_since is not null and book_by = now() + interval '72 hours'
                  and mutual_at = now() from public.dates where id = pg_temp.t('d')),
  'the booking window starts at the mutual yes');
select is(pg_temp.card(pg_temp.t('asha'), pg_temp.t('d')) ->> 'step', 'no_slots_yet',
  'the card says times are being arranged');

select set_config('t.near', pg_temp.venue('Near Cafe', 'Indiranagar')::text, true);
select set_config('t.far', pg_temp.venue('Far Cafe', 'Whitefield')::text, true);
select set_config('t.fake', pg_temp.venue('Test Cafe', 'Indiranagar', true)::text, true);
-- A morning and an evening every day at both, and at the test café.
select pg_temp.slot(v, pg_temp.at(d, t), 4)
from unnest(array[pg_temp.t('near'), pg_temp.t('far'), pg_temp.t('fake')]) as v,
     generate_series(1, 7) as d,
     unnest(array[time '11:00', time '19:00']) as t;

select public.date_clock();
select is((select cardinality(offered_slot_ids) from public.dates where id = pg_temp.t('d')), 2,
  'the clock offers two once cafés have times');
select is((select array[count(*) filter (where o.part = 'weekend'),
                        count(*) filter (where o.part = 'weekday'),
                        count(distinct o.venue_id)]::int[]
  from public.dates d, unnest(d.offered_slot_ids) as x(id),
  lateral (select s.venue_id,
      case when extract(isodow from s.starts_at at time zone 'Asia/Kolkata') in (6, 7)
             and (s.starts_at at time zone 'Asia/Kolkata')::time = '11:00' then 'weekend'
           when extract(isodow from s.starts_at at time zone 'Asia/Kolkata') <= 5
             and (s.starts_at at time zone 'Asia/Kolkata')::time = '19:00' then 'weekday'
      end as part from public.venue_slots s where s.id = x.id) o
  where d.id = pg_temp.t('d')), array[1, 1, 2],
  'one weekend daytime, one weekday evening, at two cafés');
select ok((select bool_and(s.starts_at between now() + interval '24 hours'
                                           and now() + interval '7 days' and not v.is_test)
  from public.dates d join public.venue_slots s on s.id = any (d.offered_slot_ids)
  join public.venues v on v.id = s.venue_id where d.id = pg_temp.t('d')),
  'a day to a week ahead, never a test café');
select is(pg_temp.told(pg_temp.t('asha'), 'slots_ready') + pg_temp.told(pg_temp.t('ravi'),
  'slots_ready'), 2, 'both hear that times are ready');
select public.date_clock();
select is(pg_temp.told(pg_temp.t('asha'), 'slots_ready'), 1, 'once');

select set_config('t.dt', pg_temp.match(pg_temp.t('test_a'), pg_temp.t('test_b'))::text, true);
select ok((select cardinality(d.offered_slot_ids) = 2 and bool_and(v.is_test)
  from public.dates d join public.venue_slots s on s.id = any (d.offered_slot_ids)
  join public.venues v on v.id = s.venue_id where d.id = pg_temp.t('dt')
  group by d.offered_slot_ids), 'test members are offered test cafés only');
select throws_ok(format('update public.dates set offered_slot_ids = array(select id from
  public.venue_slots where venue_id = %L limit 1) where id = %L', pg_temp.t('near'),
  pg_temp.t('dt')), 'P0001', 'mixed_world', 'and nothing else can be put there');

---------------------------------------------------------------------------
-- What the two see
---------------------------------------------------------------------------
select set_config('t.card', pg_temp.card(pg_temp.t('asha'), pg_temp.t('d'))::text, true);
select ok(current_setting('t.card')::jsonb ?& array['date_id', 'intro_id', 'other', 'status',
  'step', 'slot', 'held_by_me', 'held_until', 'book_by', 'payer', 'payment', 'conversation_id',
  'chat_open', 'unread', 'cancelled_by', 'cancel_policy', 'checkin', 'feedback_given',
  'created_at'], 'the card has every field');
select is((current_setting('t.card')::jsonb) ->> 'step', 'choose_slot', 'choose a time');
select is((current_setting('t.card')::jsonb) ->> 'payer', 'nobody', 'nobody pays while off');
select is((current_setting('t.card')::jsonb) #>> '{other,first_name}', 'Ravi', 'the other');
select is((current_setting('t.card')::jsonb) #>> '{cancel_policy,refund_if_i_cancel_now}',
  'not_applicable', 'nothing to refund');

select set_config('t.options', pg_temp.call(pg_temp.t('asha'),
  format('select public.get_date_options(%L)', pg_temp.t('d')))::text, true);
select is(jsonb_array_length(current_setting('t.options')::jsonb -> 'options'), 2, 'two options');
select ok((current_setting('t.options')::jsonb #> '{options,0}') ?& array['slot_id', 'venue',
  'starts_at', 'duration_min', 'my_travel_minutes', 'available'], 'a slot has every field');
select ok((current_setting('t.options')::jsonb #> '{options,0,venue}') ?& array['id', 'name',
  'address', 'area', 'lat', 'lng', 'first_date_menu', 'photo_url'], 'and so does its café');
select is((current_setting('t.options')::jsonb #>> '{options,0,venue,lat}')::numeric, 12.97,
  'latitude from the location');
select set_config('t.s1', current_setting('t.options')::jsonb #>> '{options,0,slot_id}', true);
select set_config('t.s2', current_setting('t.options')::jsonb #>> '{options,1,slot_id}', true);

select pg_temp.refused(pg_temp.t('outsider'), format('select public.get_date(%L)',
  pg_temp.t('d')), 'not_found', 'someone else''s date is not found');
select pg_temp.refused(pg_temp.t('outsider'), format('select public.get_date_options(%L)',
  pg_temp.t('d')), 'not_found', 'nor its options');
select pg_temp.refused(pg_temp.t('outsider'), format('select public.book_date(%L, %L)',
  pg_temp.t('d'), pg_temp.t('s1')), 'not_found', 'nor can it be booked');
select pg_temp.refused(pg_temp.t('outsider'), format('select public.release_slot(%L)',
  pg_temp.t('d')), 'not_found', 'nor released');
select pg_temp.refused(pg_temp.t('outsider'), format('select public.request_new_times(%L)',
  pg_temp.t('d')), 'not_found', 'nor re-offered');
select pg_temp.refused(pg_temp.t('outsider'), format(
  'select public.cancel_date(%L, null, ''not_applicable'')', pg_temp.t('d')),
  'not_found', 'nor cancelled');

select tests.authenticate(pg_temp.t('outsider'));
select is((select count(*)::int from public.dates), 0, 'RLS: a third person reads no dates');
select is(public.get_dates(), '{"past": [], "upcoming": []}'::jsonb, 'and lists none');
select tests.as_postgres();
select tests.authenticate(pg_temp.t('asha'));
select throws_ok('select cancel_reason from public.dates', '42501', null,
  'the cancel reason is not a readable column');
select throws_ok('update public.dates set status = ''booked''', '42501', null,
  'no member writes dates');
select throws_ok('update public.venue_slots set booked = 0', '42501', null, 'or slots');
select tests.as_postgres();

---------------------------------------------------------------------------
-- Holding and confirming
---------------------------------------------------------------------------
select pg_temp.refused(pg_temp.t('asha'), format('select public.book_date(%L, %L)',
  pg_temp.t('d'), (select id from public.venue_slots where venue_id = pg_temp.t('near')
                   and id not in (pg_temp.t('s1'), pg_temp.t('s2')) limit 1)),
  'not_offered', 'only an offered time');
select pg_temp.refused(pg_temp.t('asha'), format('select public.book_date(%L, null)',
  pg_temp.t('d')), 'not_offered', 'nor no time');

select set_config('t.r', pg_temp.book(pg_temp.t('asha'), pg_temp.t('d'), pg_temp.t('s1'))::text,
  true);
select is((current_setting('t.r')::jsonb) ->> 'needs_payment', 'false', 'nothing to pay');
select is((current_setting('t.r')::jsonb) #>> '{date,step}', 'wait_for_other', 'held for them');
select is((current_setting('t.r')::jsonb) #>> '{date,held_by_me}', 'true', 'by me');
select is((current_setting('t.r')::jsonb) #>> '{date,slot,slot_id}', current_setting('t.s1'),
  'the held time');
select is(pg_temp.booked(pg_temp.t('s1')), 1, 'the place is taken');
select is((select held_until from public.dates where id = pg_temp.t('d')),
  (select least(now() + interval '24 hours', starts_at - interval '12 hours')
   from public.venue_slots where id = pg_temp.t('s1')), 'for a day, or until 12 hours before');
select is(pg_temp.told(pg_temp.t('ravi'), 'slot_held'), 1, 'the other is told');
select is((select body from public.notifications where kind = 'slot_held'),
  'Confirm it before the hold runs out.', 'in words');
select is((select route from public.notifications where kind = 'slot_held'),
  '/dates/book/' || (select intro_id from public.dates where id = pg_temp.t('d')), 'with a route');

select set_config('t.card', pg_temp.card(pg_temp.t('ravi'), pg_temp.t('d'))::text, true);
select is((current_setting('t.card')::jsonb) ->> 'step', 'confirm_slot', 'the other confirms');
select is((current_setting('t.card')::jsonb) ->> 'held_by_me', 'false', 'held by the first');
select is((pg_temp.call(pg_temp.t('ravi'), format('select public.get_date_options(%L)',
  pg_temp.t('d'))) #>> '{options,1,available}'), 'false', 'while held, only that one');

select pg_temp.refused(pg_temp.t('ravi'), format('select public.book_date(%L, %L)',
  pg_temp.t('d'), pg_temp.t('s2')), 'other_slot_held', 'not a different one');
select pg_temp.refused(pg_temp.t('asha'), format('select public.book_date(%L, %L)',
  pg_temp.t('d'), pg_temp.t('s2')), 'other_slot_held', 'the holder neither');
select pg_temp.refused(pg_temp.t('ravi'), format('select public.request_new_times(%L)',
  pg_temp.t('d')), 'other_slot_held', 'no new times while one is held');
select is(pg_temp.book(pg_temp.t('asha'), pg_temp.t('d'), pg_temp.t('s1')) #>> '{date,step}',
  'wait_for_other', 'the holder asking again changes nothing');
select is(pg_temp.booked(pg_temp.t('s1')), 1, 'still one place');

select set_config('t.r', pg_temp.book(pg_temp.t('ravi'), pg_temp.t('d'), pg_temp.t('s1'))::text,
  true);
select is((current_setting('t.r')::jsonb) #>> '{date,status}', 'booked', 'booked');
select is((current_setting('t.r')::jsonb) #>> '{date,step}', 'booked', 'and shown so');
select is((current_setting('t.r')::jsonb) #>> '{date,held_until}', null, 'no hold any more');
select is(pg_temp.booked(pg_temp.t('s1')), 1, 'confirming takes no second place');
select is((select array[channel::text, title] from public.notifications
  where kind = 'date_booked' and user_id = pg_temp.t('asha')), array['push', 'You''re meeting Ravi'],
  'the one waiting gets a push');
select is((select channel::text from public.notifications
  where kind = 'date_booked' and user_id = pg_temp.t('ravi')), 'in_app',
  'the one confirming only a line in the list');
select is(pg_temp.book(pg_temp.t('ravi'), pg_temp.t('d'), pg_temp.t('s1')) #>> '{date,status}',
  'booked', 'a repeat is the same answer');
select is(pg_temp.told(pg_temp.t('asha'), 'date_booked'), 1, 'and tells nobody again');
select pg_temp.refused(pg_temp.t('ravi'), format('select public.book_date(%L, %L)',
  pg_temp.t('d'), pg_temp.t('s2')), 'not_open', 'a booked date takes no other time');
select pg_temp.refused(pg_temp.t('ravi'), format('select public.release_slot(%L)',
  pg_temp.t('d')), 'not_open', 'and is not released');
select pg_temp.refused(pg_temp.t('ravi'), format('select public.get_date_options(%L)',
  pg_temp.t('d')), 'not_open', 'or offered again');
select pg_temp.refused(pg_temp.t('ravi'), format('select public.request_new_times(%L)',
  pg_temp.t('d')), 'not_open', 'or re-offered');

---------------------------------------------------------------------------
-- Full and clashing times
---------------------------------------------------------------------------
update public.venue_slots set capacity = 1 where id = pg_temp.t('s2');
select set_config('t.d2', pg_temp.match(pg_temp.t('meera'), pg_temp.t('kiran'))::text, true);
update public.dates set offered_slot_ids = array[pg_temp.t('s2'), pg_temp.t('s1')]
where id in (pg_temp.t('d2'));
select set_config('t.d3', pg_temp.match(pg_temp.t('meera'), pg_temp.t('outsider'))::text, true);
update public.dates set offered_slot_ids = array[pg_temp.t('s2')] where id = pg_temp.t('d3');
select is(pg_temp.book(pg_temp.t('kiran'), pg_temp.t('d2'), pg_temp.t('s2')) #>> '{date,step}',
  'wait_for_other', 'the last place is taken');
select pg_temp.refused(pg_temp.t('outsider'), format('select public.book_date(%L, %L)',
  pg_temp.t('d3'), pg_temp.t('s2')), 'slot_taken', 'and nobody else gets it');
select is(pg_temp.booked(pg_temp.t('s2')), 1, 'capacity holds');
-- Meera now has a time: nothing within three hours of it on her other date.
select set_config('t.s_near', pg_temp.slot(pg_temp.t('far'),
  (select starts_at + interval '2 hours' from public.venue_slots where id = pg_temp.t('s2')))::text,
  true);
update public.dates set offered_slot_ids = array[pg_temp.t('s_near')] where id = pg_temp.t('d3');
select pg_temp.refused(pg_temp.t('outsider'), format('select public.book_date(%L, %L)',
  pg_temp.t('d3'), pg_temp.t('s_near')), 'slot_taken', 'no two dates within three hours');
select ok(not (pg_temp.t('s_near') = any (public.pick_slots(
  (select intro_id from public.dates where id = pg_temp.t('d3'))))), 'nor offered');

---------------------------------------------------------------------------
-- Holds that lapse, releases and new times
---------------------------------------------------------------------------
update public.dates set held_until = now() - interval '1 minute' where id = pg_temp.t('d2');
select pg_temp.refused(pg_temp.t('meera'), format('select public.book_date(%L, %L)',
  pg_temp.t('d2'), pg_temp.t('s2')), 'hold_expired', 'a lapsed hold can''t be confirmed');
select is((public.date_clock() ->> 'lapsed')::int, 1, 'the clock lapses it');
select is(pg_temp.booked(pg_temp.t('s2')), 0, 'the place comes back');
select is((select array[status::text, coalesce(held_by::text, 'none'),
    (pg_temp.t('s2') = any (offered_slot_ids))::text, cardinality(offered_slot_ids)::text]
  from public.dates where id = pg_temp.t('d2')), array['pending_slot', 'none', 'false', '2'],
  'with two other times');
select is(pg_temp.told(pg_temp.t('meera'), 'booking_lapsed')
  + pg_temp.told(pg_temp.t('kiran'), 'booking_lapsed'), 2, 'and both hear');

select set_config('t.s3', (select offered_slot_ids[1]::text from public.dates
  where id = pg_temp.t('d2')), true);
select is(pg_temp.book(pg_temp.t('meera'), pg_temp.t('d2'), pg_temp.t('s3')) #>> '{date,step}',
  'wait_for_other', 'held again');
select is(pg_temp.call(pg_temp.t('kiran'), format('select public.release_slot(%L)',
  pg_temp.t('d2'))) ->> 'step', 'choose_slot', 'the other can say it doesn''t work');
select is(pg_temp.booked(pg_temp.t('s3')), 0, 'and the place comes back');
select is(pg_temp.told(pg_temp.t('meera'), 'slot_released'), 1, 'the holder is told');
select is(pg_temp.call(pg_temp.t('kiran'), format('select public.release_slot(%L)',
  pg_temp.t('d2'))) ->> 'step', 'choose_slot', 'releasing nothing is harmless');
select is(pg_temp.told(pg_temp.t('meera'), 'slot_released'), 1, 'and silent');

select set_config('t.before', (select offered_slot_ids::text from public.dates
  where id = pg_temp.t('d2')), true);
select set_config('t.r', pg_temp.call(pg_temp.t('meera'),
  format('select public.request_new_times(%L)', pg_temp.t('d2')))::text, true);
select ok((select not (offered_slot_ids && current_setting('t.before')::uuid[])
  from public.dates where id = pg_temp.t('d2')), 'new times, none of the old ones');
select is(jsonb_array_length(current_setting('t.r')::jsonb -> 'options'), 2, 'returned');
select pg_temp.call(pg_temp.t('kiran'), format('select public.request_new_times(%L)',
  pg_temp.t('d2')));
select is((pg_temp.call(pg_temp.t('meera'), format('select public.get_date_options(%L)',
  pg_temp.t('d2'))) ->> 'new_times_left') || (pg_temp.call(pg_temp.t('kiran'),
  format('select public.get_date_options(%L)', pg_temp.t('d2'))) ->> 'new_times_left'), '11',
  'one asking each, and each still has one');
update public.dates set times_requested_by = array[pg_temp.t('meera'), pg_temp.t('meera')]
where id = pg_temp.t('d2');
select pg_temp.refused(pg_temp.t('meera'), format('select public.request_new_times(%L)',
  pg_temp.t('d2')), 'no_more_offers', 'twice for each person');
select ok((select cardinality(turned_down_slot_ids) > 0
    and not (offered_slot_ids && turned_down_slot_ids)
  from public.dates where id = pg_temp.t('d2')), 'times asked to be replaced are not offered');
select is(pg_temp.call(pg_temp.t('kiran'), format('select public.get_date_options(%L)',
  pg_temp.t('d2'))) ->> 'new_times_left', '2', 'and hers do not count against him');

-- The holder's own lapsed hold, noticed by the next booking.
select set_config('t.s4', (select offered_slot_ids[1]::text from public.dates
  where id = pg_temp.t('d2')), true);
select set_config('t.s5', (select offered_slot_ids[2]::text from public.dates
  where id = pg_temp.t('d2')), true);
-- Other dates may share these times, so count the change.
select set_config('t.n4', pg_temp.booked(pg_temp.t('s4'))::text, true);
select set_config('t.n5', pg_temp.booked(pg_temp.t('s5'))::text, true);
select pg_temp.book(pg_temp.t('meera'), pg_temp.t('d2'), pg_temp.t('s4'));
update public.dates set held_until = now() - interval '1 minute' where id = pg_temp.t('d2');
select is(pg_temp.book(pg_temp.t('meera'), pg_temp.t('d2'), pg_temp.t('s5')) #>> '{date,step}',
  'wait_for_other', 'the other time on screen can be taken at once');
select is(array[pg_temp.booked(pg_temp.t('s4')) - current_setting('t.n4')::int,
  pg_temp.booked(pg_temp.t('s5')) - current_setting('t.n5')::int], array[0, 1],
  'the lapsed place is free, the new one taken');
select pg_temp.call(pg_temp.t('meera'), format('select public.release_slot(%L)',
  pg_temp.t('d2')));

-- The window closes.
update public.dates set book_by = now() - interval '1 minute' where id = pg_temp.t('d2');
select pg_temp.refused(pg_temp.t('meera'), format('select public.book_date(%L, %L)',
  pg_temp.t('d2'), (select offered_slot_ids[1] from public.dates where id = pg_temp.t('d2'))),
  'not_open', 'no first pick after the window');
select pg_temp.refused(pg_temp.t('meera'), format('select public.request_new_times(%L)',
  pg_temp.t('d2')), 'not_open', 'nor new times');
select is((public.date_clock() ->> 'expired')::int, 1, 'the clock closes it');
select set_config('t.card', pg_temp.card(pg_temp.t('kiran'), pg_temp.t('d2'))::text, true);
select is(array[current_setting('t.card')::jsonb ->> 'step',
  current_setting('t.card')::jsonb ->> 'cancelled_by'], array['cancelled', 'lapsed'], 'lapsed');
select is(pg_temp.told(pg_temp.t('meera'), 'booking_expired')
  + pg_temp.told(pg_temp.t('kiran'), 'booking_expired'), 2, 'both hear that too');

---------------------------------------------------------------------------
-- Cancelling
---------------------------------------------------------------------------
select pg_temp.refused(pg_temp.t('asha'), format(
  'select public.cancel_date(%L, %L, ''not_applicable'')', pg_temp.t('d'), repeat('x', 301)),
  'too_long', 'a short reason');
select pg_temp.refused(pg_temp.t('asha'), format('select public.cancel_date(%L, null, ''full'')',
  pg_temp.t('d')), 'refund_changed', 'what they were shown must still hold');
select pg_temp.refused(pg_temp.t('asha'), format('select public.cancel_date(%L)',
  pg_temp.t('d')), 'refund_changed', 'and must be said');
select set_config('t.r', pg_temp.call(pg_temp.t('asha'), format(
  'select public.cancel_date(%L, ''Something came up'', ''not_applicable'')',
  pg_temp.t('d')))::text, true);
select is(array[current_setting('t.r')::jsonb #>> '{date,status}',
  current_setting('t.r')::jsonb #>> '{date,cancelled_by}',
  current_setting('t.r')::jsonb ->> 'refund'], array['cancelled', 'me', 'not_applicable'],
  'cancelled by me');
select is(current_setting('t.r')::jsonb #>> '{date,slot,slot_id}', current_setting('t.s1'),
  'a booked time stays in the history');
select is(pg_temp.booked(pg_temp.t('s1')), 0, 'and its place comes back');
select is(pg_temp.card(pg_temp.t('ravi'), pg_temp.t('d')) ->> 'cancelled_by', 'other',
  'the other sees who');
select is(array[pg_temp.told(pg_temp.t('ravi'), 'date_cancelled'),
  pg_temp.told(pg_temp.t('asha'), 'date_cancelled')], array[1, 0], 'and is told');
select is(pg_temp.call(pg_temp.t('asha'), format(
  'select public.cancel_date(%L, null, ''not_applicable'')', pg_temp.t('d'))) #>>
  '{date,status}', 'cancelled', 'a repeat is the same answer');
select pg_temp.refused(pg_temp.t('ravi'), format(
  'select public.cancel_date(%L, null, ''not_applicable'')', pg_temp.t('d')), 'not_open',
  'there is nothing left to cancel');
select is(jsonb_array_length(pg_temp.call(pg_temp.t('ravi'), 'select public.get_dates()')
  -> 'past'), 1, 'it moves to the past list');

select pg_temp.reset();
select set_config('t.s1', pg_temp.slot(pg_temp.t('near'), pg_temp.at(3, '19:00'))::text, true);
select set_config('t.d', pg_temp.match(pg_temp.t('asha'), pg_temp.t('ravi'))::text, true);
select pg_temp.book(pg_temp.t('asha'), pg_temp.t('d'), pg_temp.t('s1'));
select pg_temp.book(pg_temp.t('ravi'), pg_temp.t('d'), pg_temp.t('s1'));
update public.venue_slots set starts_at = now() - interval '1 minute' where id = pg_temp.t('s1');
select pg_temp.refused(pg_temp.t('asha'), format(
  'select public.cancel_date(%L, null, ''not_applicable'')', pg_temp.t('d')), 'too_late',
  'not once it has started');
select set_config('t.card', pg_temp.card(pg_temp.t('asha'), pg_temp.t('d'))::text, true);
select is(array[current_setting('t.card')::jsonb ->> 'step',
  current_setting('t.card')::jsonb #>> '{cancel_policy,can_cancel}'], array['today', 'false'],
  'it is today''s date');
update public.venue_slots set starts_at = now() - interval '4 hours' where id = pg_temp.t('s1');
select is(pg_temp.card(pg_temp.t('asha'), pg_temp.t('d')) ->> 'step', 'feedback_due',
  'three hours after it starts, how was it');
insert into public.feedback (date_id, user_id, showed_up) values
  (pg_temp.t('d'), pg_temp.t('asha'), true);
select is(array[
  jsonb_array_length(pg_temp.call(pg_temp.t('asha'), 'select public.get_dates()') -> 'upcoming'),
  jsonb_array_length(pg_temp.call(pg_temp.t('asha'), 'select public.get_dates()') -> 'past'),
  jsonb_array_length(pg_temp.call(pg_temp.t('ravi'), 'select public.get_dates()') -> 'upcoming')],
  array[0, 1, 1], 'past once their feedback is in');

---------------------------------------------------------------------------
-- Suspended and blocked
---------------------------------------------------------------------------
select pg_temp.reset();
select set_config('t.s1', pg_temp.slot(pg_temp.t('near'), pg_temp.at(3, '19:00'))::text, true);
select set_config('t.d', pg_temp.match(pg_temp.t('asha'), pg_temp.t('ravi'))::text, true);
update public.profiles set suspended_at = now() where id = pg_temp.t('ravi');
select pg_temp.refused(pg_temp.t('ravi'), format('select public.book_date(%L, %L)',
  pg_temp.t('d'), pg_temp.t('s1')), 'suspended', 'on hold: no booking');
select pg_temp.refused(pg_temp.t('ravi'), format('select public.request_new_times(%L)',
  pg_temp.t('d')), 'suspended', 'nor new times');
select pg_temp.refused(pg_temp.t('asha'), format('select public.book_date(%L, %L)',
  pg_temp.t('d'), pg_temp.t('s1')), 'not_open', 'and the other can''t book with them');
select is(pg_temp.card(pg_temp.t('asha'), pg_temp.t('d')) ->> 'step', 'no_slots_yet',
  'without saying why');
update public.profiles set suspended_at = null where id = pg_temp.t('ravi');

---------------------------------------------------------------------------
-- Payments on
---------------------------------------------------------------------------
-- Switched on by the owner, with the keys reported by the functions.
update public.app_config set value = 'true'
where key in ('payments_enabled', 'payments_keys_present');
select is(pg_temp.card(pg_temp.t('asha'), pg_temp.t('d')) ->> 'payer', 'other',
  'women are free here: he pays');
select is(pg_temp.card(pg_temp.t('ravi'), pg_temp.t('d')) ->> 'payer', 'me', 'he sees so');
select pg_temp.book(pg_temp.t('asha'), pg_temp.t('d'), pg_temp.t('s1'));
select set_config('t.r', pg_temp.book(pg_temp.t('ravi'), pg_temp.t('d'),
  pg_temp.t('s1'))::text, true);
select is(array[current_setting('t.r')::jsonb ->> 'needs_payment',
  current_setting('t.r')::jsonb #>> '{date,status}', current_setting('t.r')::jsonb #>>
  '{date,step}'], array['true', 'pending_payment', 'pay'], 'he is asked to pay');
select is(current_setting('t.r')::jsonb #> '{date,payment}',
  '{"status": null, "refund": null, "currency": "INR", "payment_id": null,
    "amount_paise": 39900, "receipt_number": null}'::jsonb, 'the price, nothing made yet');
select is((current_setting('t.r')::jsonb #>> '{date,held_until}')::timestamptz,
  now() + interval '120 minutes', 'two hours to pay');
select set_config('t.card', pg_temp.card(pg_temp.t('asha'), pg_temp.t('d'))::text, true);
select is(array[current_setting('t.card')::jsonb ->> 'step',
  coalesce(current_setting('t.card')::jsonb ->> 'payment', 'none')],
  array['wait_for_payment', 'none'], 'she waits, and sees nothing of his money');
select is(pg_temp.book(pg_temp.t('ravi'), pg_temp.t('d'), pg_temp.t('s1')) ->> 'needs_payment',
  'true', 'a repeat still asks him');
select is(pg_temp.book(pg_temp.t('asha'), pg_temp.t('d'), pg_temp.t('s1')) ->> 'needs_payment',
  'false', 'never her');
update public.dates set pay_by = now() - interval '1 minute' where id = pg_temp.t('d');
select is((public.date_clock() ->> 'lapsed')::int, 1, 'no payment in time: it lapses');
select is(array[pg_temp.booked(pg_temp.t('s1'))::text, (select status::text from public.dates
  where id = pg_temp.t('d'))], array['0', 'pending_slot'], 'and the place is free');

-- Both would pay: whoever picks. Nobody would: booked at once.
update public.app_config set value = '[]' where key = 'date_pass_free_genders';
select is(pg_temp.card(pg_temp.t('asha'), pg_temp.t('d')) ->> 'payer', 'first_to_pick',
  'both would pay: whoever picks');
update public.app_config set value = '["woman", "man"]' where key = 'date_pass_free_genders';
select is(pg_temp.card(pg_temp.t('asha'), pg_temp.t('d')) ->> 'payer', 'nobody', 'nobody would');
update public.app_config set value = '[]' where key = 'date_pass_free_genders';
select set_config('t.s2', pg_temp.slot(pg_temp.t('near'), pg_temp.at(4, '19:00'))::text, true);
update public.dates set offered_slot_ids = array[pg_temp.t('s2')] where id = pg_temp.t('d');
select is(pg_temp.book(pg_temp.t('asha'), pg_temp.t('d'), pg_temp.t('s2')) #>> '{date,payer}',
  'me', 'the one who picked pays');
select is(pg_temp.book(pg_temp.t('ravi'), pg_temp.t('d'), pg_temp.t('s2')) ->> 'needs_payment',
  'false', 'so the confirming one does not');
select is((select payer_id from public.dates where id = pg_temp.t('d')), pg_temp.t('asha'),
  'recorded');

-- The money arrives (WP4 calls confirm_booking), then someone cancels.
insert into public.payments (user_id, date_id, purpose, amount_paise, status, idempotency_key)
values (pg_temp.t('asha'), pg_temp.t('d'), 'date_pass', 39900, 'captured', 'k1');
select public.confirm_booking(pg_temp.t('d'), pg_temp.t('asha'));
select set_config('t.card', pg_temp.card(pg_temp.t('asha'), pg_temp.t('d'))::text, true);
select is(array[current_setting('t.card')::jsonb ->> 'step',
  current_setting('t.card')::jsonb #>> '{payment,status}',
  current_setting('t.card')::jsonb #>> '{cancel_policy,refund_if_i_cancel_now}'],
  array['booked', 'captured', 'full'], 'booked and paid; a full refund well ahead');
select is((current_setting('t.card')::jsonb #>> '{cancel_policy,free_until}')::timestamptz,
  (select starts_at - interval '6 hours' from public.venue_slots where id = pg_temp.t('s2')),
  'until six hours before');
select is(pg_temp.card(pg_temp.t('ravi'), pg_temp.t('d')) #>> '{cancel_policy,
  refund_if_i_cancel_now}', 'not_applicable', 'he paid nothing');

savepoint paid;
select is(pg_temp.call(pg_temp.t('asha'), format('select public.cancel_date(%L, null, ''full'')',
  pg_temp.t('d'))) ->> 'refund', 'full', 'cancelling early: all of it back');
select is((select array[amount_paise::text, reason, status] from public.refunds),
  array['39900', 'cancelled_in_time', 'pending'], 'a refund to send');
select is(pg_temp.card(pg_temp.t('asha'), pg_temp.t('d')) #>> '{payment,refund,amount_paise}',
  '39900', 'shown to them');
rollback to savepoint paid;

update public.venue_slots set starts_at = now() + interval '5 hours' where id = pg_temp.t('s2');
select pg_temp.refused(pg_temp.t('asha'), format(
  'select public.cancel_date(%L, null, ''full'')', pg_temp.t('d')), 'refund_changed',
  'the six-hour line passed while reading');
savepoint late;
select is(pg_temp.call(pg_temp.t('asha'), format('select public.cancel_date(%L, null, ''none'')',
  pg_temp.t('d'))) ->> 'refund', 'none', 'late: nothing back');
select is((select count(*)::int from public.refunds), 0, 'no refund');
rollback to savepoint late;
select is(pg_temp.call(pg_temp.t('ravi'), format(
  'select public.cancel_date(%L, null, ''not_applicable'')', pg_temp.t('d'))) ->> 'refund',
  'not_applicable', 'the other cancels');
select is((select reason from public.refunds), 'cancelled_by_other',
  'and the payer is refunded in full, however late');

-- Deleting a member gives their places back.
select pg_temp.reset();
select set_config('t.s1', pg_temp.slot(pg_temp.t('near'), pg_temp.at(3, '19:00'))::text, true);
select set_config('t.gone', pg_temp.member('+919800000109', 'Gone', 'man')::text, true);
select set_config('t.d', pg_temp.match(pg_temp.t('asha'), pg_temp.t('gone'))::text, true);
select pg_temp.book(pg_temp.t('gone'), pg_temp.t('d'), pg_temp.t('s1'));
delete from auth.users where id = pg_temp.t('gone');
select is(pg_temp.booked(pg_temp.t('s1')), 0, 'a deleted account''s held place is free');
update public.app_config set value = '["woman"]' where key = 'date_pass_free_genders';
update public.app_config set value = 'false' where key = 'payments_enabled';

---------------------------------------------------------------------------
-- Reminders, the end of a date, and alerts
---------------------------------------------------------------------------
select pg_temp.reset();
select set_config('t.s1', pg_temp.slot(pg_temp.t('near'), pg_temp.at(3, '19:00'))::text, true);
select set_config('t.d', pg_temp.match(pg_temp.t('asha'), pg_temp.t('ravi'))::text, true);
select pg_temp.book(pg_temp.t('asha'), pg_temp.t('d'), pg_temp.t('s1'));
select pg_temp.book(pg_temp.t('ravi'), pg_temp.t('d'), pg_temp.t('s1'));
select public.date_clock(pg_temp.at(2, '17:59'));
select is(pg_temp.told(pg_temp.t('asha'), 'date_reminder'), 0, 'not yet');
select public.date_clock(pg_temp.at(2, '18:00'));
select public.date_clock(pg_temp.at(2, '18:05'));
select is(array[pg_temp.told(pg_temp.t('asha'), 'date_reminder'),
  pg_temp.told(pg_temp.t('ravi'), 'date_reminder')], array[1, 1],
  'the evening before, once each');
select is((select title from public.notifications where kind = 'date_reminder'
  and user_id = pg_temp.t('asha')), 'Your date with Ravi is coming up', 'by name');
select public.date_clock(pg_temp.at(3, '17:01'));
select public.date_clock(pg_temp.at(3, '17:02'));
select is(pg_temp.told(pg_temp.t('asha'), 'date_reminder'), 2, 'and two hours before, once');
select public.date_clock(pg_temp.at(5, '18:59'));
select is((select status::text from public.dates where id = pg_temp.t('d')), 'booked',
  'still booked for two days after');
select public.date_clock(pg_temp.at(5, '19:00'));
select is((select status::text from public.dates where id = pg_temp.t('d')), 'completed',
  'then completed');
select is(pg_temp.card(pg_temp.t('asha'), pg_temp.t('d')) ->> 'step', 'completed', 'shown so');

select ok(exists (select 1 from public.ops_alerts where dedupe_key = 'slots_low:blr'
  and resolved_at is null), 'few free times raise an alert');
select pg_temp.slot(pg_temp.t('far'), pg_temp.at(d, '12:00')) from generate_series(1, 6) as d;
select public.date_clock();
select ok(not exists (select 1 from public.ops_alerts where dedupe_key = 'slots_low:blr'
  and resolved_at is null), 'and enough of them settle it');

select pg_temp.reset();
select set_config('t.d', pg_temp.match(pg_temp.t('asha'), pg_temp.t('ravi'))::text, true);
select public.date_clock(now() + interval '59 minutes');
select ok(not exists (select 1 from public.ops_alerts where dedupe_key = 'slots_none:blr'),
  'no alert in the first hour');
select public.date_clock(now() + interval '61 minutes');
select is((select severity from public.ops_alerts where dedupe_key = 'slots_none:blr'
  and resolved_at is null), 'warn', 'a pair waiting an hour raises one');
select ok((select text !~ 'Asha|Ravi' from public.ops_alerts
  where dedupe_key = 'slots_none:blr'), 'naming nobody');

---------------------------------------------------------------------------
-- The owner's cafés
---------------------------------------------------------------------------
select pg_temp.reset();
select pg_temp.refused(pg_temp.t('asha'), 'select public.admin_venues()', 'not_allowed',
  'members can''t');
select pg_temp.refused(pg_temp.t('reviewer'), 'select public.admin_venues()', 'not_allowed',
  'nor a reviewer');
select pg_temp.refused(pg_temp.t('reviewer'), 'select public.admin_venue_save(''{}'')',
  'not_allowed', 'save');
select pg_temp.refused(pg_temp.t('reviewer'), format('select public.admin_venue_slots(%L)',
  pg_temp.t('near')), 'not_allowed', 'slots');
select pg_temp.refused(pg_temp.t('reviewer'), format(
  'select public.admin_venue_slots_bulk(%L, ''{1}'', ''{18:00}'', current_date, 1, 1)',
  pg_temp.t('near')), 'not_allowed', 'bulk');
select pg_temp.refused(pg_temp.t('reviewer'), format(
  'select public.admin_slot_cancel(%L, ''because'')', pg_temp.t('near')), 'not_allowed',
  'cancel');

select tests.authenticate(pg_temp.t('owner'));
select throws_ok('select public.admin_venue_save(''{"name": "X"}'')', 'P0001', 'invalid_venue',
  'a café needs an address, a city and an area');
select throws_ok(format('select public.admin_venue_save(%L)', jsonb_build_object(
    'name', 'Half', 'address', '1 Road', 'city_code', 'blr', 'area_id', pg_temp.area('HSR Layout'),
    'lat', 12.9)), 'P0001', 'invalid_venue', 'both coordinates or neither');
select throws_ok(format('select public.admin_venue_save(%L)', jsonb_build_object(
    'name', 'Wrong', 'address', '1 Road', 'city_code', 'pnq',
    'area_id', pg_temp.area('HSR Layout'))), 'P0001', 'invalid_venue', 'the area is in the city');
select set_config('t.new', public.admin_venue_save(jsonb_build_object('name', 'Third Cafe',
  'address', '3 Road', 'city_code', 'blr', 'area_id', pg_temp.area('HSR Layout'),
  'lat', 12.91, 'lng', 77.64))::text, true);
select is(current_setting('t.new')::jsonb ->> 'is_active', 'true', 'a new café is active');
select is((current_setting('t.new')::jsonb ->> 'lng')::numeric, 77.64, 'with its place');
select set_config('t.v', current_setting('t.new')::jsonb ->> 'id', true);
select throws_ok(format('select public.admin_venue_save(%L)', jsonb_build_object(
    'id', pg_temp.t('v'), 'photo_path', 'elsewhere/x.jpg')), 'P0001', 'invalid_venue',
  'a photo lives in the café''s own folder');
select throws_ok(format('select public.admin_venue_save(%L)', jsonb_build_object(
    'id', pg_temp.t('v'), 'is_test', true)), 'P0001', 'invalid_venue', 'worlds don''t change');
select throws_ok(format('select public.admin_venue_save(%L)', jsonb_build_object(
    'id', gen_random_uuid(), 'name', 'x')), 'P0001', 'not_found', 'no such café');
select is(public.admin_venue_save(jsonb_build_object('id', pg_temp.t('v'),
    'photo_path', pg_temp.t('v') || '/front.jpg', 'first_date_menu', 'Filter coffee'))
  ->> 'photo_path', pg_temp.t('v') || '/front.jpg', 'changes only what is sent');
select is((select v ->> 'name' from jsonb_array_elements(public.admin_venues()) as v
  where v ->> 'id' = current_setting('t.v')), 'Third Cafe', 'listed');

select throws_ok(format('select public.admin_venue_slots_bulk(%L, ''{8}'', ''{18:00}'',
  current_date, 1, 1)', pg_temp.t('v')), 'P0001', 'invalid_venue', 'weekdays are 1 to 7');
select throws_ok(format('select public.admin_venue_slots_bulk(%L, ''{1}'', ''{6pm}'',
  current_date, 1, 1)', pg_temp.t('v')), 'P0001', 'invalid_venue', 'times are HH:MM');
select throws_ok(format('select public.admin_venue_slots_bulk(%L, ''{1}'', ''{18:00}'',
  current_date, 9, 1)', pg_temp.t('v')), 'P0001', 'invalid_venue', 'up to eight weeks');
select throws_ok(format('select public.admin_venue_slots_bulk(%L, ''{1}'', ''{18:00}'',
  current_date, 1, 0)', pg_temp.t('v')), 'P0001', 'invalid_venue', 'at least one place');
select throws_ok(format('select public.admin_venue_slots_bulk(%L, ''{1}'', ''{18:00}'',
  current_date, 1, 1)', gen_random_uuid()), 'P0001', 'not_found', 'no such café');
select set_config('t.bulk', format('select public.admin_venue_slots_bulk(%L, %L, %L, %L, 1, 2)',
  pg_temp.t('v'), '{1,2,3,4,5,6,7}', '{11:00,19:00}',
  (now() at time zone 'Asia/Kolkata')::date + 1), true);
select set_config('t.r', (select (public.admin_venue_slots_bulk(pg_temp.t('v'),
  '{1,2,3,4,5,6,7}', '{11:00,19:00}', (now() at time zone 'Asia/Kolkata')::date + 1, 1, 2))::text),
  true);
select is(array[current_setting('t.r')::jsonb ->> 'created',
  current_setting('t.r')::jsonb ->> 'skipped'], array['14', '0'], 'a week of two a day');
select is(public.admin_venue_slots_bulk(pg_temp.t('v'), '{1,2,3,4,5,6,7}', '{11:00,19:00}',
  (now() at time zone 'Asia/Kolkata')::date + 1, 1, 2) ->> 'skipped', '14',
  'adding them again changes nothing');
select is(jsonb_array_length(public.admin_venue_slots(pg_temp.t('v'))), 14, 'all listed');
select is(jsonb_array_length(public.admin_venue_slots(pg_temp.t('v'),
  (now() at time zone 'Asia/Kolkata')::date + 7)), 2, 'or from a day');
select tests.as_postgres();

-- A café cancels a time that is booked and paid.
select set_config('t.s1', (select id::text from public.venue_slots
  where venue_id = pg_temp.t('v') and starts_at = pg_temp.at(3, '19:00')), true);
select set_config('t.d', pg_temp.match(pg_temp.t('asha'), pg_temp.t('ravi'))::text, true);
update public.dates set offered_slot_ids = array[pg_temp.t('s1')] where id = pg_temp.t('d');
select pg_temp.book(pg_temp.t('asha'), pg_temp.t('d'), pg_temp.t('s1'));
select pg_temp.book(pg_temp.t('ravi'), pg_temp.t('d'), pg_temp.t('s1'));
insert into public.payments (user_id, date_id, purpose, amount_paise, status, idempotency_key)
values (pg_temp.t('ravi'), pg_temp.t('d'), 'date_pass', 39900, 'captured', 'k2');
select pg_temp.refused(pg_temp.t('owner'), format('select public.admin_slot_cancel(%L, ''no'')',
  pg_temp.t('s1')), 'reason_required', 'say why');
select pg_temp.refused(pg_temp.t('owner'), format(
  'select public.admin_slot_cancel(%L, ''Closed that day'')', gen_random_uuid()), 'not_found',
  'no such time');
select is(pg_temp.call(pg_temp.t('owner'), format(
  'select public.admin_slot_cancel(%L, ''Closed that day'')', pg_temp.t('s1'))),
  '{"dates_moved": 1}'::jsonb, 'one date moved');
select is((select array[status::text, coalesce(slot_id::text, 'none'),
  (pg_temp.t('s1') = any (offered_slot_ids))::text, cardinality(offered_slot_ids)::text]
  from public.dates where id = pg_temp.t('d')), array['pending_slot', 'none', 'false', '2'],
  'back to choosing, with other times');
select is(pg_temp.booked(pg_temp.t('s1')), 0, 'the cancelled time holds nobody');
select is((select reason from public.refunds r join public.payments p on p.id = r.payment_id
  where p.date_id = pg_temp.t('d')), 'venue_cancelled', 'refunded in full');
select is(array[pg_temp.told(pg_temp.t('asha'), 'date_changed'),
  pg_temp.told(pg_temp.t('ravi'), 'date_changed')], array[1, 1], 'both told');
select tests.authenticate(pg_temp.t('owner'));
select is((select s ->> 'cancelled_at' is not null from jsonb_array_elements(
  public.admin_venue_slots(pg_temp.t('v'))) as s where s ->> 'id' = current_setting('t.s1')),
  true, 'marked cancelled');
select is(public.admin_venue_slots_bulk(pg_temp.t('v'),
  array[extract(isodow from (now() at time zone 'Asia/Kolkata')::date + 3)::int], '{19:00}',
  (now() at time zone 'Asia/Kolkata')::date + 3, 1, 1) ->> 'created', '1',
  'adding it again brings it back');
select tests.as_postgres();
update public.venue_slots set starts_at = now() - interval '1 hour' where id = pg_temp.t('s1');
select pg_temp.refused(pg_temp.t('owner'), format(
  'select public.admin_slot_cancel(%L, ''Closed that day'')', pg_temp.t('s1')), 'too_late',
  'a started time stays');

---------------------------------------------------------------------------
-- Who sees cafés and their pictures
---------------------------------------------------------------------------
select tests.authenticate(pg_temp.t('asha'));
select is((select count(*)::int from public.venues where is_test), 0, 'no test cafés');
select is((select count(*)::int from public.venue_slots where venue_id = pg_temp.t('fake')), 0,
  'and none of their times');
select throws_ok(format($$ insert into storage.objects (bucket_id, name)
  values ('venue-assets', '%s/x.jpg') $$, pg_temp.t('v')), '42501', null,
  'members can''t add café pictures');
select tests.as_postgres();
select tests.authenticate(pg_temp.t('test_a'));
select is((select count(*)::int from public.venues where not is_test), 0,
  'test members see test cafés only');
select tests.as_postgres();
select tests.authenticate(pg_temp.t('owner'));
select lives_ok(format($$ insert into storage.objects (bucket_id, name)
  values ('venue-assets', '%s/front.jpg') $$, pg_temp.t('v')), 'the owner adds them');
select tests.as_postgres();
select set_config('request.headers',
  '{"x-forwarded-host":"127.0.0.1","x-forwarded-proto":"http","x-forwarded-port":"54321"}', true);
select is(public.public_file_url('venue-assets', 'a/b.jpg'),
  'http://127.0.0.1:54321/storage/v1/object/public/venue-assets/a/b.jpg',
  'a picture''s address follows the request');
select set_config('request.headers',
  '{"x-forwarded-host":"api.example.org","x-forwarded-proto":"http","x-forwarded-port":"8000"}',
  true);
select is(public.public_file_url('venue-assets', 'a/b.jpg'),
  'https://api.example.org/storage/v1/object/public/venue-assets/a/b.jpg',
  'a public host is always https, without the port behind the proxy');
select set_config('request.headers', '{"x-forwarded-host":"evil.test/\"<"}', true);
select is(public.public_file_url('venue-assets', 'a/b.jpg'), null, 'junk gives no address');
update public.app_config set value = '"https://api.mila.example/"' where key = 'api_url';
select is(public.public_file_url('venue-assets', 'a/b.jpg'),
  'https://api.mila.example/storage/v1/object/public/venue-assets/a/b.jpg',
  'the configured address wins');
update public.app_config set value = 'null' where key = 'api_url';

---------------------------------------------------------------------------
-- Internal functions stay internal
---------------------------------------------------------------------------
select is(
  (select coalesce(string_agg(f, ', '), '') from unnest(array[
    'public.slot_take(uuid)', 'public.slot_return(uuid)', 'public.create_date(uuid)',
    'public.pick_slots(uuid,uuid[])', 'public.open_slots(uuid)', 'public.date_card(uuid,uuid)',
    'public.date_options(uuid,uuid)', 'public.confirm_booking(uuid,uuid)',
    'public.cancel_booking(uuid,text,uuid,text,text,boolean)',
    'public.reopen_booking(uuid,timestamptz,uuid)',
    'public.start_refunds(uuid,uuid,text,text)', 'public.date_clock(timestamptz)',
    'public.lock_my_date(uuid,uuid)', 'public.admin_venue_json(uuid)',
    'public.venue_slot_list(uuid,date)', 'public.check_slot_supply(text,timestamptz)',
    'public.tell_date(uuid,uuid,text,text,boolean,public.notif_channel)']) as f
   where has_function_privilege('authenticated', f, 'execute')),
  '', 'no client calls the machinery');

---------------------------------------------------------------------------
-- A property: however holds, confirmations, releases, lapses, cancellations
-- and café cancellations interleave, a time's count equals the dates on it.
---------------------------------------------------------------------------
select pg_temp.reset();

create function pg_temp.property(p_sequences int) returns text language plpgsql as $$
declare
  v_members uuid[] := array[]::uuid[];
  v_dates uuid[] := array[]::uuid[];
  v_owner uuid := pg_temp.t('owner');
  v_venue uuid;
  v_date public.dates;
  v_intro public.introductions;
  v_user uuid;
  v_slot uuid;
  v_roll float8;
  v_bad text;
  v_done int := 0;
  v_seen jsonb := '{}';
  v_what text;
  i int;
  j int;
begin
  perform setseed(0.31);
  for i in 1..8 loop
    v_members := v_members
      || pg_temp.member('+91981000' || lpad((i * 2)::text, 4, '0'), 'W' || i, 'woman')
      || pg_temp.member('+91981000' || lpad((i * 2 + 1)::text, 4, '0'), 'M' || i, 'man');
  end loop;
  foreach v_venue in array array[pg_temp.t('near'), pg_temp.t('far')] loop
    for i in 2..5 loop
      perform pg_temp.slot(v_venue, pg_temp.at(i, '11:00'), 1 + (i % 2));
      perform pg_temp.slot(v_venue, pg_temp.at(i, '19:00'), 1);
    end loop;
  end loop;
  for i in 1..8 loop
    v_dates := v_dates || pg_temp.match(v_members[i * 2 - 1], v_members[i * 2]);
  end loop;

  for i in 1..p_sequences loop
    -- One sequence: a few random steps on one date.
    j := 1 + floor(random() * 8)::int;
    for k in 1..(1 + floor(random() * 4)::int) loop
      select * into v_date from public.dates where id = v_dates[j];
      if v_date.id is null or v_date.status in ('cancelled', 'completed') then
        delete from public.dates where id = v_dates[j];
        delete from public.introductions i2 where i2.a_id in (v_members[j * 2 - 1],
          v_members[j * 2]);
        v_dates[j] := pg_temp.match(v_members[j * 2 - 1], v_members[j * 2]);
        continue;
      end if;
      select * into v_intro from public.introductions where id = v_date.intro_id;
      v_user := case when random() < 0.5 then v_intro.a_id else v_intro.b_id end;
      v_slot := case when v_date.slot_id is not null and random() < 0.7 then v_date.slot_id
        else v_date.offered_slot_ids[1 + floor(random()
               * greatest(cardinality(v_date.offered_slot_ids), 1))::int] end;
      perform set_config('request.jwt.claims',
        json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
      v_roll := random();
      v_what := 'other';
      begin
        if v_roll < 0.45 then
          v_what := coalesce(
            public.book_date(v_date.id, v_slot) #>> '{date,step}', 'other');
        elsif v_roll < 0.53 then
          perform public.release_slot(v_date.id);
          if v_date.slot_id is not null then v_what := 'released'; end if;
        elsif v_roll < 0.60 then
          perform public.request_new_times(v_date.id);
        elsif v_roll < 0.68 then
          perform public.cancel_date(v_date.id, null, public.refund_due(v_date.id, v_user));
          v_what := 'cancelled';
        elsif v_roll < 0.80 then
          update public.dates set held_until = now() - interval '1 second',
            pay_by = now() - interval '1 second'
          where id = v_date.id and slot_id is not null
            and status in ('pending_slot', 'pending_payment');
          perform public.date_clock();
          if v_date.slot_id is not null and v_date.status <> 'booked' then
            v_what := 'lapsed';
          end if;
        elsif v_roll < 0.84 then
          update public.dates set book_by = now() - interval '1 second' where id = v_date.id;
          perform public.date_clock();
        elsif v_roll < 0.88 and v_slot is not null then
          perform set_config('request.jwt.claims',
            json_build_object('sub', v_owner, 'role', 'authenticated')::text, true);
          if (public.admin_slot_cancel(v_slot, 'Closed for the day') ->> 'dates_moved')::int > 0
          then
            v_what := 'venue_cancelled';
          end if;
          perform public.admin_venue_slots_bulk(
            (select venue_id from public.venue_slots where id = v_slot),
            '{1,2,3,4,5,6,7}',
            array[to_char((select starts_at at time zone 'Asia/Kolkata'
                           from public.venue_slots where id = v_slot), 'HH24:MI')],
            (select (starts_at at time zone 'Asia/Kolkata')::date
             from public.venue_slots where id = v_slot), 1, 1);
        elsif v_roll < 0.90 then
          -- Payments switched on or off in the middle of things.
          update public.app_config set value = to_jsonb(not (value #>> '{}')::boolean)
          where key = 'payments_enabled';
        elsif v_roll < 0.93 and v_date.status = 'pending_payment' then
          perform public.confirm_booking(v_date.id);
        else
          delete from public.dates where id = v_date.id;
          if v_date.slot_id is not null then v_what := 'deleted'; end if;
        end if;
        v_done := v_done + 1;
        v_seen := v_seen || jsonb_build_object(v_what,
          coalesce((v_seen ->> v_what)::int, 0) + 1);
      exception
        when sqlstate 'P0001' then null;  -- a refusal is a fine outcome
      end;

      select string_agg(format('slot %s: booked %s, dates %s', s.id, s.booked, c.n), '; ')
      into v_bad
      from public.venue_slots s
      cross join lateral (
        select count(*) as n from public.dates d
        where d.slot_id = s.id and d.status <> 'cancelled') c
      where s.booked <> c.n;
      if v_bad is not null then
        return format('sequence %s step %s: %s', i, k, v_bad);
      end if;
    end loop;
  end loop;
  perform set_config('request.jwt.claims', '', true);
  -- The run has to have been through every part of the machine.
  select string_agg(w, ', ') into v_bad
  from unnest(array['wait_for_other', 'booked', 'pay', 'released', 'lapsed', 'cancelled',
    'venue_cancelled', 'deleted']) as w
  where coalesce((v_seen ->> w)::int, 0) < 3;
  if v_bad is not null then
    return format('rarely or never: %s (%s)', v_bad, v_seen);
  end if;
  return 'ok';
end $$;

select is(pg_temp.property(500), 'ok',
  '500 random sequences: every time''s count equals its live holds and bookings');
select ok(not exists (select 1 from public.venue_slots where booked < 0 or booked > capacity),
  'and no time is over its capacity');

select * from finish();
rollback;
