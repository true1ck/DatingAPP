-- A café closing a day is shown the events there, and another host's event takes
-- no new names, its host is mailed and staff are told. The café's own isn't
-- touched, and nothing is cancelled by itself.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
create function pg_temp.call(p_who text, p_sql text) returns jsonb language plpgsql as $$
declare v_out jsonb;
begin
  perform tests.authenticate(current_setting('t.' || p_who)::uuid);
  execute p_sql into v_out;
  perform tests.as_postgres();
  return v_out;
end $$;
create function pg_temp.ask(p_who text, p_sql text) returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(current_setting('t.' || p_who)::uuid);
  begin
    execute p_sql into v_out;
  exception when sqlstate 'P0001' then
    get stacked diagnostics v_out = message_text;
  end;
  perform tests.as_postgres();
  return v_out;
end $$;

select set_config('t.reviewer', tests.create_staff('reviewer@t871.test', 'reviewer')::text, true);
select set_config('t.cafe', tests.create_web_user('cafe@t871.test')::text, true);
select set_config('t.club', tests.create_web_user('club@t871.test')::text, true);
select set_config('t.asha', tests.create_member('919800008711', 'active', 'woman')::text, true);
select set_config('t.ravi', tests.create_member('919800008712', 'active', 'man')::text, true);
update public.profiles set area_id = (select id from public.areas where city_code = 'blr'
  order by name limit 1) where id in (pg_temp.t('asha'), pg_temp.t('ravi'));

with p as (insert into public.partners (name, kind, city_code, contact_email)
  values ('T Cafe Co', 'cafe', 'blr', 'books@t871cafe.test') returning id)
select set_config('t.cafe_partner', id::text, true) from p;
with p as (insert into public.partners (name, kind, city_code, contact_email, vetted_at, vetting)
  values ('T Games Club', 'community', 'blr', 'games@t871club.test', now(),
    '{"video_call": true, "two_references": true, "venue_permission": true,
      "code_of_conduct": true}') returning id)
select set_config('t.club_partner', id::text, true) from p;
insert into public.partner_users (user_id, partner_id)
values (pg_temp.t('cafe'), pg_temp.t('cafe_partner')),
       (pg_temp.t('club'), pg_temp.t('club_partner'));
with v as (insert into public.venues (partner_id, name, city_code, area_id, address)
  select pg_temp.t('cafe_partner'), 'T Indiranagar', 'blr', a.id, '1 Road' from public.areas a
  where a.city_code = 'blr' order by a.name limit 1 returning id)
select set_config('t.venue', id::text, true) from v;

-- Days are taken from midday, so that no test run straddles midnight.
select set_config('t.day', (((now() at time zone 'Asia/Kolkata')::date) + 9)::text, true);
create function pg_temp.at(p_hour int, p_days int default 0) returns timestamptz
language sql as $$
  select (current_setting('t.day')::date + p_days + make_time(p_hour, 0, 0))
    at time zone 'Asia/Kolkata';
$$;
create function pg_temp.event(p_name text, p_partner text, p_title text, p_from timestamptz,
  p_to timestamptz, p_capacity int default 40) returns void language sql as $$
  with e as (insert into public.events (partner_id, city_code, venue_id, title, description,
      starts_at, ends_at, capacity, target_women_share, price_paise, approved_at, submitted_at)
    values (pg_temp.t(p_partner), 'blr', pg_temp.t('venue'), p_title, 'Games.', p_from, p_to,
      p_capacity, null, 0, now(), now()) returning id)
  select set_config('t.' || p_name, id::text, true) from e;
$$;
select pg_temp.event('games', 'club_partner', 'Board games', pg_temp.at(11), pg_temp.at(20), 1);
select pg_temp.event('own', 'cafe_partner', 'Latte night', pg_temp.at(18), pg_temp.at(21));
-- Ends at midnight: not an event of the day after.
select pg_temp.event('late', 'club_partner', 'Night owls', pg_temp.at(21, -1), pg_temp.at(0));
delete from public.notifications;

select is(jsonb_array_length(pg_temp.call('cafe', format(
  'select public.partner_days_preview(%L, %L)', current_setting('t.day'),
  current_setting('t.day'))) -> 'events'), 2, 'the preview lists the day''s events');
select is(pg_temp.call('cafe', format('select public.partner_days_preview(%L, %L)',
    current_setting('t.day'), current_setting('t.day'))) #>> '{events,0,title}',
  'Board games', 'by name');
select is((select venue_shut_at from public.events where id = pg_temp.t('games')), null,
  'and looking changes nothing');

-- Asha has the only place, Ravi waits.
select pg_temp.call('asha', format('select public.rsvp_event(%L, true)', pg_temp.t('games')));
select pg_temp.call('ravi', format('select public.rsvp_event(%L, true)', pg_temp.t('games')));
delete from public.notifications;

select is(pg_temp.call('cafe', format(
  'select public.partner_days_close(%L, %L, ''Shut all day'')', current_setting('t.day'),
  current_setting('t.day'))) ->> 'events', '1', 'one event is told about');
select ok((select venue_shut_at is not null and cancelled_at is null from public.events
  where id = pg_temp.t('games')), 'it is held, not cancelled');
select ok((select venue_shut_at is null from public.events where id = pg_temp.t('own')),
  'the café''s own event is left alone');
select ok((select venue_shut_at is null from public.events where id = pg_temp.t('late')),
  'and so is one that ended at midnight');
select is((select string_agg(payload ->> 'to_email', ',' order by payload ->> 'to_email')
    from public.notifications where kind = 'event_cafe_closed'),
  'club@t871.test,games@t871club.test', 'its host is mailed');
select ok((select bool_and(body like '%T Indiranagar is closed on%Board games%')
    from public.notifications where kind = 'event_cafe_closed'), 'with what and when');
select is((select kind || ' ' || severity from public.ops_alerts
    where context ->> 'event_id' = pg_temp.t('games')::text), 'cafe_event_clash warn',
  'and staff are told');
select matches((select text from public.ops_alerts where kind = 'cafe_event_clash'),
  'T Indiranagar is closed on \d+ \w+, when "Board games" by T Games Club',
  'naming the event, with one day said once');

select is(pg_temp.ask('asha', format('select public.rsvp_event(%L, false) #>> ''{my_rsvp,status}''',
  pg_temp.t('games'))), 'cancelled', 'a place can be given up');
select is((select status::text from public.event_rsvps where event_id = pg_temp.t('games')
  and user_id = pg_temp.t('ravi')), 'waitlisted', 'but nobody moves up');
select is(pg_temp.ask('asha', format('select public.rsvp_event(%L, true)::text',
  pg_temp.t('games'))), 'not_found', 'and no new names are taken');
select ok((public.partner_event_json(pg_temp.t('games')) ->> 'venue_shut')::boolean,
  'the host''s pages say so');
select ok((select bool_or((x ->> 'venue_shut')::boolean) from jsonb_array_elements(
  pg_temp.call('cafe', 'select public.partner_place_events()')) x), 'and the café''s');

-- Staff heard from them: it goes ahead after all.
select pg_temp.call('reviewer', format(
  'select to_jsonb(public.admin_event_venue_open(%L))', pg_temp.t('games')));
select is((select status::text from public.event_rsvps where event_id = pg_temp.t('games')
  and user_id = pg_temp.t('ravi')), 'going', 'the one waiting moves up');
select ok((select resolved_at is not null from public.ops_alerts
  where kind = 'cafe_event_clash'), 'and the alert is closed');
select is((select count(*)::int from public.notifications where kind = 'event_cafe_open'), 2,
  'the host hears');
select is(pg_temp.ask('cafe', format('select public.admin_event_venue_open(%L)::text',
  pg_temp.t('games'))), 'not_allowed', 'staff only');

-- A move to another day takes the hold with it.
update public.events set venue_shut_at = now() where id = pg_temp.t('games');
update public.events set starts_at = pg_temp.at(11, 7), ends_at = pg_temp.at(20, 7)
where id = pg_temp.t('games');
select is((select venue_shut_at from public.events where id = pg_temp.t('games')), null,
  'a new day is a new question');

select * from finish();
rollback;
