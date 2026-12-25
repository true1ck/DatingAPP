-- A friend's page goes by the date's own check-in; a closed account is answered
-- by email only; the other person hears that the times changed, and nothing
-- promises a chat with someone who has left.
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

grant execute on function pg_temp.t(text) to authenticated;
with v as (
  insert into public.venues (name, city_code, area_id, address)
  select 'Model Cafe', 'blr', a.id, '2 Model Road' from public.areas a
  where a.city_code = 'blr' and a.name = 'Indiranagar' returning id
)
select set_config('t.venue', id::text, true) from v;
select set_config('t.asha', pg_temp.member('+919800092601', 'Asha', 'woman')::text, true);
select set_config('t.ravi', pg_temp.member('+919800092602', 'Ravi', 'man')::text, true);
select set_config('t.d', pg_temp.date(pg_temp.t('asha'), pg_temp.t('ravi'),
  date_trunc('minute', now()) + interval '2 days')::text, true);

-- Help asked for days ahead, and settled.
select pg_temp.run(pg_temp.t('asha'),
  format($$ select public.checkin(%L, 'need_help') $$, pg_temp.t('d')));
update public.date_checkins set resolved_at = now(), outcome = 'safe'
where date_id = pg_temp.t('d') and user_id = pg_temp.t('asha') and outside_window;
insert into public.share_links (date_id, user_id, token, expires_at)
values (pg_temp.t('d'), pg_temp.t('asha'), 'tok926tok926tok926tok926', now() + interval '3 days');
select is(public.get_shared_date('tok926tok926tok926tok926') ->> 'checkin', 'not_due',
  'the friend is not told she was reached on a date that has not begun');

-- The meet-again line, while both are here and after one has gone.
update public.dates set status = 'completed', meet_again_both = true where id = pg_temp.t('d');
select public.tell_date(pg_temp.t('d'), pg_temp.t('asha'), 'meet_again', 't926');
select is(jsonb_array_length(jsonb_path_query_array(
  pg_temp.call(pg_temp.t('asha'), 'select public.get_notifications()'),
  '$[*] ? (@.kind == "meet_again")')), 1, 'told of it');
update public.profiles set deleted_at = now() where id = pg_temp.t('ravi');
select is(jsonb_array_length(jsonb_path_query_array(
  pg_temp.call(pg_temp.t('asha'), 'select public.get_notifications()'),
  '$[*] ? (@.kind == "meet_again")')), 0, 'not listed once he has left');

-- A closed account's appeal is answered by email, never by "open Mila".
select set_config('t.own', tests.create_staff('own926@staff.test', 'owner')::text, true);
update public.profiles set onboarding_state = 'banned' where id = pg_temp.t('asha');
update public.private_details set email = 'asha@example.in' where user_id = pg_temp.t('asha');
insert into public.support_requests (reference, user_id, topic, message, respond_by)
values ('T926APPEAL', pg_temp.t('asha'), 'appeal', 'Please look at this again.',
        now() + interval '1 day');
delete from public.notifications where user_id = pg_temp.t('asha');
select set_config('t.appeal', id::text, true) from public.support_requests
where reference = 'T926APPEAL';
select tests.authenticate(pg_temp.t('own'));
select public.admin_support_reply(pg_temp.t('appeal'), 'We have looked again.', false, 0);
select tests.as_postgres();
select is((select string_agg(channel::text, ',') from public.notifications
           where user_id = pg_temp.t('asha') and kind = 'staff_message'), 'email',
  'by email only');

select * from finish();
rollback;
