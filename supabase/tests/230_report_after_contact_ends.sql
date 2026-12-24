-- Someone a member met stays reportable after the other one ends contact.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

create function pg_temp.call(p_who text, p_sql text) returns jsonb language plpgsql as $$
declare v_result jsonb;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  execute p_sql into v_result;
  perform tests.as_postgres();
  return v_result;
end $$;

create function pg_temp.member(p_name text, p_no int, p_gender public.gender)
returns void language plpgsql as $$
declare
  v_id uuid := tests.create_member('+91970023' || lpad(p_no::text, 4, '0'), 'active', p_gender);
begin
  update public.profiles set first_name = initcap(p_name) where id = v_id;
  perform set_config('t.' || p_name, v_id::text, true);
end $$;

-- A booked date `p_days` from now (negative: it has happened); t.<name>_d, t.<name>_c.
create function pg_temp.date(p_name text, p_one text, p_two text, p_days int)
returns void language plpgsql as $$
declare
  v_intro uuid := tests.create_intro(pg_temp.t(p_one), pg_temp.t(p_two), 'mutual');
  v_date uuid;
  v_slot uuid;
begin
  insert into public.venue_slots (venue_id, starts_at, capacity)
  values (pg_temp.t('venue'), now() + interval '3 days', 5) returning id into v_slot;
  insert into public.dates (intro_id, offered_slot_ids, mutual_at, book_by)
  values (v_intro, array[v_slot], now(), now() + interval '72 hours') returning id into v_date;
  update public.dates set status = 'booked', confirmed_at = now(), slot_id = v_slot
  where id = v_date;
  update public.venue_slots set starts_at = now() + make_interval(days => p_days)
  where id = v_slot;
  if p_days < 0 then
    update public.dates set status = 'completed' where id = v_date;
  end if;
  perform set_config('t.' || p_name || '_d', v_date::text, true);
  perform set_config('t.' || p_name || '_c',
    (select id::text from public.conversations where date_id = v_date), true);
end $$;

create function pg_temp.past(p_who text, p_date text) returns jsonb language sql as $$
  select d from jsonb_array_elements(
    pg_temp.call(p_who, 'select public.get_dates()') -> 'past') as d
  where d ->> 'date_id' = pg_temp.t(p_date)::text;
$$;

update public.cities set is_open = true where code = 'blr';
update public.app_config set value = 'false' where key = 'payments_enabled';
insert into public.venues (name, city_code, area_id, address)
values ('Report Cafe', 'blr',
  (select id from public.areas where city_code = 'blr' and name = 'Indiranagar'), '1 MG Road');
select set_config('t.venue',
  (select id::text from public.venues where name = 'Report Cafe'), true);

select pg_temp.member(n.name, n.no, n.gender::public.gender) from (values
  ('asha', 1, 'woman'), ('ravi', 2, 'man'), ('mira', 3, 'woman'), ('kabir', 4, 'man'),
  ('nila', 5, 'woman'), ('om', 6, 'man')) as n(name, no, gender);

select pg_temp.date('met', 'asha', 'ravi', -2);
select pg_temp.date('old', 'mira', 'kabir', -120);
select pg_temp.date('next', 'nila', 'om', 4);

select pg_temp.call('asha',
  format('select to_jsonb(public.block_user(%L))', pg_temp.t('ravi')));
select pg_temp.call('mira',
  format('select to_jsonb(public.block_user(%L))', pg_temp.t('kabir')));
select pg_temp.call('nila',
  format('select to_jsonb(public.block_user(%L))', pg_temp.t('om')));

select ok(pg_temp.past('ravi', 'met_d') is not null, 'the date they had is still listed');
select is((pg_temp.past('ravi', 'met_d') -> 'other') - 'age',
  jsonb_build_object('id', pg_temp.t('asha'), 'first_name', 'A member', 'area', null,
    'verified', false, 'private_photos', false, 'photo', null),
  'as a blank card');
select ok(pg_temp.past('ravi', 'met_d') ->> 'conversation_id' is not null, 'with its chat');
select ok(pg_temp.past('asha', 'met_d') is null, 'not for the one who ended it');
select ok(pg_temp.past('kabir', 'old_d') is null, 'nor after three months');

select is(pg_temp.past('om', 'next_d') ->> 'cancelled_by', 'unknown',
  'a date that was cancelled by it is listed without saying why');
select is(pg_temp.past('om', 'next_d') -> 'other' ->> 'first_name', 'A member', 'blank too');

select ok(pg_temp.call('ravi', format(
    'select public.report_user(%L, ''date'', %L, ''harassment'', ''On the date'', false)',
    pg_temp.t('asha'), pg_temp.t('met_d'))) ->> 'reference' like 'R-%',
  'they can report from the date');
select ok(pg_temp.call('om', format(
    'select public.report_user(%L, ''chat'', %L, ''scam'', ''In the chat'', false)',
    pg_temp.t('nila'), pg_temp.t('next_c'))) ->> 'reference' like 'R-%',
  'or from the chat');
select is((select count(*)::int from public.reports r
           where r.reporter_id in (pg_temp.t('ravi'), pg_temp.t('om'))), 2,
  'both reach the safety queue');

select * from finish();
rollback;
