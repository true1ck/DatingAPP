-- Members whose phone takes no push hear of what needs them by text: once a day
-- where it repeats, outside quiet hours, as their settings allow, and without
-- saying who it is about.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

create function pg_temp.at(p_time text) returns timestamptz language sql as $$
  select (p_time::timestamp) at time zone 'Asia/Kolkata';
$$;

-- "kind hh:mm" of the texts queued for someone, oldest first.
create function pg_temp.texts(p_who text) returns text language sql as $$
  select coalesce(string_agg(kind || ' ' || to_char(scheduled_for at time zone 'Asia/Kolkata',
    'DD HH24:MI'), ', ' order by scheduled_for, kind), 'none')
  from public.notifications where user_id = pg_temp.t(p_who) and channel = 'sms';
$$;

create function pg_temp.tell(p_who text, p_kind text, p_at text, p_payload jsonb default '{}',
  p_urgent boolean default false) returns uuid language sql as $$
  select public.enqueue_notification(pg_temp.t(p_who), p_kind, p_payload, 'push', pg_temp.at(p_at),
    p_urgent);
$$;

select set_config('t.web', tests.create_member('919800004301', 'active')::text, true);
select set_config('t.phone', tests.create_member('919800004302', 'active')::text, true);
select set_config('t.quiet', tests.create_member('919800004303', 'active')::text, true);
insert into public.devices (fcm_token, user_id, platform, app_version)
values ('texts-token', pg_temp.t('phone'), 'android', '1.0.0');
-- The introduction the texts are about, still unanswered.
select tests.create_intro(pg_temp.t('web'),
  tests.create_member('919800004304', 'active', 'man'));

select pg_temp.tell(w, 'weekly_drop', '2027-03-04 20:00') from unnest(array['web', 'phone']) w;
select pg_temp.tell('web', 'weekly_drop', '2027-03-04 20:00');
select is(pg_temp.texts('web'), 'intro_waiting 04 20:00',
  'no push can reach them: one text a day for introductions');
select is(pg_temp.texts('phone'), 'none', 'a phone that takes pushes gets no text');

select pg_temp.tell('web', 'date_booked', '2027-03-05 23:15', '{"date_id": "d1"}', true);
select pg_temp.tell('web', 'slot_held', '2027-03-05 12:00', '{"intro_id": "i1", "name": "Ravi"}');
select is(pg_temp.texts('web'),
  'intro_waiting 04 20:00, booking_due 05 12:00, date_set 06 08:00',
  'each thing to do is texted, and never in quiet hours');
select is(
  (select count(*)::int from public.notifications
   where user_id = pg_temp.t('web') and channel = 'sms' and (title || body) ~* 'ravi'),
  0, 'no text names the other person');

-- Critical notices have their own fallback; reminders switched off stay off.
update public.notification_settings set reminders = false where user_id = pg_temp.t('quiet');
select pg_temp.tell('quiet', 'date_changed', '2027-03-05 12:00', '{"date_id": "d1"}');
select pg_temp.tell('quiet', 'date_reminder', '2027-03-05 12:00', '{"date_id": "d1"}');
select pg_temp.tell('quiet', 'no_strong_match', '2027-03-05 12:00');
select is(pg_temp.texts('quiet'), 'none',
  'nothing for critical notices, switched-off reminders or news that can wait');

-- Messages: once a day, and not once read.
select pg_temp.tell('web', 'new_message', '2027-03-07 12:00',
  '{"name": "Ravi", "conversation_id": "c1", "date_id": "d1", "dedupe": "m1"}');
select pg_temp.tell('web', 'new_message', '2027-03-07 15:00',
  '{"name": "Ravi", "conversation_id": "c1", "date_id": "d1", "dedupe": "m2"}');
select is((select count(*)::int from public.notifications
   where user_id = pg_temp.t('web') and kind = 'message_waiting'), 1, 'one text a day for messages');

-- What push-send gets: an ordinary SMS row with its registered template.
update public.notification_templates set dlt_template_id = 'dlt-intro'
where kind = 'intro_waiting';
update public.notifications set scheduled_for = now() where kind = 'intro_waiting';
select is(
  (select jsonb_build_object('channel', x ->> 'channel', 'body', x ->> 'body',
     'template', x #>> '{sms,template_id}', 'phone', x #>> '{sms,phone}')
   from jsonb_array_elements(public.claim_push(100)) x
   where x ->> 'kind' = 'intro_waiting' and x ->> 'user_id' = current_setting('t.web')),
  jsonb_build_object('channel', 'sms', 'template', 'dlt-intro', 'phone', '+919800004301',
    'body', 'Mila: an introduction is waiting for your answer. Open Mila to see it before it closes.'),
  'sent as a text');

-- The list in the app is unchanged: texts are not a second copy of it.
select tests.authenticate(pg_temp.t('web'));
select is((select count(*)::int from jsonb_array_elements(public.get_notifications()) x
   where x ->> 'kind' in ('intro_waiting', 'action_needed', 'message_waiting')), 0,
  'texts do not show in Updates');
select tests.as_postgres();

select * from finish();
rollback;
