-- A café sees what closing days would take before it does it, staff see where the
-- moved dates stand now, a place hears of another host's event there, and the
-- join age can't go under what every page promises.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
create function pg_temp.call(p_who text, p_sql text) returns text language plpgsql as $$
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
-- "address kind" of the mails to places queued since the last look, then cleared.
create function pg_temp.mails() returns text language sql as $$
  with gone as (
    delete from public.notifications where kind like 'cafe\_event%' returning payload, kind)
  select coalesce(string_agg(payload ->> 'to_email' || ' ' || replace(kind, 'cafe_event_', ''),
    ', ' order by payload ->> 'to_email', kind), 'none') from gone;
$$;

update public.app_config set value = '"https://mila.test"' where key = 'site_url';
select set_config('t.owner', tests.create_staff('owner@t833.test', 'owner')::text, true);
select set_config('t.reviewer', tests.create_staff('reviewer@t833.test', 'reviewer')::text, true);
select set_config('t.cafe', tests.create_web_user('cafe@t833.test')::text, true);
select set_config('t.club', tests.create_web_user('club@t833.test')::text, true);
select set_config('t.asha', tests.create_member('919800008331', 'active', 'woman')::text, true);
select set_config('t.ravi', tests.create_member('919800008332', 'active', 'man')::text, true);
with p as (
  insert into public.partners (name, kind, city_code, contact_email, vetted_at, vetting)
  values ('Chai House', 'cafe', 'blr', 'books@chai.test', now(),
    '{"video_call": true, "two_references": true, "venue_permission": true, "code_of_conduct": true}')
  returning id)
select set_config('t.chai', id::text, true) from p;
with p as (
  insert into public.partners (name, kind, city_code, contact_email, vetted_at, vetting)
  values ('Board Game Club', 'community', 'blr', 'club@club.test', now(),
    '{"video_call": true, "two_references": true, "venue_permission": true, "code_of_conduct": true}')
  returning id)
select set_config('t.games', id::text, true) from p;
insert into public.partner_users (user_id, partner_id)
values (pg_temp.t('cafe'), pg_temp.t('chai')), (pg_temp.t('club'), pg_temp.t('games'));
with v as (
  insert into public.venues (partner_id, name, city_code, area_id, address)
  select pg_temp.t('chai'), 'Chai Koramangala', 'blr', a.id, '1 Road'
  from public.areas a where a.city_code = 'blr' order by a.name limit 1 returning id)
select set_config('t.venue', id::text, true) from v;
with s as (
  insert into public.venue_slots (venue_id, starts_at)
  values (pg_temp.t('venue'), now() + interval '3 days') returning id)
select set_config('t.slot', id::text, true) from s;
select set_config('t.intro', tests.create_intro(pg_temp.t('asha'), pg_temp.t('ravi'),
  'mutual')::text, true);
with d as (
  insert into public.dates (intro_id, slot_id, offered_slot_ids, status)
  values (pg_temp.t('intro'), pg_temp.t('slot'), array[pg_temp.t('slot')], 'booked')
  returning id)
select set_config('t.date', id::text, true) from d;
update public.venue_slots set booked = 1 where id = pg_temp.t('slot');

---------------------------------------------------------------------------
-- Closing days: looked at first
---------------------------------------------------------------------------
select set_config('t.days', format('%L::date, %L::date',
  ((now() + interval '3 days') at time zone 'Asia/Kolkata')::date,
  ((now() + interval '3 days') at time zone 'Asia/Kolkata')::date), true);
select is(pg_temp.call('cafe', format('select public.partner_days_preview(%s)',
  current_setting('t.days')))::jsonb, '{"times": 1, "booked": 1, "being_booked": 0}'::jsonb,
  'one time, one booked date');
select is((select status::text from public.dates where id = pg_temp.t('date')), 'booked',
  'and nothing is changed by looking');
select is(pg_temp.call('club', format('select public.partner_days_preview(%s)',
  current_setting('t.days')))::jsonb ->> 'times', '0', 'only their own places');
select is(pg_temp.call('cafe',
  'select public.partner_days_preview(current_date - 2, current_date)'), 'invalid_days',
  'the days it would close');
select is(pg_temp.call('owner', format('select public.partner_days_preview(%s)',
  current_setting('t.days'))), 'not_allowed', 'for partners');

---------------------------------------------------------------------------
-- What was on a cancelled time, and where it stands now
---------------------------------------------------------------------------
select pg_temp.call('cafe', format('select public.partner_slot_cancel(%L, ''Machine broke'')',
  pg_temp.t('slot')));
select is(pg_temp.call('owner', format('select public.admin_slot_history(%L)', pg_temp.t('slot')))
  ::jsonb #>> '{dates,0,was}', 'booked', 'had booked');
select is(pg_temp.call('owner', format('select public.admin_slot_history(%L)', pg_temp.t('slot')))
  ::jsonb #>> '{dates,0,status}', 'pending_slot', 'now picking another time');

---------------------------------------------------------------------------
-- Another host's event at the café
---------------------------------------------------------------------------
delete from public.notifications where kind like 'cafe\_%';
with e as (
  insert into public.events (partner_id, city_code, venue_id, title, starts_at, ends_at,
    capacity, submitted_at)
  values (pg_temp.t('games'), 'blr', pg_temp.t('venue'), 'Board Games Night',
    now() + interval '10 days', now() + interval '10 days 3 hours', 8, now()) returning id)
select set_config('t.event', id::text, true) from e;
select is(pg_temp.mails(), 'none', 'nothing while it waits');
select is(pg_temp.call('reviewer', 'select public.admin_events_queue()')::jsonb
  #> '{0,place}', '{"partner": "Chai House", "can_be_told": true}'::jsonb,
  'the reviewer is told whose place it is');
select pg_temp.call('reviewer', format('select public.admin_event_decide(%L, ''approve'')',
  pg_temp.t('event')));
select is(pg_temp.mails(), 'books@chai.test listed, cafe@t833.test listed',
  'the place is mailed when it is listed');
select is(pg_temp.call('cafe', 'select public.partner_place_events()')::jsonb #>> '{0,host}',
  'Board Game Club', 'and it sees it in its portal');
select is(pg_temp.call('club', 'select public.partner_place_events()'), '[]',
  'the host sees nothing there');
update public.events set starts_at = starts_at + interval '1 day',
  ends_at = ends_at + interval '1 day' where id = pg_temp.t('event');
select is(pg_temp.mails(), 'books@chai.test moved, cafe@t833.test moved', 'and when it moves');
select pg_temp.call('club', format('select public.partner_event_cancel(%L, ''Rain'')',
  pg_temp.t('event')));
select is(pg_temp.mails(), 'books@chai.test off, cafe@t833.test off', 'and when it is off');

with e as (
  insert into public.events (partner_id, city_code, venue_id, title, starts_at, ends_at,
    capacity, submitted_at, approved_at)
  values (pg_temp.t('chai'), 'blr', pg_temp.t('venue'), 'Our own tasting',
    now() + interval '12 days', now() + interval '12 days 3 hours', 8, now(), now())
  returning id)
select set_config('t.own', id::text, true) from e;
select is(pg_temp.mails(), 'none', 'a café''s own event tells nobody');

---------------------------------------------------------------------------
-- The join age
---------------------------------------------------------------------------
select is(pg_temp.call('owner', 'select public.admin_config_set(''min_join_age'', ''18'')'),
  'invalid_value', 'not under the age every page promises');
select is(pg_temp.call('owner', 'select public.admin_config_check(''min_join_age'', ''20'')'),
  '21 to 60: every page promises 21 and over.', 'said before saving');
select is(pg_temp.call('owner', 'select public.admin_config_set(''min_join_age'', ''23'')')::jsonb
  ->> 'value', '23', 'older is allowed');

select * from finish();
rollback;
