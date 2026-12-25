-- WP2: templates, quiet hours, opt-outs, the member's list, devices, the outbox
-- and signed scheduled calls.
begin;
select no_plan();

create function pg_temp.member(p_phone text, p_gender public.gender default 'woman')
returns uuid language sql as $$
  select tests.create_member(p_phone, 'active', p_gender);
$$;

create function pg_temp.note(p_user uuid, p_kind text, p_payload jsonb default '{}',
  p_channel public.notif_channel default 'push',
  p_at timestamptz default '2027-03-10 12:00+05:30', p_urgent boolean default false
) returns public.notifications language plpgsql as $$
declare v_id uuid; v_row public.notifications;
begin
  v_id := public.enqueue_notification(p_user, p_kind, p_payload, p_channel, p_at, p_urgent);
  select * into v_row from public.notifications where id = v_id;
  return v_row;
end $$;

select set_config('t.asha', pg_temp.member('+919900000001')::text, true);
select set_config('t.ravi', pg_temp.member('+919900000002', 'man')::text, true);
delete from public.notifications;

---------------------------------------------------------------------------
-- Templates
---------------------------------------------------------------------------
-- Every kind in docs/api.md.
select is(
  (select coalesce(string_agg(k, ', '), 'none') from unnest(array[
    'verified', 'verification_failed', 'profile_approved', 'profile_changes', 'photo_rejected',
    'prompt_rejected', 'waitlist_admitted', 'weekly_drop', 'event_match', 'no_strong_match',
    'musts_too_narrow', 'intro_reminder', 'intro_mutual', 'slot_held', 'slot_released',
    'booking_lapsed', 'slots_ready', 'date_booked', 'date_changed', 'date_cancelled',
    'payment_refunded', 'date_reminder', 'checkin_due', 'checkin_followup', 'feedback_due',
    'new_message', 'event_reminder', 'event_spot', 'event_cancelled', 'picks_open',
    'paused_for_inactivity', 'report_update', 'staff_message', 'account_erase_notice',
    'export_ready', 'booking_expired', 'notice_changed']) as k
   where not exists (select 1 from public.notification_templates t
                     where t.kind = k and t.channel = 'push')),
  'none', 'every kind has a template');
select is(
  (select string_agg(kind, ',' order by kind) from public.notification_templates
   where channel = 'push' and critical),
  'account_erase_notice,checkin_followup,date_cancelled,date_changed,event_cancelled,'
    || 'profile_approved,verification_failed,verified,waitlist_admitted', 'the critical kinds');
select is(
  (select coalesce(string_agg(t.kind, ', '), 'none') from public.notification_templates t
   where t.channel = 'push' and (t.critical or t.kind = 'checkin_due')
     and not exists (select 1 from public.notification_templates s
                     where s.kind = t.kind and s.channel = 'sms')),
  'none', 'each of them has a text message to register');

with filled as (
  select t.kind, public.render_text(t.title || ' ' || t.body || ' ' || coalesce(t.route, ''),
    '{"name":"Priya","time":"Saturday 8 PM","title":"Sunday Run","intro_id":"i",
      "date_id":"d","event_id":"e"}'::jsonb) as text
  from public.notification_templates t
)
select is((select coalesce(string_agg(kind, ','), 'none') from filled where text ~ '[{}]'), 'none',
  'no placeholder is left in any of them');
select is(public.render_text('Meet {name} at {time}.', '{"name":"Asha"}'), 'Meet Asha at .',
  'a missing value leaves no braces behind');

select is((pg_temp.note(current_setting('t.asha')::uuid, 'intro_reminder',
    '{"intro_id":"abc","name":"Ravi","time":"Friday 8 PM"}')).title,
  'Your introduction to Ravi is closing', 'the title is filled in');
select is((select route from public.notifications where kind = 'intro_reminder'), '/intros/abc',
  'and the route');
select is((pg_temp.note(current_setting('t.asha')::uuid, 'date_booked')).route, '/you/updates',
  'a route with a gap opens the list instead');
select is((pg_temp.note(current_setting('t.asha')::uuid, 'something_new')).body,
  'You have an update.', 'an unknown kind still says something');

---------------------------------------------------------------------------
-- Quiet hours: 22:00 to 08:00 IST
---------------------------------------------------------------------------
select is(
  (select string_agg(to_char((pg_temp.note(current_setting('t.asha')::uuid, 'weekly_drop', '{}',
      'push', t::timestamptz)).scheduled_for at time zone 'Asia/Kolkata', 'DD HH24:MI'), ', '
      order by n)
   from unnest(array['2027-03-10 21:59+05:30', '2027-03-10 22:00+05:30',
     '2027-03-11 07:59+05:30', '2027-03-11 08:00+05:30']) with ordinality as x(t, n)),
  '10 21:59, 11 08:00, 11 08:00, 11 08:00', 'late messages wait for the morning');
select is((pg_temp.note(current_setting('t.asha')::uuid, 'checkin_due', '{"date_id":"d"}', 'push',
    '2027-03-10 23:30+05:30')).scheduled_for, '2027-03-10 23:30+05:30'::timestamptz,
  'a safety check-in never waits');
select is((pg_temp.note(current_setting('t.asha')::uuid, 'no_strong_match', '{}', 'in_app',
    '2027-03-10 23:30+05:30')).scheduled_for, '2027-03-10 23:30+05:30'::timestamptz,
  'nor does the list');
select is((pg_temp.note(current_setting('t.asha')::uuid, 'date_changed', '{"date_id":"d"}', 'push',
    '2027-03-10 23:30+05:30', true)).scheduled_for, '2027-03-10 23:30+05:30'::timestamptz,
  'nor what the caller marks urgent');

---------------------------------------------------------------------------
-- Opt-outs, repeats and what is critical
---------------------------------------------------------------------------
update public.notification_settings set reminders = false, events = false
where user_id = current_setting('t.asha')::uuid;
select is((pg_temp.note(current_setting('t.asha')::uuid, 'date_reminder', '{"date_id":"d"}'))
  .channel::text, 'in_app', 'reminders off: in the list only');
select is((pg_temp.note(current_setting('t.asha')::uuid, 'event_reminder', '{"event_id":"e"}'))
  .channel::text, 'in_app', 'event notices off too');
select is((pg_temp.note(current_setting('t.asha')::uuid, 'checkin_due', '{"date_id":"d"}'))
  .channel::text, 'push', 'safety check-ins have no switch');
select is((pg_temp.note(current_setting('t.ravi')::uuid, 'date_reminder', '{"date_id":"d"}'))
  .channel::text, 'push', 'one member''s choice is their own');

select is(
  public.enqueue_notification(current_setting('t.ravi')::uuid, 'weekly_drop', '{"dedupe":"w1"}'),
  public.enqueue_notification(current_setting('t.ravi')::uuid, 'weekly_drop', '{"dedupe":"w1"}'),
  'a repeat returns the first row');
select is((select count(*)::int from public.notifications
  where dedupe_key like '%:weekly_drop:w1'), 1, 'and adds none');
select isnt(
  public.enqueue_notification(current_setting('t.asha')::uuid, 'weekly_drop', '{"dedupe":"w1"}'),
  public.enqueue_notification(current_setting('t.ravi')::uuid, 'weekly_drop', '{"dedupe":"w1"}'),
  'the key is per member');
select ok((pg_temp.note(current_setting('t.ravi')::uuid, 'checkin_due',
  '{"date_id":"d","critical":true}')).critical, 'a second check-in can be made critical');
select ok(not (pg_temp.note(current_setting('t.ravi')::uuid, 'checkin_due',
  '{"date_id":"d"}')).critical, 'the first is not');

---------------------------------------------------------------------------
-- The member's list
---------------------------------------------------------------------------
delete from public.notifications;
select pg_temp.note(current_setting('t.asha')::uuid, 'verified', '{}', 'push',
  now() - interval '3 hours', true);
select pg_temp.note(current_setting('t.asha')::uuid, 'no_strong_match', '{}', 'in_app',
  now() - interval '2 hours');
select pg_temp.note(current_setting('t.asha')::uuid, 'weekly_drop', '{}', 'push',
  now() - interval '1 hour', true);
select pg_temp.note(current_setting('t.asha')::uuid, 'weekly_drop', '{}', 'push',
  now() + interval '1 hour', true);
select pg_temp.note(current_setting('t.asha')::uuid, 'new_message', '{"name":"Ravi"}', 'push',
  now() - interval '1 minute', true);
select pg_temp.note(current_setting('t.asha')::uuid, 'date_cancelled', '{}', 'sms',
  now() - interval '1 minute', true);
select pg_temp.note(current_setting('t.asha')::uuid, 'date_booked', '{}', 'email',
  now() - interval '1 minute', true);
select pg_temp.note(current_setting('t.ravi')::uuid, 'verified', '{}', 'push',
  now() - interval '1 minute', true);

select tests.authenticate(current_setting('t.asha')::uuid);
select is((select string_agg(n ->> 'kind', ',') from jsonb_array_elements(
    public.get_notifications()) as n), 'weekly_drop,no_strong_match,verified',
  'newest first: due, own, and no delivery-only or chat rows');
select ok(public.get_notifications() -> 0 ?& array['id', 'kind', 'title', 'body', 'route', 'at',
  'read'], 'with what the app shows');
select is(jsonb_array_length(public.get_notifications(page_size => 2)), 2, 'in pages');
select is((select string_agg(n ->> 'kind', ',') from jsonb_array_elements(
    public.get_notifications((public.get_notifications(page_size => 2) -> 1 ->> 'at')::timestamptz))
    as n), 'verified', 'the next page follows the last one');
select throws_ok('select * from public.notifications', '42501', null,
  'the table itself is closed');
select throws_ok($$ update public.notifications set read_at = now() $$, '42501', null,
  'to writes as well');
select is(public.mark_notifications_read(array[
    (public.get_notifications() -> 0 ->> 'id')::uuid]) ->> 'unread', '2', 'marking one');
select is(public.get_notifications() -> 0 ->> 'read', 'true', 'shows it read');
select is(public.mark_notifications_read() ->> 'unread', '0', 'marking all');
select tests.as_postgres();
select is((select count(*)::int from public.notifications
  where user_id = current_setting('t.ravi')::uuid and read_at is not null), 0,
  'never someone else''s');

-- Rows made at one instant are not split across pages.
delete from public.notifications;
select pg_temp.note(current_setting('t.asha')::uuid, 'verified', '{}', 'push',
  now() - interval '1 hour', true) from generate_series(1, 3);
select pg_temp.note(current_setting('t.asha')::uuid, 'verified', '{}', 'push',
  now() - interval '2 hours', true);
select tests.authenticate(current_setting('t.asha')::uuid);
select is(jsonb_array_length(public.get_notifications(page_size => 2)), 3,
  'ties stay together');
select tests.as_postgres();

---------------------------------------------------------------------------
-- Settings and devices
---------------------------------------------------------------------------
select tests.authenticate(current_setting('t.ravi')::uuid);
select is((select count(*)::int from public.notification_settings), 1,
  'every member has a row, and reads only their own');
select lives_ok($$ update public.notification_settings set reminders = false $$,
  'and can switch reminders off');
select throws_ok($$ update public.notification_settings set user_id = gen_random_uuid() $$,
  '42501', null, 'but not hand the row to someone else');
select throws_ok($$ insert into public.notification_settings (user_id) values (auth.uid()) $$,
  '42501', null, 'or add rows');
select public.register_device(repeat('r', 40), 'android', '1.0.0');
select tests.authenticate(current_setting('t.asha')::uuid);
select is((select reminders from public.notification_settings), false,
  'another member''s switch is theirs');
select public.register_device(repeat('a', 40), 'ios', '1.0.0');
select lives_ok($$ select public.unregister_device(repeat('r', 40)) $$,
  'unregistering a token that isn''t yours does nothing');
select tests.as_postgres();
select is((select count(*)::int from public.devices), 2, 'so it is still there');
select tests.authenticate(current_setting('t.asha')::uuid);
select public.unregister_device(repeat('a', 40));
select tests.as_postgres();
select is((select count(*)::int from public.devices
  where user_id = current_setting('t.asha')::uuid), 0, 'your own goes');
select tests.anonymous();
select throws_ok($$ select public.get_notifications() $$, '42501', null, 'signed out: nothing');
select throws_ok($$ select public.unregister_device('x') $$, '42501', null, 'nothing to remove');
select tests.as_postgres();

---------------------------------------------------------------------------
-- The outbox
---------------------------------------------------------------------------
delete from public.notifications;
update public.notification_templates set dlt_template_id = 'tpl-cancelled'
where kind = 'date_cancelled' and channel = 'sms';
insert into public.devices (user_id, fcm_token, platform)
values (current_setting('t.asha')::uuid, repeat('1', 40), 'android'),
       (current_setting('t.asha')::uuid, repeat('2', 40), 'ios');
select set_config('t.plain', (pg_temp.note(current_setting('t.asha')::uuid, 'weekly_drop', '{}',
  'push', now(), true)).id::text, true);
select set_config('t.critical', (pg_temp.note(current_setting('t.ravi')::uuid, 'date_cancelled',
  '{"date_id":"d","time":"today 8 PM"}', 'push', now(), true)).id::text, true);
select pg_temp.note(current_setting('t.asha')::uuid, 'weekly_drop', '{}', 'push',
  now() + interval '1 hour', true);
select pg_temp.note(current_setting('t.asha')::uuid, 'no_strong_match', '{}', 'in_app', now());

select set_config('t.claim', public.claim_push()::text, true);
select is(jsonb_array_length(current_setting('t.claim')::jsonb), 2, 'what is due, once');
select is(current_setting('t.claim')::jsonb #>> '{0,id}', current_setting('t.critical'),
  'critical first');
select is(jsonb_array_length(current_setting('t.claim')::jsonb -> 1 -> 'devices'), 2,
  'with the member''s phones');
select is(current_setting('t.claim')::jsonb #> '{0,sms}',
  jsonb_build_object('phone', '+919900000002', 'template_id', 'tpl-cancelled', 'variables',
    '{"time": "today 8 PM"}'::jsonb), 'and what a text message would need');
select is(current_setting('t.claim')::jsonb #> '{1,sms}', 'null'::jsonb,
  'only for what may become one');
select is(public.claim_push(), '[]'::jsonb, 'a claimed row is left alone');
update public.notifications set claimed_at = now() - interval '4 minutes'
where id = current_setting('t.plain')::uuid;
select is(public.claim_push() #>> '{0,id}', current_setting('t.plain'),
  'until the claim expires, as after a sender died');
select is((select attempts from public.notifications where id = current_setting('t.plain')::uuid),
  2, 'counting each try');

-- Retries back off: 1, 5, 15, 60 minutes, and the fifth failure is the end.
create function pg_temp.fail(p_id text, p_extra jsonb default '{}') returns text
language plpgsql as $$
declare v_row public.notifications;
begin
  perform public.record_sends(jsonb_build_array(jsonb_build_object(
    'id', p_id, 'result', 'retry', 'error', 'push_503') || p_extra));
  select * into v_row from public.notifications where id = p_id::uuid;
  return coalesce(round(extract(epoch from v_row.next_attempt_at - now()) / 60)::text,
    'end:' || v_row.error);
end $$;
select is(pg_temp.fail(current_setting('t.plain')), '5', 'the second failure waits five minutes');
update public.notifications set attempts = 1 where id = current_setting('t.plain')::uuid;
select is(pg_temp.fail(current_setting('t.plain')), '1', 'the first waits one');
update public.notifications set attempts = 3 where id = current_setting('t.plain')::uuid;
select is(pg_temp.fail(current_setting('t.plain')), '15', 'the third fifteen');
update public.notifications set attempts = 4 where id = current_setting('t.plain')::uuid;
select is(pg_temp.fail(current_setting('t.plain')), '60', 'the fourth an hour');
select is(public.claim_push(), '[]'::jsonb, 'nothing is due before then');
update public.notifications set attempts = 5 where id = current_setting('t.plain')::uuid;
select is(pg_temp.fail(current_setting('t.plain')), 'end:push_503', 'then it stops trying');
select isnt((select sent_at from public.notifications where id = current_setting('t.plain')::uuid),
  null, 'and leaves the row in the list');

select public.record_sends(jsonb_build_array(jsonb_build_object('id', current_setting('t.critical'),
  'result', 'done', 'fallback', true, 'dead_tokens', jsonb_build_array(repeat('2', 40)))));
select ok((select sent_at is not null and fallback_sent_at is not null and error is null
  from public.notifications where id = current_setting('t.critical')::uuid),
  'a fallback is recorded');
select is((select count(*)::int from public.devices where fcm_token = repeat('2', 40)), 0,
  'a dead token is removed');
select public.record_sends(jsonb_build_array(jsonb_build_object('id', current_setting('t.critical'),
  'result', 'retry', 'error', 'late')));
select is((select error from public.notifications where id = current_setting('t.critical')::uuid),
  null, 'a late report can''t reopen a row');

select public.record_sends(jsonb_build_array(
  jsonb_build_object('id', gen_random_uuid(), 'result', 'done', 'error', 'sms_no_template'),
  jsonb_build_object('id', gen_random_uuid(), 'result', 'retry', 'error', 'push_auth_failed')));
select public.record_sends(jsonb_build_array(
  jsonb_build_object('id', gen_random_uuid(), 'result', 'done', 'error', 'sms_not_configured')));
select is((select string_agg(kind, ',' order by kind) from public.ops_alerts
  where kind in ('sms_fallback_off', 'push_auth_failed') and resolved_at is null),
  'push_auth_failed,sms_fallback_off', 'broken delivery raises one alert each');

-- Days-old news is not pushed.
delete from public.notifications;
select pg_temp.note(current_setting('t.asha')::uuid, 'weekly_drop', '{}', 'push',
  now() - interval '25 hours', true);
select pg_temp.note(current_setting('t.asha')::uuid, 'date_cancelled', '{}', 'push',
  now() - interval '25 hours', true);
select is((select string_agg(c ->> 'kind', ',') from jsonb_array_elements(public.claim_push())
  as c), 'date_cancelled', 'but a cancellation still is');
select is((select error from public.notifications where kind = 'weekly_drop'), 'stale',
  'the rest is marked and left');

-- Test numbers get no real SMS.
delete from public.notifications;
select set_config('t.tester', pg_temp.member('+910000090001')::text, true);
select pg_temp.note(current_setting('t.tester')::uuid, 'date_cancelled', '{}', 'push', now(), true);
select is(public.claim_push() #>> '{0,sms,phone}', null, 'none in production');
update public.notifications set claimed_at = null;
select set_config('mila.env', 'local', true);
select is(public.claim_push() #>> '{0,sms,phone}', '+910000090001', 'the stand-in gets it locally');
select set_config('mila.env', '', true);

-- Email
delete from public.notifications;
update public.private_details set email = 'asha@example.test'
where user_id = current_setting('t.asha')::uuid;
select pg_temp.note(current_setting('t.asha')::uuid, 'date_booked', '{}', 'email', now(), true);
select pg_temp.note(current_setting('t.ravi')::uuid, 'date_booked', '{}', 'email', now(), true);
select set_config('t.mail', public.claim_emails()::text, true);
select is((select string_agg(coalesce(m ->> 'email', 'none'), ',' order by m ->> 'email')
  from jsonb_array_elements(current_setting('t.mail')::jsonb) as m), 'asha@example.test,none',
  'the address they gave, or none');
select is(public.claim_emails(), '[]'::jsonb, 'claimed like the rest');
select is(public.claim_push(), '[]'::jsonb, 'and never pushed');

---------------------------------------------------------------------------
-- No member's words in any notification
---------------------------------------------------------------------------
delete from public.notifications;
select set_config('t.intro', tests.create_intro(current_setting('t.asha')::uuid,
  current_setting('t.ravi')::uuid)::text, true);
update public.introductions set expires_at = now() + interval '20 hours'
where id = current_setting('t.intro')::uuid;
select tests.authenticate(current_setting('t.ravi')::uuid);
select public.respond_to_intro(current_setting('t.intro')::uuid, 'yes',
  note => 'Zanzibar pineapple secret');
select tests.as_postgres();
select public.send_intro_reminders();
select tests.authenticate(current_setting('t.asha')::uuid);
select public.respond_to_intro(current_setting('t.intro')::uuid, 'yes',
  note => 'Quokka marmalade secret');
select tests.as_postgres();
select ok((select count(*) from public.notifications) >= 3, 'there were notifications');
select is((select count(*)::int from public.notifications n
  where concat_ws(' ', n.title, n.body, n.route, n.payload::text) ~* 'secret|note a|note b'), 0,
  'none carries a note or message');

---------------------------------------------------------------------------
-- Access and scheduled calls
---------------------------------------------------------------------------
select ok(not has_function_privilege('authenticated', f, 'execute'), f || ' is server only')
from unnest(array['public.claim_push(int)', 'public.record_sends(jsonb)',
  'public.claim_emails(int)', 'public.render_text(text, jsonb)',
  'public.enqueue_notification(uuid, text, jsonb, public.notif_channel, timestamptz, boolean)',
  'public.invoke_edge_function(text, jsonb)']) as f;
-- As the engine does it (services/engine/mila_engine/writer.py).
grant mila_engine to postgres with set true;
delete from public.notifications;
set local role mila_engine;
select public.enqueue_notification(current_setting('t.asha')::uuid, 'musts_too_narrow', '{}',
  'in_app');
reset role;
select is((select channel::text || ':' || title || ':' || route from public.notifications),
  'in_app:Your must-haves are very narrow:/you/preferences', 'the engine can still tell a member');

delete from vault.secrets where name in ('project_url', 'cron_secret');
select vault.create_secret('http://functions.test.invalid', 'project_url');
select vault.create_secret('unit-test-cron-secret', 'cron_secret');
select public.invoke_edge_function('push-send', '{"a": 1}');
select set_config('t.request', (select id::text from net.http_request_queue
  order by id desc limit 1), true);
select ok((select (headers::text || convert_from(body, 'utf8') || url)
    !~ 'unit-test-cron-secret' from net.http_request_queue
  where id = current_setting('t.request')::bigint), 'the secret is not in the queue');
select ok((select
    split_part(headers ->> 'x-cron-signature', '.', 2) = encode(extensions.hmac(
      split_part(headers ->> 'x-cron-signature', '.', 1) || '.push-send.'
        || convert_from(body, 'utf8'), 'unit-test-cron-secret', 'sha256'), 'hex')
    and abs(split_part(headers ->> 'x-cron-signature', '.', 1)::bigint
      - extract(epoch from clock_timestamp())) < 60
  from net.http_request_queue where id = current_setting('t.request')::bigint),
  'the call is signed over its time, function and body');
select is((select string_agg(jobname, ',' order by jobname) from cron.job
  where jobname in ('notify', 'notify-email', 'intro-reminders')),
  'intro-reminders,notify,notify-email', 'the jobs are scheduled');
select is((select schedule from cron.job where jobname = 'notify'), '10 seconds',
  'the sender runs every ten seconds');

select * from finish();
rollback;
