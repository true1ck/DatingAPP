-- The reviewer sees the first dates on offer while an event runs, and the café
-- is told when it starts and ends.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
create function pg_temp.queue() returns jsonb language plpgsql as $$
declare v_out jsonb; v_who uuid := current_setting('t.reviewer')::uuid;
begin
  perform tests.authenticate(v_who);
  v_out := public.admin_events_queue();
  perform tests.as_postgres();
  return v_out;
end $$;

select set_config('t.reviewer', tests.create_staff('reviewer@t875.test', 'reviewer')::text, true);
with p as (insert into public.partners (name, kind, city_code, contact_email)
  values ('T875 Cafe Co', 'cafe', 'blr', 'books@t875.test') returning id)
select set_config('t.cafe', id::text, true) from p;
with p as (insert into public.partners (name, kind, city_code, contact_email)
  values ('T875 Club', 'community', 'blr', 'club@t875.test') returning id)
select set_config('t.club', id::text, true) from p;
with v as (insert into public.venues (partner_id, name, city_code, area_id, address)
  select pg_temp.t('cafe'), 'T875', 'blr', a.id, '1 Road' from public.areas a
  where a.city_code = 'blr' order by a.name limit 1 returning id)
select set_config('t.venue', id::text, true) from v;
select set_config('t.day', (((now() at time zone 'Asia/Kolkata')::date) + 9)::text, true);
create function pg_temp.at(p_hour int) returns timestamptz language sql as $$
  select (current_setting('t.day')::date + make_time(p_hour, 0, 0)) at time zone 'Asia/Kolkata';
$$;
insert into public.venue_slots (venue_id, starts_at, capacity)
select pg_temp.t('venue'), pg_temp.at(h), 2 from unnest(array[9, 11, 16, 20]) h;
with e as (insert into public.events (partner_id, city_code, venue_id, title, description,
    starts_at, ends_at, capacity, price_paise, submitted_at)
  values (pg_temp.t('club'), 'blr', pg_temp.t('venue'), 'Games', 'Games.', pg_temp.at(11),
    pg_temp.at(20), 40, 0, now()) returning id)
select set_config('t.event', id::text, true) from e;

select is(jsonb_array_length(pg_temp.queue() #> '{0,first_dates}'), 2,
  'the two times inside it, not the one before or the one as it ends');
select is((pg_temp.queue() #>> '{0,first_dates,0,starts_at}')::timestamptz, pg_temp.at(11),
  'from the first');

delete from public.notifications;
update public.events set approved_at = now() where id = pg_temp.t('event');
select matches((select body from public.notifications where kind = 'cafe_event_listed'),
  'on \w{3} \d+ \w{3}, 11:00 AM to 8:00 PM, for up to 40 people', 'the café hears how long');
select matches((select body from public.notifications where kind = 'cafe_event_listed'),
  'first-date times on offer while it runs \(.*11:00 AM, .*4:00 PM\): take off', 'and what clashes');
delete from public.notifications;
update public.events set ends_at = pg_temp.at(15) where id = pg_temp.t('event');
select matches((select body from public.notifications where kind = 'cafe_event_moved'),
  'is now on .*11:00 AM to 3:00 PM', 'and of a new end');

select * from finish();
rollback;
