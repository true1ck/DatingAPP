-- A member without push: asked how a date went in words of its own, and to
-- check in when it is due.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
create function pg_temp.keep(p_name text, p_id uuid) returns void language sql as $$
  select set_config('t.' || p_name, p_id::text, true);
$$;
grant execute on function pg_temp.t(text) to authenticated;
create function pg_temp.member(p_who text, p_phone text, p_gender public.gender)
returns void language plpgsql as $$
begin
  perform pg_temp.keep(p_who, tests.create_member(p_phone, 'active', p_gender));
end $$;
create function pg_temp.booked(p_name text, p_one text, p_two text, p_at timestamptz)
returns void language plpgsql as $$
declare v_intro uuid := tests.create_intro(pg_temp.t(p_one), pg_temp.t(p_two), 'mutual');
  v_slot uuid; v_date uuid;
begin
  insert into public.venue_slots (venue_id, starts_at, capacity)
  values (pg_temp.t('venue'), p_at, 9) returning id into v_slot;
  insert into public.dates (intro_id, slot_id, offered_slot_ids, status, confirmed_at)
  values (v_intro, v_slot, array[v_slot], 'booked', now() - interval '3 days')
  returning id into v_date;
  perform pg_temp.keep(p_name, v_date);
end $$;
create function pg_temp.texts(p_who text) returns text language sql as $$
  select coalesce(string_agg(kind || ': ' || body, ' | ' order by kind), 'none')
  from public.notifications
  where user_id = pg_temp.t(p_who) and channel = 'sms';
$$;

update public.cities set is_open = true where code = 'blr';
select pg_temp.member(w, p, g::public.gender) from (values
  ('asha', '+919800091201', 'woman'), ('arjun', '+919800091202', 'man'),
  ('mira', '+919800091203', 'woman'), ('om', '+919800091204', 'man')) as x(w, p, g);
with v as (
  insert into public.venues (name, city_code, area_id, address, location, first_date_menu)
  select 'Late Cafe', 'blr', a.id, '1 Late Road',
    extensions.st_setsrid(extensions.st_makepoint(77.64, 12.97), 4326)::extensions.geography,
    'Two coffees'
  from public.areas a where a.city_code = 'blr' and a.name = 'Indiranagar' returning id
)
select pg_temp.keep('venue', id) from v;

---------------------------------------------------------------------------
-- Check-in
---------------------------------------------------------------------------
select pg_temp.booked('now', 'asha', 'arjun', now() - interval '46 minutes');
delete from public.notifications;
select public.run_checkins(now());
select is(pg_temp.texts('asha'), 'checkin_due: Mila: are you okay? Open the app to check in.',
  'asked by text when it is due');
-- Answered before the text went: it is not sent.
update public.date_checkins set answer = 'all_good', answered_at = now()
where date_id = pg_temp.t('now') and user_id = pg_temp.t('asha');
select public.claim_push(500);
select is((select error from public.notifications
  where user_id = pg_temp.t('asha') and kind = 'checkin_due' and channel = 'sms'), 'moot',
  'one already answered is dropped');
select is((select error from public.notifications
  where user_id = pg_temp.t('arjun') and kind = 'checkin_due' and channel = 'sms'), null,
  'the other one goes');

---------------------------------------------------------------------------
-- The morning after
---------------------------------------------------------------------------
select pg_temp.booked('past', 'mira', 'om', now() - interval '20 hours');
delete from public.notifications;
select public.tell_date(pg_temp.t('past'), pg_temp.t('mira'), 'feedback_due', 'past');
select is(pg_temp.texts('mira'), 'date_review: Mila: how did your date go? Open Mila and tell us.',
  'an ordinary question, with no deadline');
select public.tell_date(pg_temp.t('past'), pg_temp.t('om'), 'no_show_claim', 'past');
select alike(pg_temp.texts('om'), 'date_answer: Mila: we need your answer about your date%',
  'a claim is worded apart');

---------------------------------------------------------------------------
-- An introduction answered, or closed, before the text about it went
---------------------------------------------------------------------------
select pg_temp.member(w, p, g::public.gender) from (values
  ('isha', '+919800091205', 'woman'), ('neil', '+919800091206', 'man'),
  ('zoya', '+919800091207', 'woman'), ('kian', '+919800091208', 'man')) as x(w, p, g);
select pg_temp.keep('one', tests.create_intro(pg_temp.t('isha'), pg_temp.t('neil')));
select pg_temp.keep('two', tests.create_intro(pg_temp.t('zoya'), pg_temp.t('kian')));
delete from public.notifications;
select public.enqueue_notification(pg_temp.t(w), 'weekly_drop', '{}'::jsonb, 'push')
from unnest(array['isha', 'neil', 'zoya', 'kian']) w;
select is(pg_temp.texts('isha'),
  'intro_waiting: Mila: an introduction is waiting for your answer. Open Mila to see it before it closes.',
  'a text is waiting to go');
-- She answers, and the other pair's introduction closes.
insert into public.intro_responses (intro_id, user_id, kind)
values (pg_temp.t('one'), pg_temp.t('isha'), 'yes');
update public.introductions set expires_at = now() - interval '1 minute'
where id = pg_temp.t('two');
update public.notifications set scheduled_for = now() where channel = 'sms';
select public.claim_push(500);
create function pg_temp.fate(p_who text) returns text language sql as $$
  select coalesce(error, 'goes') from public.notifications
  where user_id = pg_temp.t(p_who) and channel = 'sms' and kind = 'intro_waiting';
$$;
select is(pg_temp.fate('isha'), 'moot', 'not texted once she has answered');
select is(pg_temp.fate('neil'), 'goes', 'the other still has to');
select is(pg_temp.fate('zoya') || ' ' || pg_temp.fate('kian'), 'moot moot',
  'nor about one that has closed');

select * from finish();
rollback;
