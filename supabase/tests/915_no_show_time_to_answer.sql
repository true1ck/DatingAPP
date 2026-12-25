-- Someone said not to have come has the whole time they are told they have, also
-- when the claim was made at the end of the two weeks, and nothing is decided or
-- refunded before it ends.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
create function pg_temp.keep(p_name text, p_id uuid) returns void language sql as $$
  select set_config('t.' || p_name, p_id::text, true);
$$;
create function pg_temp.call(p_who text, p_sql text) returns jsonb language plpgsql as $$
declare v_result jsonb;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  execute p_sql into v_result;
  perform tests.as_postgres();
  return v_result;
end $$;
grant execute on function pg_temp.t(text) to authenticated;
create function pg_temp.member(p_who text, p_phone text, p_gender public.gender)
returns void language plpgsql as $$
begin
  perform pg_temp.keep(p_who, tests.create_member(p_phone, 'active', p_gender));
  update public.profiles set first_name = initcap(p_who) where id = pg_temp.t(p_who);
end $$;
-- A date that started this long ago, with a paid pass from the first.
create function pg_temp.booked(p_name text, p_one text, p_two text, p_ago interval)
returns void language plpgsql as $$
declare v_intro uuid := tests.create_intro(pg_temp.t(p_one), pg_temp.t(p_two), 'mutual');
  v_slot uuid; v_date uuid;
begin
  insert into public.venue_slots (venue_id, starts_at, capacity)
  values (pg_temp.t('venue'), now() - p_ago, 9) returning id into v_slot;
  insert into public.dates (intro_id, slot_id, offered_slot_ids, status, confirmed_at)
  values (v_intro, v_slot, array[v_slot], 'completed', now() - p_ago - interval '2 days')
  returning id into v_date;
  insert into public.payments (user_id, date_id, purpose, amount_paise, status, idempotency_key)
  values (pg_temp.t(p_one), v_date, 'date_pass', 39900, 'captured', 'pay-' || p_name);
  perform pg_temp.keep(p_name, v_date);
end $$;
-- The date started that much longer ago: time has passed.
create function pg_temp.later(p_date text, p_by interval) returns void language sql as $$
  update public.venue_slots set starts_at = starts_at - p_by
  where id = (select slot_id from public.dates where id = pg_temp.t(p_date));
$$;
create function pg_temp.didnt_come(p_who text, p_date text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.submit_feedback(%L, false)',
    pg_temp.t(p_date)));
$$;
create function pg_temp.answer(p_who text, p_date text, p_there boolean)
returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.answer_no_show(%L, %L)',
    pg_temp.t(p_date), p_there));
$$;
create function pg_temp.went(p_who text, p_date text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format(
    'select public.submit_feedback(%L, true, ''no'', ''yes'', true)', pg_temp.t(p_date)));
$$;
create function pg_temp.card(p_who text, p_date text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.get_date(%L)', pg_temp.t(p_date)));
$$;
create function pg_temp.outcome(p_who text, p_date text) returns text language sql as $$
  select coalesce(no_show_outcome, 'waiting') from public.feedback
  where date_id = pg_temp.t(p_date) and user_id = pg_temp.t(p_who);
$$;
create function pg_temp.paused(p_who text) returns boolean language sql as $$
  select coalesce(cooldown_until > now(), false) from public.profiles
  where id = pg_temp.t(p_who);
$$;
create function pg_temp.refunds(p_date text) returns int language sql as $$
  select count(*)::int from public.refunds r join public.payments p on p.id = r.payment_id
  where p.date_id = pg_temp.t(p_date);
$$;
create function pg_temp.refused(p_who text, p_sql text, p_code text, p_name text)
returns text language plpgsql as $$
declare v_code text := 'no error';
begin
  perform tests.authenticate(pg_temp.t(p_who));
  begin
    execute p_sql;
  exception when others then
    v_code := sqlerrm;
  end;
  perform tests.as_postgres();
  return is(v_code, p_code, p_name);
end $$;

update public.cities set is_open = true where code = 'blr';
select pg_temp.member(w, p, g::public.gender) from (values
  ('asha', '+919800091501', 'woman'), ('arjun', '+919800091502', 'man'),
  ('nila', '+919800091503', 'woman'), ('dev', '+919800091504', 'man'),
  ('mira', '+919800091505', 'woman'), ('om', '+919800091506', 'man'),
  ('tara', '+919800091507', 'woman'), ('hari', '+919800091508', 'man'),
  ('lila', '+919800091509', 'woman'), ('kabir', '+919800091510', 'man')) as x(w, p, g);
with v as (
  insert into public.venues (name, city_code, area_id, address, location, first_date_menu)
  select 'Late Cafe', 'blr', a.id, '1 Late Road',
    extensions.st_setsrid(extensions.st_makepoint(77.64, 12.97), 4326)::extensions.geography,
    'Two coffees'
  from public.areas a where a.city_code = 'blr' and a.name = 'Indiranagar' returning id
)
select pg_temp.keep('venue', id) from v;

---------------------------------------------------------------------------
-- Claimed in the last minute of the two weeks, then the two weeks are over
---------------------------------------------------------------------------
select pg_temp.booked('a', 'asha', 'arjun', interval '14 days' - interval '1 minute');
select pg_temp.booked('n', 'nila', 'dev', interval '14 days' - interval '2 minutes');
select pg_temp.booked('m', 'mira', 'om', interval '14 days' - interval '3 minutes');
select pg_temp.didnt_come('asha', 'a');
select pg_temp.didnt_come('nila', 'n');
select pg_temp.didnt_come('mira', 'm');
select pg_temp.later('a', interval '1 hour');
select pg_temp.later('n', interval '1 hour');
select pg_temp.later('m', interval '1 hour');

select is(pg_temp.card('arjun', 'a') #>> '{missed,state}', 'asked', 'still asked');
select is(pg_temp.card('arjun', 'a') #>> '{missed,can_contest}', 'true', 'and may answer');
select is(pg_temp.card('arjun', 'a') #>> '{step}', 'feedback_due', 'the date asks him');
select is(pg_temp.answer('arjun', 'a', true) #>> '{missed,state}', 'checking',
  'his answer is taken');
select is(pg_temp.outcome('asha', 'a'), 'disputed', 'and goes to staff');
select ok(not pg_temp.paused('arjun'), 'with nothing applied');

select lives_ok($$ select pg_temp.went('dev', 'n') $$, 'saying how it went is taken too');
select is(pg_temp.outcome('nila', 'n'), 'disputed', 'and disputes the claim');

select public.finish_dates(now() + interval '47 hours');
select is(pg_temp.outcome('mira', 'm'), 'waiting', 'silent: nothing is decided before the end');
select ok(not pg_temp.paused('om'), 'nobody is paused before it');
select is(pg_temp.refunds('m'), 0, 'and nothing is refunded before it');
select public.finish_dates(now() + interval '49 hours');
select is(pg_temp.outcome('mira', 'm'), 'penalty', 'applied once it has passed');
select is(pg_temp.refunds('m'), 1, 'with the refund');

---------------------------------------------------------------------------
-- Once both are over, nothing more is taken
---------------------------------------------------------------------------
select pg_temp.booked('t', 'tara', 'hari', interval '14 days' - interval '1 minute');
select pg_temp.didnt_come('tara', 't');
select pg_temp.later('t', interval '3 days');
update public.feedback set answer_by = now() - interval '1 minute'
where date_id = pg_temp.t('t');
select is(pg_temp.card('hari', 't') #>> '{missed,can_contest}', 'false', 'the time is over');
select pg_temp.refused('hari', format('select public.answer_no_show(%L, true)', pg_temp.t('t')),
  'too_late', 'no answer after it');
select pg_temp.refused('hari', format('select public.submit_feedback(%L, false)',
  pg_temp.t('t')), 'too_late', 'nor the other way');

-- With no claim to answer, the two weeks are the end, as before.
select pg_temp.booked('l', 'lila', 'kabir', interval '14 days' + interval '1 minute');
select pg_temp.refused('lila', format('select public.submit_feedback(%L, false)',
  pg_temp.t('l')), 'too_late', 'no claim is made after two weeks');

select * from finish();
rollback;
