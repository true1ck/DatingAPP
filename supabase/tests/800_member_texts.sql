-- What a member without push is texted: the right words for the thing that
-- happened, nothing a person wrote swallowed by a routine text, nothing sent
-- about a matter already dealt with, and the one who has to pay is told.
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

create function pg_temp.run(p_who text, p_sql text) returns void language plpgsql as $$
begin
  perform tests.authenticate(pg_temp.t(p_who));
  execute p_sql;
  perform tests.as_postgres();
end $$;

create function pg_temp.member(p_who text, p_phone text, p_gender public.gender)
returns void language plpgsql as $$
begin
  perform pg_temp.keep(p_who, tests.create_member(p_phone, 'active', p_gender));
  update public.profiles set first_name = initcap(p_who), area_id = (
      select id from public.areas where city_code = 'blr' and name = 'Indiranagar'),
    interested_in = array[case p_gender when 'woman' then 'man' else 'woman' end]::public.gender[]
  where id = pg_temp.t(p_who);
end $$;

-- A mutual yes with its date and the two times offered.
create function pg_temp.match(p_name text, p_one text, p_two text) returns void
language plpgsql as $$
declare v_intro uuid := tests.create_intro(pg_temp.t(p_one), pg_temp.t(p_two), 'mutual');
begin
  update public.introductions set mutual_at = now() where id = v_intro;
  perform pg_temp.keep(p_name, public.create_date(v_intro));
  perform pg_temp.keep(p_name || '_intro', v_intro);
  perform pg_temp.keep(p_name || '_s1',
    (select offered_slot_ids[1] from public.dates where id = pg_temp.t(p_name)));
end $$;

create function pg_temp.book(p_who text, p_date text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.book_date(%L, %L)', pg_temp.t(p_date),
    pg_temp.t(p_date || '_s1')));
$$;

-- The kinds of the texts waiting for someone, oldest first.
create function pg_temp.waiting(p_who text) returns text language sql as $$
  select coalesce(string_agg(kind, ', ' order by kind), 'none') from public.notifications
  where user_id = pg_temp.t(p_who) and channel = 'sms' and sent_at is null;
$$;

create function pg_temp.texts(p_who text, p_kind text) returns int language sql as $$
  select count(*)::int from public.notifications
  where user_id = pg_temp.t(p_who) and channel = 'sms' and kind = p_kind;
$$;

-- What push-send is given for someone now, quiet hours aside.
create function pg_temp.claim(p_who text) returns jsonb language plpgsql as $$
declare v_out jsonb;
begin
  update public.notifications set scheduled_for = now(), claimed_at = null
  where user_id = pg_temp.t(p_who) and sent_at is null and scheduled_for > now();
  update public.notifications set claimed_at = null
  where user_id = pg_temp.t(p_who) and sent_at is null;
  select coalesce(jsonb_agg(x), '[]'::jsonb) into v_out
  from jsonb_array_elements(public.claim_push(500)) x
  where x ->> 'user_id' = pg_temp.t(p_who)::text;
  return v_out;
end $$;

create function pg_temp.claimed_texts(p_who text) returns text language sql as $$
  select coalesce(string_agg(x ->> 'kind', ', ' order by x ->> 'kind'), 'none')
  from jsonb_array_elements(pg_temp.claim(p_who)) x where x ->> 'channel' = 'sms';
$$;

-- As push-send would, so that only new texts are waiting afterwards.
create function pg_temp.sent(p_who text) returns void language sql as $$
  update public.notifications set sent_at = now()
  where user_id = pg_temp.t(p_who) and sent_at is null;
$$;

-- Only the texts about what a person wrote are sent.
create function pg_temp.sent_staff(p_who text) returns void language sql as $$
  update public.notifications set sent_at = now()
  where user_id = pg_temp.t(p_who) and sent_at is null and channel = 'sms'
    and payload ->> 'about' = 'staff';
$$;

grant execute on function pg_temp.t(text) to authenticated;

-- This file is about the words, not the hour: a text held until morning names
-- the day as it will read then, so nothing here waits, whenever it is run.
update public.notification_templates set category = 'safety';

update public.cities set is_open = true where code = 'blr';
update public.app_config set value = 'true'
where key in ('payments_enabled', 'payments_keys_present');
update public.app_config set value = '["woman"]' where key = 'date_pass_free_genders';

select pg_temp.member(w, p, g::public.gender) from (values
  ('asha', '+919800008001', 'woman'), ('ravi', '+919800008002', 'man'),
  ('mira', '+919800008003', 'woman'), ('kiran', '+919800008004', 'man'),
  ('devi', '+919800008005', 'woman'), ('omar', '+919800008006', 'man')) as x(w, p, g);
select pg_temp.keep('support', tests.create_staff('sup800@test.invalid', 'support'));

with v as (
  insert into public.venues (name, city_code, area_id, address, location, first_date_menu)
  select 'Text Cafe', 'blr', a.id, '1 Text Road',
    extensions.st_setsrid(extensions.st_makepoint(77.64, 12.97), 4326)::extensions.geography,
    'Two coffees'
  from public.areas a where a.city_code = 'blr' and a.name = 'Indiranagar' returning id
)
insert into public.venue_slots (venue_id, starts_at, capacity)
select v.id, (((now() at time zone 'Asia/Kolkata')::date + d) + t) at time zone 'Asia/Kolkata', 9
from v, generate_series(2, 6) d, unnest(array[time '11:00', time '19:00']) t;

---------------------------------------------------------------------------
-- A time held: the other is asked to finish, and told by when
---------------------------------------------------------------------------
select pg_temp.match('d', 'ravi', 'asha');
select pg_temp.book('ravi', 'd');
select is(pg_temp.waiting('asha'), 'booking_due', 'a held time is texted as something to finish');
select ok((select body ~ '^Mila: your date time is held\. Finish booking in Mila by \S.* or it is released\.$'
    and body !~* 'ravi' from public.notifications
  where user_id = pg_temp.t('asha') and kind = 'booking_due'),
  'with the time she has, and no name');
select is((select x #>> '{sms,variables,deadline}' from jsonb_array_elements(pg_temp.claim('asha')) x
    where x ->> 'kind' = 'booking_due'),
  (select public.text_when(held_until) from public.dates where id = pg_temp.t('d')),
  'the variable of the template is the deadline');

---------------------------------------------------------------------------
-- She confirms and he has to pay: he is told, at once
---------------------------------------------------------------------------
select is(pg_temp.book('asha', 'd') #>> '{needs_payment}', 'false', 'nothing for her to pay');
select is((select channel || ' ' || route || ' ' || (scheduled_for <= now())::text
    from public.notifications where user_id = pg_temp.t('ravi') and kind = 'payment_due'),
  'push /dates/book/' || pg_temp.t('d_intro') || ' true', 'the payer is told to pay');
select is(pg_temp.waiting('ravi'), 'booking_due', 'and by text, which does not wait for morning');
select is((select count(*)::int from public.notifications
   where user_id = pg_temp.t('ravi') and kind = 'booking_due' and scheduled_for > now()), 0,
  'whatever the hour');
-- Hers is dealt with: it is not sent.
select is(pg_temp.claimed_texts('asha'), 'none', 'a text about a finished step is dropped');

---------------------------------------------------------------------------
-- Paid: one text that says when
---------------------------------------------------------------------------
select public.confirm_booking(pg_temp.t('d'));
select is(pg_temp.claimed_texts('ravi'), 'date_set', 'the pay reminder goes, the date text stays');
select ok((select body = 'Mila: your date is ' || public.text_when(s.starts_at)
      || ' at Text Cafe. Open Mila for details.'
    from public.notifications n, public.venue_slots s
    where n.user_id = pg_temp.t('ravi') and n.kind = 'date_set' and s.id = pg_temp.t('d_s1')),
  'with the day, the time and the place');
select pg_temp.sent('ravi');
select public.tell_date(pg_temp.t('d'), pg_temp.t('ravi'), 'date_reminder', 'soon-800', true);
select is(pg_temp.texts('ravi', 'date_set'), 1, 'the same words are not sent twice in an hour');
update public.notifications set sent_at = now() - interval '2 hours'
where user_id = pg_temp.t('ravi') and kind = 'date_set';
select public.tell_date(pg_temp.t('d'), pg_temp.t('ravi'), 'date_reminder', 'later-800', true);
select is(pg_temp.texts('ravi', 'date_set'), 2, 'a later reminder is its own');

---------------------------------------------------------------------------
-- A match reads as good news; other news as news
---------------------------------------------------------------------------
select pg_temp.match('m', 'kiran', 'mira');
select public.enqueue_notification(pg_temp.t('mira'), 'intro_mutual',
  jsonb_build_object('intro_id', pg_temp.t('m_intro'), 'name', 'Kiran'));
select public.enqueue_notification(pg_temp.t('mira'), 'slots_ready',
  jsonb_build_object('intro_id', pg_temp.t('m_intro'), 'name', 'Kiran'));
select is((select string_agg(body, ' | ') from public.notifications
    where user_id = pg_temp.t('mira') and channel = 'sms'),
  'Mila: your date needs a time. Open Mila to pick one.', 'said once');
select public.enqueue_notification(pg_temp.t('mira'), 'photo_rejected');
select public.enqueue_notification(pg_temp.t('mira'), 'prompt_rejected');
select is((select string_agg(body, ' | ') from public.notifications
    where user_id = pg_temp.t('mira') and kind = 'action_needed'),
  'Mila: there is an update for you. Open Mila to see it.', 'one, and it does not alarm');
select public.enqueue_notification(pg_temp.t('mira'), 'account_suspended');
select is(pg_temp.texts('mira', 'action_needed'), 2, 'a suspension is never folded into another');
-- Once she has read them in the app, there is nothing to text about.
select pg_temp.run('mira', 'select public.mark_notifications_read()');
select is(pg_temp.claimed_texts('mira'), 'pick_time',
  'what was read is dropped; the date still needs a time');

---------------------------------------------------------------------------
-- A message read in time gives the day back
---------------------------------------------------------------------------
select pg_temp.keep('conv', (pg_temp.call('asha',
  format('select public.get_date(%L)', pg_temp.t('d'))) ->> 'conversation_id')::uuid);
select pg_temp.sent('asha');
select public.enqueue_notification(pg_temp.t('asha'), 'new_message', jsonb_build_object(
  'name', 'Ravi', 'conversation_id', pg_temp.t('conv'), 'date_id', pg_temp.t('d'), 'dedupe', 'm1'));
select is(pg_temp.waiting('asha'), 'message_waiting', 'a message is texted');
select pg_temp.run('asha', format('select public.mark_read(%L)', pg_temp.t('conv')));
select public.enqueue_notification(pg_temp.t('asha'), 'new_message', jsonb_build_object(
  'name', 'Ravi', 'conversation_id', pg_temp.t('conv'), 'date_id', pg_temp.t('d'), 'dedupe', 'm2'));
select is(pg_temp.waiting('asha'), 'message_waiting',
  'and so is the next one that day, the first having been read unsent');

---------------------------------------------------------------------------
-- A person's reply is never swallowed, and an acknowledgement is not texted
---------------------------------------------------------------------------
select pg_temp.keep('ref', null);
select set_config('t.ref', pg_temp.call('devi',
  $$select public.contact_support('help', 'My photos will not upload at all.')$$)
  ->> 'reference', true);
select is(pg_temp.waiting('devi'), 'none', 'no text for having just written to us');
-- A chat message's text is already waiting.
select public.enqueue_notification(pg_temp.t('devi'), 'new_message',
  '{"name": "Omar", "conversation_id": "c", "date_id": "d", "dedupe": "x"}');
select pg_temp.run('support', format('select public.admin_support_reply(%L, %L, false, 0)',
  (select id from public.support_requests where reference = current_setting('t.ref')),
  'Which phone are you using?'));
select is(pg_temp.texts('devi', 'message_waiting'), 2,
  'the reply has its own text beside the chat one');
select is((select public.reply_delivery(pg_temp.t('devi'), r.id) ->> 'text'
    from public.support_replies r), 'waiting', 'staff see that a text is on its way');
select pg_temp.sent_staff('devi');
select is((select public.reply_delivery(pg_temp.t('devi'), r.id) ->> 'text'
    from public.support_replies r), 'sent', 'and that it went');
select public.enqueue_notification(pg_temp.t('devi'), 'staff_message',
  '{"text": "Please try again now.", "dedupe": "second-800"}');
select is(pg_temp.texts('devi', 'message_waiting'), 3, 'a second message the same day is texted too');
select pg_temp.run('devi', 'select public.mark_notifications_read()');
select is(pg_temp.claimed_texts('devi'), 'message_waiting',
  'the one about what she read is dropped, the chat one is not');

---------------------------------------------------------------------------
-- An event's change is not texted once the event is off
---------------------------------------------------------------------------
with p as (
  insert into public.partners (name, city_code, kind, contact_email)
  values ('Text Club', 'blr', 'run_club', 'club800@test.invalid')
  returning id
), e as (
  insert into public.events (partner_id, city_code, title, starts_at, ends_at, capacity)
  select p.id, 'blr', 'Sunday Run', now() + interval '5 days',
    now() + interval '5 days 2 hours', 10 from p returning id
)
select pg_temp.keep('event', e.id) from e;
select public.enqueue_notification(pg_temp.t('omar'), 'event_changed',
  jsonb_build_object('event_id', pg_temp.t('event'), 'title', 'Sunday Run'));
select is(pg_temp.waiting('omar'), 'action_needed', 'a change is texted');
update public.events set cancelled_at = now() where id = pg_temp.t('event');
select is(pg_temp.claimed_texts('omar'), 'none', 'not after it is called off');

---------------------------------------------------------------------------
-- Holding a time and letting it go doesn't text the other again and again
---------------------------------------------------------------------------
select pg_temp.member('nila', '+919800008007', 'woman');
select pg_temp.member('dev', '+919800008008', 'man');
select pg_temp.match('h', 'dev', 'nila');

create function pg_temp.hold(p_who text) returns void language plpgsql as $$
declare v_slot uuid := (select offered_slot_ids[1] from public.dates where id = pg_temp.t('h'));
begin
  perform pg_temp.run(p_who, format('select public.book_date(%L, %L)', pg_temp.t('h'), v_slot));
end $$;
create function pg_temp.release(p_who text) returns text language plpgsql as $$
begin
  perform pg_temp.run(p_who, format('select public.release_slot(%L)', pg_temp.t('h')));
  return 'gone';
exception when sqlstate 'P0001' then
  return sqlerrm;
end $$;
-- The deadline the text to nila names, and the one that holds now.
create function pg_temp.named_deadline() returns boolean language sql as $$
  select n.payload ->> 'deadline' = public.text_when(d.held_until)
    and position(public.text_when(d.held_until) in n.body) > 0
  from public.notifications n, public.dates d
  where n.user_id = pg_temp.t('nila') and n.kind = 'booking_due' and n.sent_at is null
    and d.id = pg_temp.t('h');
$$;

select pg_temp.hold('dev');
select is(pg_temp.texts('nila', 'booking_due'), 1, 'a held time is texted');
update public.app_config set value = '20' where key = 'slot_hold_hours';
select is(pg_temp.release('dev'), 'gone', 'let go');
select pg_temp.hold('dev');
select is(pg_temp.texts('nila', 'booking_due'), 1,
  'a new hold in the same hour is not another text, whatever its deadline');
select ok(pg_temp.named_deadline(), 'the one waiting names the newest deadline');
select pg_temp.sent('nila');
select pg_temp.release('dev');
select pg_temp.hold('dev');
select is(pg_temp.texts('nila', 'booking_due'), 1, 'nor once the first has gone');
update public.notifications set sent_at = now() - interval '61 minutes'
where user_id = pg_temp.t('nila') and kind = 'booking_due';
select pg_temp.release('dev');
select pg_temp.hold('dev');
select is(pg_temp.texts('nila', 'booking_due'), 2, 'an hour later it is news again');

-- "Pay now" is its own: a notice that a time was held doesn't swallow it.
select pg_temp.run('nila', format('select public.book_date(%L, %L)', pg_temp.t('h'),
  (select slot_id from public.dates where id = pg_temp.t('h'))));
select is((select payer_id from public.dates where id = pg_temp.t('h')), pg_temp.t('dev'),
  'dev is to pay');
select is(pg_temp.texts('dev', 'booking_due'), 1, 'and is told to');
select public.tell_date(pg_temp.t('h'), pg_temp.t('nila'), 'payment_due', 'pay-800', true);
select is(pg_temp.texts('nila', 'booking_due'), 3, 'a demand to pay after a hold is texted');
select public.tell_date(pg_temp.t('h'), pg_temp.t('nila'), 'payment_due', 'pay-800-again', true);
select public.tell_date(pg_temp.t('h'), pg_temp.t('nila'), 'slot_held', 'held-800', true);
select is(pg_temp.texts('nila', 'booking_due'), 3, 'and then neither is repeated');

-- Letting go has a daily limit, far above what arranging a date takes.
create function pg_temp.again() returns text language plpgsql as $$
declare v_released text := pg_temp.release('dev');
begin
  perform pg_temp.hold('dev');
  return v_released;
end $$;
select is((select string_agg(pg_temp.again(), ' ') from generate_series(1, 7)),
  'gone gone gone gone gone gone gone', 'ten times in a day');
select is(pg_temp.release('dev'), 'release_limit', 'not an eleventh');
select is(pg_temp.release('nila'), 'gone', 'the other can still let it go');

select * from finish();
rollback;
