-- A café hears of its first dates, sees them in the portal, and can say it
-- can't host one. It learns two first names, the time and the menu; no more.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

-- "address kind" of the café mails queued since the last look, then cleared.
create function pg_temp.mails() returns text language sql as $$
  with gone as (
    delete from public.notifications where kind like 'cafe\_%' returning payload, kind)
  select coalesce(string_agg(payload ->> 'to_email' || ' ' || replace(kind, 'cafe_date_', ''),
    ', ' order by payload ->> 'to_email', kind), 'none') from gone;
$$;

-- The answer, or the refusal's code.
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

update public.app_config set value = '"https://mila.test"' where key = 'site_url';
select set_config('t.owner', tests.create_staff('owner@cafe.test', 'owner')::text, true);
select set_config('t.host', tests.create_web_user('host@cafe.test')::text, true);
select set_config('t.rival', tests.create_web_user('rival@cafe.test')::text, true);
select set_config('t.asha', tests.create_member('919800004701', 'active')::text, true);
select set_config('t.ravi', tests.create_member('919800004702', 'active')::text, true);
update public.profiles set first_name = 'Asha', gender = 'woman' where id = pg_temp.t('asha');
update public.profiles set first_name = 'Ravi', gender = 'man' where id = pg_temp.t('ravi');

with p as (
  insert into public.partners (name, kind, city_code, contact_email)
  values ('Corner Cafe', 'cafe', 'blr', 'books@corner.test') returning id)
select set_config('t.partner', id::text, true) from p;
with p as (
  insert into public.partners (name, kind, city_code, contact_email)
  values ('Rival Cafe', 'cafe', 'blr', 'rival@rival.test') returning id)
select set_config('t.other', id::text, true) from p;
insert into public.partner_users (user_id, partner_id)
values (pg_temp.t('host'), pg_temp.t('partner')), (pg_temp.t('rival'), pg_temp.t('other'));

with v as (
  insert into public.venues (partner_id, name, city_code, area_id, address, first_date_menu)
  select pg_temp.t('partner'), 'Corner', 'blr', a.id, '1 Road', 'Two coffees and a cake.'
  from public.areas a where a.city_code = 'blr' order by a.name limit 1 returning id)
select set_config('t.venue', id::text, true) from v;
with s as (
  insert into public.venue_slots (venue_id, starts_at)
  values (pg_temp.t('venue'), now() + interval '3 days') returning id)
select set_config('t.slot', id::text, true) from s;
with s as (
  insert into public.venue_slots (venue_id, starts_at)
  values (pg_temp.t('venue'), now() + interval '4 days') returning id)
select set_config('t.later', id::text, true) from s;
select set_config('t.intro', tests.create_intro(pg_temp.t('asha'), pg_temp.t('ravi'),
  'mutual')::text, true);
with d as (
  insert into public.dates (intro_id, offered_slot_ids, status)
  values (pg_temp.t('intro'), array[pg_temp.t('slot')], 'pending_slot') returning id)
select set_config('t.date', id::text, true) from d;
select is(pg_temp.mails(), 'none', 'nothing to say while a time is being chosen');

---------------------------------------------------------------------------
-- Booked, finished and cancelled
---------------------------------------------------------------------------
update public.dates set slot_id = pg_temp.t('slot'), status = 'booked'
where id = pg_temp.t('date');
update public.venue_slots set booked = 1 where id = pg_temp.t('slot');
select matches((select body from public.notifications where kind = 'cafe_date_booked'
    and payload ->> 'to_email' = 'books@corner.test'),
  '^(Asha and Ravi|Ravi and Asha) have a first date at Corner on \w{3} \d+ \w{3}, \d+:\d\d [AP]M\. '
  || 'Please hold a table for two\. The order: Two coffees and a cake\. '
  || 'Your dates: https://mila\.test/partner/dates$',
  'who, where, when, what to serve, and where to look');
select ok(not exists (select 1 from public.notifications
    where kind like 'cafe\_%' and payload ?| array['date_id', 'intro_id', 'user_id']),
  'the mail names no record of a member');
select is(pg_temp.mails(), 'books@corner.test booked, host@cafe.test booked',
  'the partner and its sign-ins are mailed');

update public.dates set status = 'booked' where id = pg_temp.t('date');
select is(pg_temp.mails(), 'none', 'once');
update public.dates set status = 'cancelled' where id = pg_temp.t('date');
select is(pg_temp.mails(), 'books@corner.test cancelled, host@cafe.test cancelled',
  'a cancellation too');

-- The café's own contact comes first.
select is(pg_temp.ask('owner', format($$ select public.admin_venue_save(jsonb_build_object(
    'id', %L, 'contact_name', 'Divya', 'contact_email', 'Manager@Corner.test',
    'contact_phone', '+91 98000 00000')) ->> 'contact_email' $$, pg_temp.t('venue'))),
  'manager@corner.test', 'staff set who to tell');
select is(pg_temp.ask('owner', format($$ select public.admin_venue_save(jsonb_build_object(
    'id', %L, 'contact_email', 'not an address')) $$, pg_temp.t('venue'))),
  'invalid_venue', 'a real address');
update public.dates set status = 'booked' where id = pg_temp.t('date');
select is(pg_temp.mails(), 'manager@corner.test booked', 'and only they are');
update public.dates set status = 'completed' where id = pg_temp.t('date');
select is(pg_temp.mails(), 'none', 'a date that happened was not cancelled');
select tests.authenticate(pg_temp.t('asha'));
select throws_ok('select * from public.venue_contacts', '42501', null,
  'members can''t read a café''s contact');
select tests.as_postgres();

---------------------------------------------------------------------------
-- The portal
---------------------------------------------------------------------------
update public.dates set status = 'booked' where id = pg_temp.t('date');
select pg_temp.mails();
select is(pg_temp.ask('host', $$ select jsonb_array_length(public.partner_dates() -> 'times') $$),
  '2', 'its times');
select matches(pg_temp.ask('host', $$
    select public.partner_dates() #>> '{times,0,booked,0}' $$),
  '^\["(Asha", "Ravi|Ravi", "Asha)"\]$', 'who is coming, by first name');
select is(pg_temp.ask('host', $$ select (select string_agg(k, ',' order by k)
    from jsonb_object_keys(public.partner_dates() #> '{times,0}') k) $$),
  'being_booked,booked,slot_id,starts_at,venue', 'and nothing more');
select is(pg_temp.ask('rival', $$ select public.partner_dates() ->> 'times' $$), '[]',
  'another café sees none of it');

select is(pg_temp.ask('rival', format($$ select public.partner_slot_cancel(%L,
    'Closed for a party') $$, pg_temp.t('slot'))), 'not_found', 'nor can it cancel them');
select is(pg_temp.ask('host', format($$ select public.partner_slot_cancel(%L, 'No') $$,
  pg_temp.t('slot'))), 'reason_required', 'say why');
select is(pg_temp.ask('host', format($$ select public.partner_slot_cancel(%L,
    'Closed for a private party') ->> 'dates_moved' $$, pg_temp.t('slot'))), '1',
  'the café can''t host');
select is((select status::text || ' ' || coalesce(slot_id::text, 'no time')
  from public.dates where id = pg_temp.t('date')), 'pending_slot no time',
  'the pair choose again');
select ok((select cancelled_at is not null from public.venue_slots where id = pg_temp.t('slot')),
  'the time is off the list');

-- Staff see why, who did it and whose date was on it.
select set_config('t.history', pg_temp.ask('owner', format(
  $$ select public.admin_slot_history(%L) $$, pg_temp.t('slot'))), true);
select is(current_setting('t.history')::jsonb #>> '{cancellations,0,reason}',
  'Closed for a private party', 'the café''s reason');
select is(current_setting('t.history')::jsonb #>> '{cancellations,0,by}', 'host@cafe.test',
  'and who at the café');
select is((select string_agg(m ->> 'first_name', ' and ') from jsonb_array_elements(
    current_setting('t.history')::jsonb #> '{dates,0,members}') m), 'Asha and Ravi',
  'and whose date it was');
select is(current_setting('t.history')::jsonb #>> '{dates,0,was}', 'booked',
  'as it stood then');
select is(pg_temp.ask('host', format($$ select public.admin_slot_history(%L) $$,
  pg_temp.t('slot'))), 'not_allowed', 'the café is not staff');
select is((select count(*)::int from public.notifications
  where kind = 'date_changed' and user_id in (pg_temp.t('asha'), pg_temp.t('ravi'))), 2,
  'both are told');
select is((select count(*)::int from public.ops_alerts
  where kind = 'cafe_cannot_host' and text like 'Corner said%' and text !~ 'Asha|Ravi|party'), 1,
  'and staff, without names or the reason');
select is((select count(*)::int from public.audit_log
  where action = 'slot_cancelled' and target_id = pg_temp.t('slot')::text), 1, 'on the record');
select pg_temp.mails();

---------------------------------------------------------------------------
-- Nobody to tell, and a deleted account
---------------------------------------------------------------------------
delete from public.venue_contacts where venue_id = pg_temp.t('venue');
update public.venues set partner_id = null where id = pg_temp.t('venue');
update public.dates set slot_id = pg_temp.t('later'), status = 'booked'
where id = pg_temp.t('date');
select is(pg_temp.mails(), 'none', 'no address, no mail');
select is((select count(*)::int from public.ops_alerts
  where dedupe_key = 'cafe_contact:' || pg_temp.t('venue') and resolved_at is null), 1,
  'staff are asked to ring them');
select is(pg_temp.ask('owner', format($$ select public.admin_venue_save(jsonb_build_object(
    'id', %L, 'partner_id', %L)) ->> 'can_be_told' $$, pg_temp.t('venue'),
  pg_temp.t('partner'))), 'true', 'linking the partner gives an address');
select is((select count(*)::int from public.ops_alerts
  where dedupe_key = 'cafe_contact:' || pg_temp.t('venue') and resolved_at is null), 0,
  'and closes the alert');

delete from auth.users where id = pg_temp.t('ravi');
select matches((select body from public.notifications where kind = 'cafe_date_cancelled'
    and payload ->> 'to_email' = 'books@corner.test'),
  '^The first date of two members at Corner on .* is cancelled\.',
  'a deleted account''s date is cancelled without names');


---------------------------------------------------------------------------
-- Closed for the holidays
---------------------------------------------------------------------------
with s as (
  insert into public.venue_slots (venue_id, starts_at)
  values (pg_temp.t('venue'), now() + interval '8 days'),
         (pg_temp.t('venue'), now() + interval '9 days') returning id)
select count(*) from s;
select set_config('t.from', ((now() + interval '8 days') at time zone 'Asia/Kolkata')::date::text,
  true);
select set_config('t.to', ((now() + interval '9 days') at time zone 'Asia/Kolkata')::date::text,
  true);
select is(pg_temp.ask('host', format($$ select public.partner_days_close(%L, %L, 'Holiday') $$,
  current_setting('t.to'), current_setting('t.from'))), 'invalid_days', 'days in order');
select is(pg_temp.ask('rival', format($$ select public.partner_days_close(%L, %L,
    'Closed for the holidays') ->> 'times' $$, current_setting('t.from'),
  current_setting('t.to'))), '0', 'only its own times');
select is(pg_temp.ask('host', format($$ select public.partner_days_close(%L, %L,
    'Closed for the holidays') ->> 'times' $$, current_setting('t.from'),
  current_setting('t.to'))), '2', 'both days go at once');
select is((select count(*)::int from public.venue_slots where venue_id = pg_temp.t('venue')
    and cancelled_at is null and (starts_at at time zone 'Asia/Kolkata')::date
    between current_setting('t.from')::date and current_setting('t.to')::date), 0,
  'and nothing is left on sale');
select is((select count(*)::int from public.ops_alerts where dedupe_key like 'cafe_days:%'), 1,
  'staff hear of it once');

select * from finish();
rollback;
