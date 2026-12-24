-- Updates shows a notice as it happens, whatever the hour; the events list
-- offers only what the member's age allows.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

select set_config('t.asha', tests.create_member('919800004501', 'active')::text, true);

-- A notice made now, whose push waits for the next 08:00.
select set_config('t.note', public.enqueue_notification(pg_temp.t('asha'), 'verified', '{}', 'push',
  now())::text, true);
update public.notifications set scheduled_for = now() + interval '9 hours'
where id = pg_temp.t('note');
select is((select listed_at from public.notifications where id = pg_temp.t('note')), now(),
  'it is listed from the moment it happened');
-- One held by the quiet hours for real, and a reminder meant for later.
select public.enqueue_notification(pg_temp.t('asha'), 'profile_approved', '{}', 'push',
  ((current_date - 1) + time '23:30') at time zone 'Asia/Kolkata');
select public.enqueue_notification(pg_temp.t('asha'), 'date_reminder', '{}', 'push',
  now() + interval '2 days');

select tests.authenticate(pg_temp.t('asha'));
select is((select string_agg(n ->> 'kind', ',')
   from jsonb_array_elements(public.get_notifications()) n), 'verified,profile_approved',
  'both are there before their push goes; the later reminder is not');
select is((public.get_notifications() -> 1 ->> 'at')::timestamptz at time zone 'Asia/Kolkata',
  (current_date - 1) + time '23:30', 'with the time it happened, not 8 AM');
select is(public.mark_notifications_read() ->> 'unread', '0', 'and can be marked read');
select tests.as_postgres();
select is((select count(*)::int from public.notifications
  where user_id = pg_temp.t('asha') and read_at is not null), 2, 'only what was listed');

-- Events by age.
update public.profiles set birth_date = (current_date - interval '32 years')::date
where id = pg_temp.t('asha');
with p as (
  insert into public.partners (name, kind, city_code, contact_email, vetted_at, vetting)
  values ('Age Club', 'run_club', 'blr', 'club@age.test', now(), '{"video_call": true,
    "two_references": true, "venue_permission": true, "code_of_conduct": true}') returning id)
select set_config('t.partner', id::text, true) from p;

create function pg_temp.event(p_title text, p_min int, p_max int) returns uuid
language sql as $$
  insert into public.events (partner_id, city_code, title, starts_at, ends_at, capacity,
    age_min, age_max, submitted_at, approved_at)
  values (pg_temp.t('partner'), 'blr', p_title, now() + interval '3 days',
    now() + interval '3 days 2 hours', 10, p_min, p_max, now(), now()) returning id;
$$;
select pg_temp.event('Open to all', null, null);
select pg_temp.event('Thirties', 30, 39);
select pg_temp.event('Students', 21, 24);
select pg_temp.event('Over forties', 40, null);
select set_config('t.held', pg_temp.event('Held place', 21, 24)::text, true);
insert into public.event_rsvps (event_id, user_id, status)
values (pg_temp.t('held'), pg_temp.t('asha'), 'going');

select tests.authenticate(pg_temp.t('asha'));
select is((select string_agg(e ->> 'title', ', ' order by e ->> 'title')
   from jsonb_array_elements(public.list_events() -> 'upcoming') e),
  'Held place, Open to all, Thirties',
  'other age groups are not offered; a place already held stays');
select tests.as_postgres();

select * from finish();
rollback;
