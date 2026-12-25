-- Both wanting to meet again extends the chat at once; the reveal says when it
-- was sent; test members and real ones are not put together.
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
end $$;
create function pg_temp.booked(p_name text, p_one text, p_two text, p_ago interval)
returns void language plpgsql as $$
declare v_intro uuid := tests.create_intro(pg_temp.t(p_one), pg_temp.t(p_two), 'mutual');
  v_slot uuid; v_date uuid;
begin
  insert into public.venue_slots (venue_id, starts_at, capacity)
  values (pg_temp.t('venue'), now() - p_ago, 9) returning id into v_slot;
  insert into public.dates (intro_id, slot_id, offered_slot_ids, status, confirmed_at)
  values (v_intro, v_slot, array[v_slot], 'booked', now() - p_ago - interval '2 days')
  returning id into v_date;
  perform pg_temp.keep(p_name, v_date);
end $$;
create function pg_temp.yes(p_who text, p_date text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format(
    'select public.submit_feedback(%L, true, ''yes'', ''yes'', true)', pg_temp.t(p_date)));
$$;
create function pg_temp.chat(p_date text) returns public.conversations language sql as $$
  select * from public.conversations where date_id = pg_temp.t(p_date);
$$;

update public.cities set is_open = true where code = 'blr';
select pg_temp.member(w, p, g::public.gender) from (values
  ('asha', '+919800091301', 'woman'), ('arjun', '+919800091302', 'man'),
  ('mira', '+919800091303', 'woman'), ('om', '+919800091304', 'man'),
  ('tara', '+919800091305', 'woman'), ('hari', '+919800091306', 'man')) as x(w, p, g);
with v as (
  insert into public.venues (name, city_code, area_id, address, location, first_date_menu)
  select 'Late Cafe', 'blr', a.id, '1 Late Road',
    extensions.st_setsrid(extensions.st_makepoint(77.64, 12.97), 4326)::extensions.geography,
    'Two coffees'
  from public.areas a where a.city_code = 'blr' and a.name = 'Indiranagar' returning id
)
select pg_temp.keep('venue', id) from v;

---------------------------------------------------------------------------
-- The chat
---------------------------------------------------------------------------
select pg_temp.booked('m', 'asha', 'arjun', interval '20 hours');
select set_config('t.until', (pg_temp.chat('m')).closes_at::text, true);
select pg_temp.yes('asha', 'm');
select is((pg_temp.chat('m')).closes_at, current_setting('t.until')::timestamptz,
  'one yes changes nothing');
select pg_temp.yes('arjun', 'm');
select is((pg_temp.chat('m')).closes_at,
  current_setting('t.until')::timestamptz + interval '30 days', 'both: 30 days more, at once');
select public.chat_close((pg_temp.chat('m')).closes_at + interval '1 minute');
select ok((pg_temp.chat('m')).closed_at is not null, 'once, not again at the new date');

-- The second answer can come after the chat ran out: it opens again.
select pg_temp.booked('l', 'mira', 'om', interval '9 days');
select pg_temp.yes('mira', 'l');
select public.chat_close(now());
select ok((pg_temp.chat('l')).closed_at is not null, 'closed in its time');
select pg_temp.yes('om', 'l');
select ok((pg_temp.chat('l')).closed_at is null and (pg_temp.chat('l')).closes_at > now(),
  'and open again');

-- Never one that was ended.
select pg_temp.booked('b', 'tara', 'hari', interval '8 days 23 hours');
select pg_temp.yes('tara', 'b');
select pg_temp.call('tara', format('select to_jsonb(public.block_user(%L))', pg_temp.t('hari')));
select pg_temp.yes('hari', 'b');
select ok((pg_temp.chat('b')).closed_at is not null, 'a blocked chat stays closed');

---------------------------------------------------------------------------
-- Test members
---------------------------------------------------------------------------
select pg_temp.member('real', '+919800091307', 'woman');
select pg_temp.member('fake', '+919800091308', 'man');
update public.profiles set is_test = true where id = pg_temp.t('fake');
update public.profiles
set interested_in = array[case when gender = 'woman' then 'man' else 'woman' end]::public.gender[];
select pg_temp.keep('reviewer', tests.create_staff('rev913@test.invalid', 'reviewer'));
select is(pg_temp.call('reviewer', format(
    'select public.admin_match_wants(array[%L]::uuid[], %L)', pg_temp.t('fake'), pg_temp.t('real')))
  #>> array[pg_temp.t('fake')::text, 'problem'],
  'Test members and real members can''t be introduced to each other.',
  'said before the notes are written');
select ok(not (pg_temp.call('reviewer', format('select public.admin_hand_candidates(%L)',
    pg_temp.t('real'))) @> jsonb_build_array(jsonb_build_object('id', pg_temp.t('fake')))),
  'and the test member is not suggested');
select ok(pg_temp.call('reviewer', format('select public.admin_hand_candidates(%L)',
    pg_temp.t('real'))) <> '[]'::jsonb, 'while real members are');

---------------------------------------------------------------------------
-- The reveal
---------------------------------------------------------------------------
with r as (
  insert into public.match_runs (city_code, week_start, kind, status, sent_at, params)
  values ('blr', current_date, 'weekly', 'sent', now() - interval '1 hour', '{}'),
         ('blr', current_date, 'manual', 'sent', now() - interval '1 minute', '{}')
  returning id, kind
)
select pg_temp.keep(kind, id) from r;
select pg_temp.keep('new', tests.create_intro(pg_temp.t('real'), pg_temp.t('arjun'), 'sent'));
-- As a send leaves it: sent when its run was.
update public.introductions set run_id = pg_temp.t('manual'), sent_at = now() - interval '1 minute'
where id = pg_temp.t('new');
select is((pg_temp.call('real', 'select public.get_week_intros()') #>> '{reveal,at}')::timestamptz,
  now() - interval '1 minute', 'the time of the send being revealed, not the week''s first');

select * from finish();
rollback;
