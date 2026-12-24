-- A member without push: chat on the day of the date, a time turned down, the
-- reminder, how the date went, a call we made, a cancelled date and deadlines
-- said as they read that day.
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
  update public.profiles set first_name = initcap(p_who) where id = pg_temp.t(p_who);
end $$;
create function pg_temp.booked(p_name text, p_one text, p_two text, p_at timestamptz)
returns void language plpgsql as $$
declare v_intro uuid := tests.create_intro(pg_temp.t(p_one), pg_temp.t(p_two), 'mutual');
  v_slot uuid; v_date uuid;
begin
  insert into public.venue_slots (venue_id, starts_at, capacity)
  values (pg_temp.t('venue'), p_at, 9) returning id into v_slot;
  insert into public.dates (intro_id, slot_id, offered_slot_ids, status, confirmed_at)
  values (v_intro, v_slot, array[v_slot], 'booked', now()) returning id into v_date;
  perform pg_temp.keep(p_name, v_date);
  perform pg_temp.keep(p_name || '_intro', v_intro);
  perform pg_temp.keep(p_name || '_chat',
    (select id from public.conversations where date_id = v_date));
end $$;
create function pg_temp.texts(p_who text, p_kind text) returns int language sql as $$
  select count(*)::int from public.notifications
  where user_id = pg_temp.t(p_who) and channel = 'sms' and kind = p_kind;
$$;
create function pg_temp.last(p_who text, p_kind text) returns text language sql as $$
  select body from public.notifications
  where user_id = pg_temp.t(p_who) and channel = 'sms' and kind = p_kind
  order by (sent_at is null) desc, scheduled_for desc limit 1;
$$;
create function pg_temp.sent(p_who text, p_ago interval default '0') returns void
language sql as $$
  update public.notifications set sent_at = now() - p_ago
  where user_id = pg_temp.t(p_who) and sent_at is null and channel = 'sms';
$$;
create function pg_temp.message(p_who text, p_date text, p_key text) returns void
language sql as $$
  select public.enqueue_notification(pg_temp.t(p_who), 'new_message', jsonb_build_object(
    'name', 'Asha', 'conversation_id', pg_temp.t(p_date || '_chat'), 'date_id', pg_temp.t(p_date),
    'dedupe', p_key), 'push', now(), true);
$$;
create function pg_temp.opened(p_who text, p_date text) returns void language plpgsql as $$
begin
  perform tests.authenticate(pg_temp.t(p_who));
  perform public.mark_read(pg_temp.t(p_date || '_chat'));
  perform tests.as_postgres();
end $$;

update public.cities set is_open = true where code = 'blr';
select pg_temp.member(w, p, g::public.gender) from (values
  ('asha', '+919800084401', 'woman'), ('kiran', '+919800084402', 'man'),
  ('dev', '+919800084403', 'man'), ('arun', '+919800084404', 'man'),
  ('mira', '+919800084405', 'woman'), ('ravi', '+919800084406', 'man')) as x(w, p, g);
with v as (
  insert into public.venues (name, city_code, area_id, address, location, first_date_menu)
  select 'Corner Coffee House of Indiranagar', 'blr', a.id, '1 Late Road',
    extensions.st_setsrid(extensions.st_makepoint(77.64, 12.97), 4326)::extensions.geography,
    'Two coffees'
  from public.areas a where a.city_code = 'blr' and a.name = 'Indiranagar' returning id
)
select pg_temp.keep('venue', id) from v;

---------------------------------------------------------------------------
-- Chat on the day of the date
---------------------------------------------------------------------------
-- Two hours from now, and three days from now.
select pg_temp.booked('today', 'asha', 'kiran', now() + interval '2 hours');
select pg_temp.booked('later', 'asha', 'dev', now() + interval '3 days');

select pg_temp.message('kiran', 'today', 'a');
select is(pg_temp.texts('kiran', 'message_waiting'), 1, 'a message is texted');
select pg_temp.message('kiran', 'today', 'b');
select is(pg_temp.texts('kiran', 'message_waiting'), 1, 'one still to go covers the next');
select pg_temp.sent('kiran');
select pg_temp.message('kiran', 'today', 'c');
select is(pg_temp.texts('kiran', 'message_waiting'), 1, 'and one just gone, while unopened');
select pg_temp.opened('kiran', 'today');
select pg_temp.message('kiran', 'today', 'd');
select is(pg_temp.texts('kiran', 'message_waiting'), 2,
  'once the chat was opened, "running late" is texted too');
select pg_temp.sent('kiran', '31 minutes');
select pg_temp.message('kiran', 'today', 'e');
select is(pg_temp.texts('kiran', 'message_waiting'), 3, 'and after half an hour unopened');

-- Another day's chat stays at one text a day, its own.
select pg_temp.message('dev', 'later', 'a');
select pg_temp.sent('dev', '2 hours');
select pg_temp.opened('dev', 'later');
select pg_temp.message('dev', 'later', 'b');
select is(pg_temp.texts('dev', 'message_waiting'), 1, 'one a day for a chat otherwise');

---------------------------------------------------------------------------
-- A time turned down is not lost in the text about the match
---------------------------------------------------------------------------
select pg_temp.keep('i1', tests.create_intro(pg_temp.t('mira'), pg_temp.t('arun'), 'mutual'));
select pg_temp.keep('i2', tests.create_intro(pg_temp.t('mira'), pg_temp.t('ravi'), 'mutual'));
select public.enqueue_notification(pg_temp.t('mira'), 'intro_mutual',
  jsonb_build_object('intro_id', pg_temp.t('i1'), 'name', 'Arun'));
select pg_temp.sent('mira');
select public.enqueue_notification(pg_temp.t('mira'), 'intro_mutual',
  jsonb_build_object('intro_id', pg_temp.t('i2'), 'name', 'Ravi'));
select is(pg_temp.texts('mira', 'pick_time'), 2, 'each match that needs a time');
select pg_temp.sent('mira');
select public.enqueue_notification(pg_temp.t('mira'), 'slot_released',
  jsonb_build_object('intro_id', pg_temp.t('i2'), 'name', 'Ravi',
    'time', 'Saturday 26 Dec 11 AM'));
select is(pg_temp.last('mira', 'date_changed'),
  'Mila: your date on Saturday 26 Dec 11 AM is off. Open Mila to pick a new time.',
  'and her time being turned down, which time it was');

---------------------------------------------------------------------------
-- The reminder says when it is and where
---------------------------------------------------------------------------
select public.tell_date(pg_temp.t('today'), pg_temp.t('asha'), 'date_reminder', 'soon', true);
select is(pg_temp.last('asha', 'date_set'),
  'Mila: your date is ' || (select public.text_when(s.starts_at) from public.dates d
    join public.venue_slots s on s.id = d.slot_id where d.id = pg_temp.t('today'))
  || ' at Corner Coffee House of Indiran. Open Mila for details.',
  'today, the time and the café, cut to what a template takes');

---------------------------------------------------------------------------
-- "How did it go?" is texted, with the time there is to answer
---------------------------------------------------------------------------
select pg_temp.booked('past', 'mira', 'kiran', now() - interval '20 hours');
select public.tell_date(pg_temp.t('past'), pg_temp.t('mira'), 'feedback_due', 'past');
select alike(pg_temp.last('mira', 'date_answer'),
  'Mila: we need your answer about your date by %. Open Mila.', 'asked by text');
select isnt((select payload ->> 'deadline' from public.notifications
  where user_id = pg_temp.t('mira') and kind = 'date_answer'), null, 'by when');

---------------------------------------------------------------------------
-- A cancelled date is named, as it reads that day
---------------------------------------------------------------------------
select public.cancel_booking(pg_temp.t('today'), 'member', pg_temp.t('asha'));
select alike((select payload ->> 'time' from public.notifications
    where user_id = pg_temp.t('kiran') and kind = 'date_cancelled'), '% %M',
  'the text has the time');
select is(public.text_when(now()), 'today ' || regexp_replace(public.format_when(now()),
  '^\S+ ', ''), 'today is said so');
select is(public.text_when(now() + interval '1 day') like 'tomorrow %', true, 'and tomorrow');
select is(public.text_when(now() + interval '9 days'),
  public.format_day_when(now() + interval '9 days'), 'and a day further off with its date');

---------------------------------------------------------------------------
-- A call nobody answered
---------------------------------------------------------------------------
select pg_temp.keep('new', tests.create_member('+919800084407', 'phone_verified'));
select pg_temp.keep('safety', tests.create_staff('saf844@test.invalid', 'safety'));
with v as (
  insert into public.verifications (user_id, provider, provider_ref, step, attempts)
  values (pg_temp.t('new'), 'manual', 'r844', 'call', 1) returning id
)
select pg_temp.keep('v', id) from v;
select tests.authenticate(pg_temp.t('safety'));
select public.admin_verification_missed(pg_temp.t('v'));
select tests.as_postgres();
select is(pg_temp.last('new', 'call_missed'),
  'Mila: we tried to ring you to check your ID. We will try again soon.', 'they are told');
select is((select count(*)::int from public.notifications
  where user_id = pg_temp.t('new') and kind = 'call_missed' and channel = 'push'), 1,
  'in the app too');

select * from finish();
rollback;
