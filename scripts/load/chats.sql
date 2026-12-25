-- Booked dates, and so open chats, for the first :chats introductions of the
-- load test's drop (scripts/load/run.mjs).
\set ON_ERROR_STOP on
set client_min_messages = error;
begin;
with venue as (
  insert into public.venues (name, city_code, area_id, address)
  select 'Load Test Cafe', 'blr', id, '1 Load Road' from public.areas
  where city_code = 'blr' order by name limit 1
  returning id
), slot as (
  insert into public.venue_slots (venue_id, starts_at, capacity)
  select id, now() + interval '3 days', 20 from venue
  returning id
), pairs as (
  select i.id from public.introductions i
  join public.match_runs r on r.id = i.run_id
  where r.params ->> 'load' = 'true' and i.status = 'sent'
  order by i.id limit :chats
)
insert into public.dates (intro_id, slot_id, offered_slot_ids, status, confirmed_at)
select pairs.id, slot.id, array[slot.id], 'booked', now() from pairs, slot;

update public.introductions i set status = 'mutual', mutual_at = now()
where i.id in (select d.intro_id from public.dates d
               join public.venue_slots s on s.id = d.slot_id
               join public.venues v on v.id = s.venue_id and v.name = 'Load Test Cafe');
commit;
analyze;
select coalesce(json_agg(json_build_object('id', c.id, 'a', c.a_id, 'b', c.b_id)), '[]')
from public.conversations c
join public.dates d on d.id = c.date_id
join public.venue_slots s on s.id = d.slot_id
join public.venues v on v.id = s.venue_id and v.name = 'Load Test Cafe';
