-- A café says whether each of the two came. It is told first names and no more,
-- speaks only of its own dates and only for two weeks; safety staff see it, and
-- the member's copy of their data has it.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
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

select set_config('t.safety', tests.create_staff('safety@t932.test', 'safety')::text, true);
select set_config('t.reviewer', tests.create_staff('reviewer@t932.test', 'reviewer')::text, true);
select set_config('t.host', tests.create_web_user('host@t932.test')::text, true);
select set_config('t.rival', tests.create_web_user('rival@t932.test')::text, true);
-- Ids in order, so that the first seat is known.
select set_config('t.one', tests.create_member('919800009321', 'active', 'woman')::text, true);
select set_config('t.two', tests.create_member('919800009322', 'active', 'man')::text, true);
select set_config('t.asha', least(pg_temp.t('one'), pg_temp.t('two'))::text, true);
select set_config('t.ravi', greatest(pg_temp.t('one'), pg_temp.t('two'))::text, true);
update public.profiles set first_name = 'Asha' where id = pg_temp.t('asha');
update public.profiles set first_name = 'Ravi' where id = pg_temp.t('ravi');

with p as (
  insert into public.partners (name, kind, city_code, contact_email)
  values ('Corner Cafe', 'cafe', 'blr', 'books@t932.test'),
         ('Rival Cafe', 'cafe', 'blr', 'rival@t932.test') returning id, name)
insert into public.partner_users (user_id, partner_id)
select case when p.name = 'Corner Cafe' then pg_temp.t('host') else pg_temp.t('rival') end, p.id
from p;
with v as (
  insert into public.venues (partner_id, name, city_code, area_id, address)
  select u.partner_id, 'Corner', 'blr', a.id, '1 Road' from public.areas a,
    public.partner_users u
  where a.city_code = 'blr' and u.user_id = pg_temp.t('host') order by a.name limit 1
  returning id)
select set_config('t.venue', id::text, true) from v;
with s as (
  insert into public.venue_slots (venue_id, starts_at)
  values (pg_temp.t('venue'), now() - interval '1 hour') returning id)
select set_config('t.slot', id::text, true) from s;
select set_config('t.intro', tests.create_intro(pg_temp.t('asha'), pg_temp.t('ravi'),
  'mutual')::text, true);
with d as (
  insert into public.dates (intro_id, slot_id, offered_slot_ids, status)
  values (pg_temp.t('intro'), pg_temp.t('slot'), array[pg_temp.t('slot')], 'booked')
  returning id)
select set_config('t.date', id::text, true) from d;

select set_config('t.list', pg_temp.ask('host', 'select public.partner_attendance()'), true);
select is(
  current_setting('t.list')::jsonb #> '{0,people}',
  '[{"first_name": "Asha", "came": null}, {"first_name": "Ravi", "came": null}]'::jsonb,
  'the café sees the two first names and nothing else about them');
select ok(current_setting('t.list') !~ (pg_temp.t('asha')::text || '|91980000932'),
  'no id and no number');
select is(pg_temp.ask('rival', 'select public.partner_attendance()'), '[]',
  'another café sees none of it');
select is(pg_temp.ask('asha', 'select public.partner_attendance()'), 'not_allowed',
  'nor can a member');
select is(pg_temp.ask('rival', format(
  'select public.partner_attendance_set(%L, true, true)', pg_temp.t('date'))), 'not_found',
  'another café can''t say anything about it');

select pg_temp.ask('host', format(
  'select public.partner_attendance_set(%L, first_came => true, second_came => false)',
  pg_temp.t('date')));
select is(
  (select string_agg(p.first_name || ':' || c.came, ', ' order by p.first_name)
   from public.cafe_attendance c join public.profiles p on p.id = c.user_id),
  'Asha:true, Ravi:false', 'what was said, by seat');
select is(
  (select count(*) from public.audit_log where action = 'attendance_recorded'
     and actor_id = pg_temp.t('host') and target_id = pg_temp.t('date')::text), 1::bigint,
  'and recorded');
select is((select cooldown_until from public.profiles where id = pg_temp.t('ravi')), null,
  'it penalises nobody by itself');

-- Staff.
select is(
  jsonb_array_length(pg_temp.ask('safety', format(
    'select public.admin_cafe_attendance(array[%L]::uuid[])', pg_temp.t('date')))::jsonb), 2,
  'safety reads both answers');
select is(pg_temp.ask('reviewer', format(
  'select public.admin_cafe_attendance(array[%L]::uuid[])', pg_temp.t('date'))), 'not_allowed',
  'a reviewer does not');
select set_config('t.missing', pg_temp.ask('safety', 'select public.admin_cafe_no_shows()'), true);
select is(
  current_setting('t.missing')::jsonb #>> '{0,people,1,came}', 'false',
  'and sees who the café says did not come');
select is(current_setting('t.missing')::jsonb #> '{0,claimed}', 'false'::jsonb,
  'though neither of the two has said so');
insert into public.feedback (date_id, user_id, showed_up, meet_again)
values (pg_temp.t('date'), pg_temp.t('asha'), false, null);
update public.feedback set no_show_outcome = 'disputed'
where date_id = pg_temp.t('date') and user_id = pg_temp.t('asha');
select is(
  pg_temp.ask('safety', 'select public.admin_cafe_no_shows()')::jsonb #>> '{0,claim}',
  'disputed', 'and what became of a claim');

-- The member's copy.
select is(
  public.export_data(pg_temp.t('ravi')) -> 'cafe_record' -> 0 -> 'you_came', 'false'::jsonb,
  'their copy has what the café said of them');
select is(
  public.export_data(pg_temp.t('ravi')) -> 'cafe_record' -> 0 ->> 'venue', 'Corner',
  'and where');
select ok(public.export_data(pg_temp.t('asha')) ? 'dates', 'the rest of the copy is as before');

-- "We don't know" takes an answer back.
select pg_temp.ask('host', format(
  'select public.partner_attendance_set(%L, first_came => true)', pg_temp.t('date')));
select is((select count(*) from public.cafe_attendance), 1::bigint,
  'an answer can be taken back');

-- When it can be said.
update public.venue_slots set starts_at = now() + interval '1 hour' where id = pg_temp.t('slot');
select is(pg_temp.ask('host', format(
  'select public.partner_attendance_set(%L, true, true)', pg_temp.t('date'))), 'not_found',
  'not before the date starts');
update public.venue_slots set starts_at = now() - interval '15 days' where id = pg_temp.t('slot');
select is(pg_temp.ask('host', 'select public.partner_attendance()'), '[]',
  'nor after two weeks');
update public.venue_slots set starts_at = now() - interval '2 days' where id = pg_temp.t('slot');
update public.dates set status = 'cancelled', cancelled_at = now() - interval '3 days'
where id = pg_temp.t('date');
select is(pg_temp.ask('host', 'select public.partner_attendance()'), '[]',
  'nor about a date called off beforehand');

select * from finish();
rollback;
