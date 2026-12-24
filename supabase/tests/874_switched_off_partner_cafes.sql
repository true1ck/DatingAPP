-- A partner switched off takes its cafes with it: no new first dates there, and
-- the partner page says what is still booked.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
create function pg_temp.call(p_sql text) returns jsonb language plpgsql as $$
declare v_out jsonb; v_owner uuid := current_setting('t.owner')::uuid;
begin
  perform tests.authenticate(v_owner);
  execute p_sql into v_out;
  perform tests.as_postgres();
  return v_out;
end $$;
create function pg_temp.switch(p_on boolean) returns void language sql as $$
  select pg_temp.call(format('select public.admin_partner_save(%L)',
    jsonb_build_object('id', pg_temp.t('partner'), 'is_active', p_on)));
$$;

select set_config('t.owner', tests.create_staff('owner@t874.test', 'owner')::text, true);
select set_config('t.asha', tests.create_member('919800008741', 'active', 'woman')::text, true);
select set_config('t.ravi', tests.create_member('919800008742', 'active', 'man')::text, true);
update public.venues set is_active = false;
with p as (insert into public.partners (name, kind, city_code, contact_email)
  values ('T874 Cafe Co', 'cafe', 'blr', 'books@t874.test') returning id)
select set_config('t.partner', id::text, true) from p;
with v as (insert into public.venues (partner_id, name, city_code, area_id, address)
  select pg_temp.t('partner'), 'T874', 'blr', a.id, '1 Road' from public.areas a
  where a.city_code = 'blr' order by a.name limit 1 returning id)
select set_config('t.venue', id::text, true) from v;
insert into public.venue_slots (venue_id, starts_at, capacity)
select pg_temp.t('venue'), date_trunc('day', now()) + make_interval(days => d, hours => 13), 2
from generate_series(2, 5) d;
select set_config('t.intro', tests.create_intro(pg_temp.t('asha'), pg_temp.t('ravi'),
  'mutual')::text, true);
select ok((select count(*) > 0 from public.open_slots(pg_temp.t('intro'))),
  'its times are offered');
insert into public.dates (intro_id, slot_id, offered_slot_ids, status)
select pg_temp.t('intro'), s.id, array[s.id], 'booked' from public.venue_slots s
where s.venue_id = pg_temp.t('venue') order by s.starts_at limit 1;

select pg_temp.switch(false);
select is(pg_temp.call('select public.admin_partners()') #>> '{0,cafes,0,booked_dates}', '1',
  'the partner page knows what is booked there');
select is(pg_temp.call('select public.admin_partners()') #>> '{0,cafes,0,is_active}', 'false',
  'and that it is shut');
select is((select count(*)::int from public.open_slots(pg_temp.t('intro'))), 0,
  'nothing more is offered there');
select is((select status::text from public.dates where intro_id = pg_temp.t('intro')),
  'booked', 'what was booked stays for staff to see to');

select pg_temp.switch(true);
select ok((select not is_active from public.venues where id = pg_temp.t('venue')),
  'switching the partner on leaves the café for the owner to open');

select * from finish();
rollback;
