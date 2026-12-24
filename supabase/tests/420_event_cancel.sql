-- A cancelled event reaches its guests even when a push can't: whatever their
-- notice settings, and by text when there is no phone to push to.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

select set_config('t.host', tests.create_web_user('host@cancel.test')::text, true);
with p as (
  insert into public.partners (name, kind, city_code, contact_email, vetted_at)
  values ('Cancel Club', 'run_club', 'blr', 'club@cancel.test', now()) returning id)
select set_config('t.partner', id::text, true) from p;
insert into public.partner_users (user_id, partner_id) values (pg_temp.t('host'), pg_temp.t('partner'));
select set_config('t.asha', tests.create_member('919800004201', 'active')::text, true);
select set_config('t.ravi', tests.create_member('919800004202', 'active')::text, true);
-- Ravi has switched event notices off.
update public.notification_settings set events = false where user_id = pg_temp.t('ravi');

with e as (
  insert into public.events (partner_id, city_code, title, starts_at, ends_at, capacity,
    submitted_at, approved_at)
  values (pg_temp.t('partner'), 'blr', 'Sunday Run',
    (date '2027-03-06' + time '07:00') at time zone 'Asia/Kolkata',
    (date '2027-03-06' + time '09:00') at time zone 'Asia/Kolkata', 10, now(), now())
  returning id)
select set_config('t.event', id::text, true) from e;
insert into public.event_rsvps (event_id, user_id, status) values
  (pg_temp.t('event'), pg_temp.t('asha'), 'going'),
  (pg_temp.t('event'), pg_temp.t('ravi'), 'waitlisted');

select tests.authenticate(pg_temp.t('host'));
select lives_ok(format($$ select public.partner_event_cancel(%L, 'The park is closed') $$,
  current_setting('t.event')), 'the host cancels');
select tests.as_postgres();

select is(
  (select jsonb_agg(concat_ws(' ', channel, critical) order by user_id = pg_temp.t('ravi'))
   from public.notifications where kind = 'event_cancelled'),
  '["push t", "push t"]'::jsonb,
  'both are pushed to, critical, though one switched event notices off');
select is(
  (select body from public.notifications
   where kind = 'event_cancelled' and user_id = pg_temp.t('asha')),
  'Sunday Run, Sat 6 Mar, 7:00 AM, is cancelled. Please don''t travel to it.',
  'and told which event, and not to travel');

-- What push-send gets: no device, so it texts, with the registered template.
update public.notification_templates set dlt_template_id = 'dlt-cancel'
where kind = 'event_cancelled' and channel = 'sms';
update public.notifications set scheduled_for = now() where kind = 'event_cancelled';
select is(
  (select x -> 'sms' from jsonb_array_elements(public.claim_push(100)) x
   where x ->> 'kind' = 'event_cancelled' and x ->> 'user_id' = current_setting('t.asha')),
  jsonb_build_object('phone', '+919800004201', 'template_id', 'dlt-cancel',
    'variables', jsonb_build_object('time', 'Sat 6 Mar, 7:00 AM')),
  'with a phone number and the text to fall back to');

select * from finish();
rollback;
