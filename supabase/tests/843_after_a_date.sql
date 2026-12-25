-- After a date: someone said not to have come is asked before any penalty and
-- told of one, both learn they want to meet again, and the screens say what is
-- going on. A member without push is texted about each.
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

-- A date booked for this far from now (negative: already past).
create function pg_temp.booked(p_name text, p_one text, p_two text, p_in interval)
returns void language plpgsql as $$
declare v_intro uuid := tests.create_intro(pg_temp.t(p_one), pg_temp.t(p_two), 'mutual');
  v_slot uuid; v_date uuid;
begin
  insert into public.venue_slots (venue_id, starts_at, capacity)
  values (pg_temp.t('venue'), now() + p_in, 9) returning id into v_slot;
  insert into public.dates (intro_id, slot_id, offered_slot_ids, status, confirmed_at)
  values (v_intro, v_slot, array[v_slot], 'booked', now()) returning id into v_date;
  perform pg_temp.keep(p_name, v_date);
end $$;

create function pg_temp.card(p_who text, p_date text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.get_date(%L)', pg_temp.t(p_date)));
$$;
create function pg_temp.say(p_who text, p_date text, p_showed boolean) returns jsonb
language sql as $$
  select pg_temp.call(p_who, format('select public.submit_feedback(%L, %L, %L, %L, %L)',
    pg_temp.t(p_date), p_showed, case when p_showed then 'yes' end,
    case when p_showed then 'yes' end, case when p_showed then true end));
$$;
create function pg_temp.told(p_who text, p_kind text) returns int language sql as $$
  select count(*)::int from public.notifications
  where user_id = pg_temp.t(p_who) and kind = p_kind and channel = 'push';
$$;
-- The texts of one kind waiting for someone.
create function pg_temp.texts(p_who text, p_kind text) returns text language sql as $$
  select coalesce(string_agg(body, ' | ' order by body), 'none') from public.notifications
  where user_id = pg_temp.t(p_who) and channel = 'sms' and kind = p_kind and sent_at is null;
$$;
create function pg_temp.sent(p_who text) returns void language sql as $$
  update public.notifications set sent_at = now()
  where user_id = pg_temp.t(p_who) and sent_at is null and channel = 'sms';
$$;
create function pg_temp.cooling(p_who text) returns boolean language sql as $$
  select cooldown_until is not null from public.profiles where id = pg_temp.t(p_who);
$$;

update public.cities set is_open = true where code = 'blr';
select pg_temp.member(w, p, g::public.gender) from (values
  ('asha', '+919800084301', 'woman'), ('dev', '+919800084302', 'man'),
  ('mira', '+919800084303', 'woman'), ('arun', '+919800084304', 'man'),
  ('nila', '+919800084305', 'woman'), ('kabir', '+919800084306', 'man'),
  ('lila', '+919800084307', 'woman'), ('hari', '+919800084308', 'man'),
  ('tara', '+919800084309', 'woman'), ('om', '+919800084310', 'man')) as x(w, p, g);
select pg_temp.keep('safety', tests.create_staff('saf843@test.invalid', 'safety'));
with v as (
  insert into public.venues (name, city_code, area_id, address, location, first_date_menu)
  select 'Late Cafe', 'blr', a.id, '1 Late Road',
    extensions.st_setsrid(extensions.st_makepoint(77.64, 12.97), 4326)::extensions.geography,
    'Two coffees'
  from public.areas a where a.city_code = 'blr' and a.name = 'Indiranagar' returning id
)
select pg_temp.keep('venue', id) from v;

---------------------------------------------------------------------------
-- Said not to have come: asked first
---------------------------------------------------------------------------
select pg_temp.booked('n', 'asha', 'dev', interval '-20 hours');
select pg_temp.say('asha', 'n', false);
select is(pg_temp.told('dev', 'no_show_claim'), 1, 'he is told, and asked');
select matches(pg_temp.texts('dev', 'date_answer'),
  '^Mila: we need your answer about your date by .+\. Open Mila\.$', 'by text too');
select is(pg_temp.card('dev', 'n') #>> '{missed,state}', 'asked', 'the date says so');
select is((pg_temp.card('dev', 'n') #>> '{missed,answer_by}')::timestamptz,
  now() + interval '48 hours', 'with the time he has');
select is(jsonb_array_length(pg_temp.call('dev', 'select public.get_dates()') -> 'upcoming'), 1,
  'among what still needs him');

-- Two days after it started the date is over, but his time is not up.
select public.finish_dates(now() + interval '30 hours');
select is((select status::text from public.dates where id = pg_temp.t('n')), 'completed',
  'the date is closed');
select ok(not pg_temp.cooling('dev'), 'nobody is penalised yet');
select is(jsonb_array_length(pg_temp.call('dev', 'select public.get_dates()') -> 'upcoming'), 1,
  'and he can still answer');

select pg_temp.say('dev', 'n', true);
select ok(not pg_temp.cooling('dev'), 'his answer stops a penalty');
select is((select count(*)::int from public.reports
    where context_id = pg_temp.t('n') and category = 'no_show'), 1, 'and staff look');
select is(pg_temp.card('dev', 'n') #>> '{missed,state}', 'checking', 'and he sees that it was taken');

-- Nobody answers: the penalty, and word of it.
select pg_temp.booked('s', 'mira', 'arun', interval '-3 days');
update public.dates set status = 'completed' where id = pg_temp.t('s');
select pg_temp.say('mira', 's', false);
select ok(not pg_temp.cooling('arun'), 'not at once, even on a closed date');
select public.finish_dates(now() + interval '47 hours');
select ok(not pg_temp.cooling('arun'), 'nor before the time given');
select public.finish_dates(now() + interval '49 hours');
select ok(pg_temp.cooling('arun'), 'after it');
select is(pg_temp.told('arun', 'no_show_penalty'), 1, 'he is told');
select ok(pg_temp.call('arun', 'select public.get_week_intros()') ? 'paused_until',
  'and the introductions screen knows until when');
select ok(not (pg_temp.call('asha', 'select public.get_week_intros()') ? 'paused_until'),
  'only for who is paused');
select pg_temp.say('arun', 's', true);
select is(pg_temp.card('arun', 's') #>> '{missed,state}', 'checking',
  'having said he was there, it is being looked at');

-- Staff don't uphold a claim over someone who still has time.
select pg_temp.booked('u', 'nila', 'kabir', interval '-10 hours');
select pg_temp.say('nila', 'u', false);
insert into public.reports (reporter_id, reported_id, context_type, context_id, category, priority)
values (pg_temp.t('nila'), pg_temp.t('kabir'), 'feedback', pg_temp.t('u'), 'no_show', 'p2');
select pg_temp.keep('report', id) from public.reports where context_id = pg_temp.t('u');
select throws_ok(format('select pg_temp.call(%L, %L)', 'safety',
    format('select public.admin_no_show_decide(%L, ''uphold'', ''The cafe says so'')',
      pg_temp.t('report'))),
  'P0001', 'answer_pending', 'not while he has time to answer');

---------------------------------------------------------------------------
-- Both want to meet again
---------------------------------------------------------------------------
select pg_temp.booked('m', 'lila', 'hari', interval '-21 hours');
select pg_temp.say('lila', 'm', true);
select is(pg_temp.card('lila', 'm') ->> 'meet_again', null, 'one yes says nothing');
select pg_temp.say('hari', 'm', true);
select is(pg_temp.told('lila', 'meet_again'), 1, 'the first to answer is told');
select is(pg_temp.told('hari', 'meet_again'), 0, 'the second sees it on the screen');
select is(pg_temp.card('lila', 'm') ->> 'meet_again', 'true', 'and the date says it to both');
select alike(pg_temp.texts('lila', 'action_needed'), 'Mila: there is an update%',
  'by text without push');

---------------------------------------------------------------------------
-- Ended by a block: no one is blamed
---------------------------------------------------------------------------
select pg_temp.booked('b', 'tara', 'om', interval '3 days');
select pg_temp.call('tara', format('select to_jsonb(public.block_user(%L))', pg_temp.t('om')));
select is(pg_temp.card('om', 'b') ->> 'cancelled_by', 'unknown', 'not "Mila cancelled"');

---------------------------------------------------------------------------
-- How often new times may be asked for
---------------------------------------------------------------------------
select pg_temp.keep('d', public.create_date(
  tests.create_intro(pg_temp.t('asha'), pg_temp.t('arun'), 'mutual')));
select is(pg_temp.call('asha', format('select public.get_date_options(%L)', pg_temp.t('d')))
  ->> 'new_times_left', '2', 'twice');
update public.dates set times_requested_by = array[pg_temp.t('asha')] where id = pg_temp.t('d');
select is(pg_temp.call('asha', format('select public.get_date_options(%L)', pg_temp.t('d')))
  ->> 'new_times_left', '1', 'then once');

select * from finish();
rollback;
