-- "I'm okay" counts from the start of the date, not before. "You both want to
-- meet again" is not said once the other has gone. Two more ways of writing a
-- contact detail are caught.
begin;
select no_plan();

create function pg_temp.member(p_phone text, p_name text, p_gender public.gender)
returns uuid language plpgsql as $$
declare v_id uuid := tests.create_member(p_phone, 'active', p_gender);
begin
  update public.profiles set first_name = p_name, job_title = 'Designer',
    area_id = (select id from public.areas where city_code = 'blr' and name = 'Indiranagar'),
    interested_in = array[case p_gender when 'woman' then 'man' else 'woman' end]::public.gender[]
  where id = v_id;
  return v_id;
end $$;

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

create function pg_temp.slot(p_starts timestamptz) returns uuid language sql as $$
  insert into public.venue_slots (venue_id, starts_at, capacity)
  values (pg_temp.t('venue'), p_starts, 100)
  on conflict (venue_id, starts_at) do update set capacity = excluded.capacity
  returning id;
$$;

-- A booked date between two members; its id.
create function pg_temp.date(p_one uuid, p_two uuid, p_starts timestamptz) returns uuid
language plpgsql as $$
declare
  v_intro uuid := tests.create_intro(p_one, p_two, 'mutual');
  v_date uuid;
  v_slot uuid := pg_temp.slot(p_starts);
begin
  update public.introductions set mutual_at = now() where id = v_intro;
  insert into public.dates (intro_id, offered_slot_ids, mutual_at, book_by)
  values (v_intro, '{}', now(), now() + interval '72 hours') returning id into v_date;
  perform public.slot_take(v_slot);
  update public.dates set status = 'booked', confirmed_at = now(), slot_id = v_slot
  where id = v_date;
  return v_date;
end $$;

-- Run one call as a member and come back.
create function pg_temp.call(p_user uuid, p_sql text) returns jsonb language plpgsql as $$
declare v_result jsonb;
begin
  perform tests.authenticate(p_user);
  execute p_sql into v_result;
  perform tests.as_postgres();
  return v_result;
end $$;

create function pg_temp.run(p_user uuid, p_sql text) returns void language plpgsql as $$
begin
  perform tests.authenticate(p_user);
  execute p_sql;
  perform tests.as_postgres();
end $$;

-- throws_ok as a member.
create function pg_temp.refused(p_user uuid, p_sql text, p_code text, p_what text)
returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(p_user);
  v_out := throws_ok(p_sql, 'P0001', p_code, p_what);
  perform tests.as_postgres();
  return v_out;
end $$;

with v as (
  insert into public.venues (name, city_code, area_id, address)
  select 'Model Cafe', 'blr', a.id, '2 Model Road' from public.areas a
  where a.city_code = 'blr' and a.name = 'Indiranagar' returning id
)
select set_config('t.venue', id::text, true) from v;
select set_config('t.asha', pg_temp.member('+919800092401', 'Asha', 'woman')::text, true);
select set_config('t.ravi', pg_temp.member('+919800092402', 'Ravi', 'man')::text, true);
select set_config('t.d', pg_temp.date(pg_temp.t('asha'), pg_temp.t('ravi'),
  date_trunc('minute', now()) + interval '20 minutes')::text, true);

select pg_temp.refused(pg_temp.t('asha'),
  format($$ select public.checkin(%L, 'all_good') $$, pg_temp.t('d')), 'not_today',
  'twenty minutes early is not yet the check-in');
select pg_temp.run(pg_temp.t('asha'),
  format($$ select public.checkin(%L, 'need_help') $$, pg_temp.t('d')));
select pg_temp.run(pg_temp.t('asha'),
  format($$ select public.checkin(%L, 'all_good') $$, pg_temp.t('d')));
select is((select count(*)::int from public.date_checkins
           where date_id = pg_temp.t('d') and user_id = pg_temp.t('asha')
             and not outside_window and answered_at is null), 1,
  'help asked and taken back early leaves the date''s own check-in still to come');

update public.venue_slots set starts_at = date_trunc('minute', now()) - interval '1 minute'
where venue_id = pg_temp.t('venue');
select is(pg_temp.call(pg_temp.t('ravi'),
  format($$ select public.checkin(%L, 'all_good') $$, pg_temp.t('d'))) #>> '{checkin,answer}',
  'all_good', 'once it has started it counts');

update public.dates set status = 'completed', meet_again_both = true where id = pg_temp.t('d');
select is(public.date_card(pg_temp.t('d'), pg_temp.t('asha')) ->> 'meet_again', 'true',
  'both want to meet again');
update public.profiles set deleted_at = now() where id = pg_temp.t('ravi');
select is(public.date_card(pg_temp.t('d'), pg_temp.t('asha')) ->> 'meet_again', null,
  'not said once he has gone');

select isnt(public.contact_detail_in(said), null, 'caught: ' || said)
from unnest(array[
  'Find me as priya_nair on insta, I post food.',
  'asha.rao on instagram if you like dogs',
  'Reach me at nine eight seven six five four three two one zero ok']) said;
select is(public.contact_detail_in(said), null, 'ordinary writing: ' || said)
from unnest(array[
  'I have followed five thousand food people on Instagram.',
  'One or two, three at most, and four on a good day.',
  '1000 on instagram and counting, I promise']) said;

select * from finish();
rollback;
