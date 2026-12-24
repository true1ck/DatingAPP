-- A member's copy says they cancelled a date they ended by reporting, says
-- nothing of the kind to the other person, and names the waiting list's city.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
grant execute on function pg_temp.t(text) to authenticated;

select set_config('t.asha', tests.create_member('+919800084701', 'active', 'woman')::text, true);
select set_config('t.dev', tests.create_member('+919800084702', 'active', 'man')::text, true);
insert into public.private_details (user_id, phone_e164) values
  (pg_temp.t('asha'), '+919800084701')
on conflict (user_id) do update set phone_e164 = excluded.phone_e164;
insert into public.waitlist (phone_e164, city_code, gender, source)
values ('+919800084701', 'blr', 'woman', 'organic');

with v as (
  insert into public.venues (name, city_code, area_id, address)
  select 'Copy Cafe', 'blr', a.id, '1 Copy Road' from public.areas a
  where a.city_code = 'blr' and a.name = 'Indiranagar' returning id
), s as (
  insert into public.venue_slots (venue_id, starts_at, capacity)
  select v.id, now() + interval '3 days', 4 from v returning id
), i as (
  select tests.create_intro(pg_temp.t('asha'), pg_temp.t('dev'), 'mutual') as id
), d as (
  insert into public.dates (intro_id, slot_id, offered_slot_ids, status, confirmed_at)
  select i.id, s.id, array[s.id], 'booked', now() from i, s returning id
)
select set_config('t.date', id::text, true) from d;

select tests.authenticate(pg_temp.t('asha'));
select public.report_user(pg_temp.t('dev'), 'date', pg_temp.t('date'), 'harassment', 'x', true);
select tests.as_postgres();

select is((select status::text from public.dates where id = pg_temp.t('date')), 'cancelled',
  'the report ends the date');
select is(public.export_data(pg_temp.t('asha')) #>> '{dates,0,you_cancelled}', 'true',
  'her copy says she cancelled it');
select is(public.export_data(pg_temp.t('dev')) #>> '{dates,0,you_cancelled}', 'false',
  'his does not say he did');
select is(public.export_data(pg_temp.t('asha')) #>> '{waiting_list,city}', 'Bengaluru',
  'the waiting list names the city');

select * from finish();
rollback;
