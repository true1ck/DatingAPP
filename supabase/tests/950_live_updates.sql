-- Live updates: the database says each thing once, on the channel of the member
-- it is for, and only that member may listen there (0320).
begin;
select no_plan();

create function pg_temp.member(p_phone text, p_name text, p_gender public.gender)
returns uuid language plpgsql as $$
declare v_id uuid := tests.create_member(p_phone, 'active', p_gender);
begin
  update public.profiles set first_name = p_name,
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
  values (pg_temp.t('venue'), p_starts, 50)
  on conflict (venue_id, starts_at) do update set capacity = excluded.capacity
  returning id;
$$;

-- A booked date between two members, two days from now; its conversation id.
create function pg_temp.pair(p_one uuid, p_two uuid, p_starts timestamptz default null)
returns uuid language plpgsql as $$
declare
  v_intro uuid := tests.create_intro(p_one, p_two, 'mutual');
  v_date uuid;
begin
  update public.introductions set mutual_at = now() where id = v_intro;
  v_date := public.create_date(v_intro);
  update public.dates set status = 'booked', confirmed_at = now(),
    slot_id = pg_temp.slot(coalesce(p_starts, now() + interval '2 days'))
  where id = v_date;
  return (select id from public.conversations where date_id = v_date);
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

create function pg_temp.send(p_user uuid, p_conv uuid, p_body text,
  p_id uuid default gen_random_uuid()) returns jsonb language sql as $$
  select pg_temp.call(p_user,
    format('select public.send_message(%L, %L, %L)', p_id, p_conv, p_body));
$$;

-- What was said on someone's channel as [event].
create function pg_temp.said(p_user uuid, p_event text) returns bigint language sql as $$
  select count(*) from realtime.messages
  where topic = 'member:' || p_user and event = p_event and private and extension = 'broadcast';
$$;
create function pg_temp.heard(p_user uuid, p_message uuid) returns bigint language sql as $$
  select count(*) from realtime.messages
  where topic = 'member:' || p_user and event = 'message' and payload ->> 'id' = p_message::text;
$$;
-- How many rows [p_user] may see when joining [p_topic].
create function pg_temp.may_read(p_user uuid, p_topic text) returns bigint language plpgsql as $$
declare v_count bigint;
begin
  perform set_config('realtime.topic', p_topic, true);
  perform tests.authenticate(p_user);
  select count(*) into v_count from realtime.messages;
  perform tests.as_postgres();
  return v_count;
end $$;

select is((select count(*) from pg_publication_tables
           where pubname = 'supabase_realtime' and schemaname = 'public'), 0::bigint,
  'no table is read from the change log for members');

insert into public.venues (name, city_code, area_id, address)
select 'Live Cafe', 'blr', id, '1 Live Road' from public.areas
where city_code = 'blr' and name = 'Indiranagar';
select set_config('t.venue', (select id::text from public.venues where name = 'Live Cafe'), true);
select set_config('t.asha', pg_temp.member('919800009501', 'Asha', 'woman')::text, true);
select set_config('t.ravi', pg_temp.member('919800009502', 'Ravi', 'man')::text, true);
select set_config('t.omar', pg_temp.member('919800009503', 'Omar', 'man')::text, true);

delete from realtime.messages;
select set_config('t.conv', pg_temp.pair(pg_temp.t('asha'), pg_temp.t('ravi'))::text, true);
select ok(pg_temp.said(pg_temp.t('asha'), 'introductions') > 0
  and pg_temp.said(pg_temp.t('ravi'), 'introductions') > 0, 'both are told their introduction changed');
select ok(pg_temp.said(pg_temp.t('asha'), 'dates') > 0
  and pg_temp.said(pg_temp.t('ravi'), 'dates') > 0, 'and their date');
select is(pg_temp.said(pg_temp.t('omar'), 'introductions') + pg_temp.said(pg_temp.t('omar'), 'dates'),
  0::bigint, 'nobody else is');
select is((select payload - 'id' from realtime.messages where event = 'dates' limit 1),
  '{}'::jsonb, 'with nothing of the date in it');

delete from realtime.messages;
select tests.create_intro(pg_temp.t('asha'), pg_temp.t('omar'), 'proposed');
select is((select count(*) from realtime.messages), 0::bigint,
  'a pair nobody has been shown says nothing');

select set_config('t.first', gen_random_uuid()::text, true);
select pg_temp.send(pg_temp.t('asha'), pg_temp.t('conv'), 'Table by the window?', pg_temp.t('first'));
select is(pg_temp.heard(pg_temp.t('ravi'), pg_temp.t('first')), 1::bigint, 'he hears the message');
select is(pg_temp.heard(pg_temp.t('asha'), pg_temp.t('first')), 1::bigint, 'so do her other screens');
select is(pg_temp.said(pg_temp.t('omar'), 'message'), 0::bigint, 'a stranger does not');
select is((select string_agg(k, ',' order by k) from (
    select jsonb_object_keys(payload) k from realtime.messages
    where topic = 'member:' || pg_temp.t('ravi') and event = 'message') keys),
  'body,conversation_id,created_at,id,sender_id', 'only what a member may read is sent');

select set_config('t.held', gen_random_uuid()::text, true);
select pg_temp.send(pg_temp.t('ravi'), pg_temp.t('conv'),
  'Please send 2000 rupees to 9876543210 first', pg_temp.t('held'));
select is((select held from public.messages where id = pg_temp.t('held')), true, 'it is held');
select is(pg_temp.heard(pg_temp.t('ravi'), pg_temp.t('held')), 1::bigint, 'its sender hears it');
select is(pg_temp.heard(pg_temp.t('asha'), pg_temp.t('held')), 0::bigint, 'the other does not');
update public.messages set held = false where id = pg_temp.t('held');
select is(pg_temp.heard(pg_temp.t('asha'), pg_temp.t('held')), 1::bigint, 'released, she does');
select is(pg_temp.heard(pg_temp.t('ravi'), pg_temp.t('held')), 1::bigint, 'and he is not told again');

-- Who may listen where.
select ok(pg_temp.may_read(pg_temp.t('asha'), 'member:' || pg_temp.t('asha')) > 0,
  'she may listen on her own channel');
select is(pg_temp.may_read(pg_temp.t('omar'), 'member:' || pg_temp.t('asha')), 0::bigint,
  'nobody else may');
select is(pg_temp.may_read(pg_temp.t('omar'), 'chat:' || pg_temp.t('conv')), 0::bigint,
  'nor on any other name');
select tests.authenticate(pg_temp.t('omar'));
select throws_ok($$ insert into realtime.messages (topic, extension, event, private)
  values ('member:' || current_setting('t.asha'), 'broadcast', 'message', true) $$,
  '42501', null, 'and no member can say anything on a channel');
select tests.as_postgres();

delete from public.messages where id = pg_temp.t('first');
select is(pg_temp.heard(pg_temp.t('ravi'), pg_temp.t('first'))
  + pg_temp.heard(pg_temp.t('asha'), pg_temp.t('first')), 0::bigint,
  'an erased message goes from the sent copies too');

update public.profiles set onboarding_state = 'banned' where id = pg_temp.t('ravi');
delete from realtime.messages;
select public.send_live(pg_temp.t('ravi'), 'dates', '{}'::jsonb);
select is((select count(*) from realtime.messages), 0::bigint, 'nothing is said to a banned member');
select is(pg_temp.may_read(pg_temp.t('ravi'), 'member:' || pg_temp.t('ravi')), 0::bigint,
  'who can''t listen either');

select * from finish();
rollback;
