-- A member who has not agreed to the notice in force is introduced to nobody,
-- and nothing of theirs goes to a model, until they do. They can still take a
-- copy of their data and delete the account, and are told what changed.
begin;
select no_plan();
-- An installed server has its own answers; all of this is rolled back.
update public.app_config set value = '""'
where key in ('legal_hosting', 'legal_identity_provider', 'legal_photo_provider');
update public.app_config set value = 'null' where key in ('host_services', 'api_url');
update public.app_config set value = '30' where key = 'hard_delete_after_days';

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
grant execute on function pg_temp.t(text) to authenticated;
create function pg_temp.keep(p_name text, p_id uuid) returns void language sql as $$
  select set_config('t.' || p_name, p_id::text, true);
$$;
create function pg_temp.member(p_who text, p_phone text, p_gender public.gender)
returns void language plpgsql as $$
begin
  perform pg_temp.keep(p_who, tests.create_member(p_phone, 'active', p_gender));
  update public.profiles set first_name = initcap(p_who),
    area_id = (select id from public.areas where city_code = 'blr' and name = 'Indiranagar'),
    interested_in = array[case p_gender when 'woman' then 'man' else 'woman' end]::public.gender[]
  where id = pg_temp.t(p_who);
  insert into public.interview_answers (user_id, question_id, written)
  select pg_temp.t(p_who), q.id, 'A written answer long enough to be kept.'
  from public.interview_questions q where q.kind = 'written' order by q.sort limit 1;
end $$;
create function pg_temp.agree(p_who text) returns void language sql as $$
  insert into public.consents (user_id, purpose, notice_version, granted, created_at)
  values (pg_temp.t(p_who), 'core_service',
          public.cfg('consent_notice_version') #>> '{}', true, clock_timestamp());
$$;
create function pg_temp.waiting_to_embed() returns text language sql as $$
  select coalesce(string_agg(p.first_name, ' ' order by p.first_name), '')
  from public.pending_embeddings(100) e join public.profiles p on p.id = e.user_id;
$$;
create function pg_temp.changes(p_who text) returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  select string_agg(line, E'\n') into v_out
  from jsonb_array_elements_text(public.notice_changes()) x(line);
  perform tests.as_postgres();
  return coalesce(v_out, '');
end $$;

update public.cities set is_open = true, weekly_matching_open = true where code = 'blr';
select pg_temp.member('asha', '+919800092101', 'woman');
select pg_temp.member('arjun', '+919800092102', 'man');
select pg_temp.member('meera', '+919800092103', 'woman');
select pg_temp.member('dev', '+919800092104', 'man');

-- A chat between the first two with a message waiting for the model's look.
update public.app_config set value = 'true' where key = 'chat_ai_screening';
do $$
declare v_intro uuid := tests.create_intro(pg_temp.t('meera'), pg_temp.t('dev'), 'mutual');
  v_date uuid; v_slot uuid; v_conv uuid; v_message uuid := gen_random_uuid();
begin
  update public.introductions set mutual_at = now() where id = v_intro;
  v_date := public.create_date(v_intro);
  with v as (
    insert into public.venues (name, city_code, area_id, address)
    select 'Model Cafe', 'blr', a.id, '2 Model Road' from public.areas a
    where a.city_code = 'blr' and a.name = 'Indiranagar' returning id
  )
  insert into public.venue_slots (venue_id, starts_at, capacity)
  select v.id, now() + interval '2 days', 4 from v returning id into v_slot;
  update public.dates set status = 'booked', confirmed_at = now(), slot_id = v_slot
  where id = v_date;
  select id into v_conv from public.conversations where date_id = v_date;
  insert into public.messages (id, conversation_id, sender_id, body)
  values (v_message, v_conv, pg_temp.t('meera'), 'see you there');
  insert into public.chat_screens (message_id) values (v_message);
end $$;

select ok(public.in_matching_pool(pg_temp.t('asha')), 'agreed, she is in the pool');
select is(public.hand_pick_problem(pg_temp.t('asha'), pg_temp.t('arjun')), null,
  'and can be introduced by hand');
select is(pg_temp.changes('asha'), '', 'nothing has changed for her');

-- A round approved and waiting to be sent.
with r as (
  insert into public.match_runs (city_code, kind, week_start, params, status)
  values ('blr', 'manual', (now() at time zone 'Asia/Kolkata')::date, '{}', 'approved')
  returning id
)
select pg_temp.keep('run', id) from r;
insert into public.introductions (run_id, city_code, a_id, b_id, status, note_for_a, note_for_b)
select pg_temp.t('run'), 'blr', least(x.a, x.b), greatest(x.a, x.b), 'approved', 'a', 'b'
from (values (pg_temp.t('asha'), pg_temp.t('arjun'))) x(a, b);

-- The notice moves on; only Arjun agrees to the new one so far.
update public.app_config set value = '"v99"' where key = 'consent_notice_version';
select pg_temp.agree('arjun');

select ok(not public.in_matching_pool(pg_temp.t('asha')), 'not agreed: not in the weekly pool');
select ok(public.in_matching_pool(pg_temp.t('arjun')), 'agreed: still in it');
select is(public.hand_pick_problem(pg_temp.t('arjun'), pg_temp.t('asha')),
  'One of them has not agreed to the current privacy notice yet.', 'nor picked by hand');
select tests.authenticate(tests.create_staff('own921@test.invalid', 'owner'));
select throws_ok(format($$ select public.admin_create_intro(%L, %L, 'You both.', 'You both.') $$,
  pg_temp.t('asha'), pg_temp.t('arjun')), 'P0001', 'invalid_pair', 'the desk is refused');
select is(
  public.admin_match_wants(array[pg_temp.t('asha'), pg_temp.t('arjun')]) -> pg_temp.t('asha')::text
    ->> 'problem',
  'Has not agreed to the current privacy notice yet.', 'and is told who has not agreed');
select is(
  public.admin_match_wants(array[pg_temp.t('asha'), pg_temp.t('arjun')]) -> pg_temp.t('arjun')::text
    ->> 'problem',
  null, 'not said of someone who has');
select tests.as_postgres();

select is(public.send_drop(pg_temp.t('run')) ->> 'cancelled', '1',
  'a pair made before she was asked is not sent');
select is((select count(*)::int from public.notifications
    where user_id in (pg_temp.t('asha'), pg_temp.t('arjun')) and kind = 'weekly_drop'), 0,
  'and nobody is told of one');

select is(pg_temp.waiting_to_embed(), 'Arjun',
  'only the words of those who agreed wait for the embedding model');
select is(public.claim_chat_screen(), '[]'::jsonb,
  'a chat with someone who has not agreed goes to no model');
select pg_temp.agree('meera');
select is(public.claim_chat_screen(), '[]'::jsonb, 'until both have');
select pg_temp.agree('dev');
select is(jsonb_array_length(public.claim_chat_screen()), 1, 'then it does');

-- A check she started before the notice moved takes no picture.
insert into public.verifications (user_id, provider, provider_ref, status, step)
values (pg_temp.t('asha'), 'manual', 'ref-921', 'pending', 'selfie');
select throws_ok(format($$ select public.verification_for_selfie(%L, 'ref-921') $$,
  pg_temp.t('asha')), 'P0001', 'consent_required', 'no selfie is read for her');

-- What she keeps without agreeing.
select lives_ok(format($$ select public.request_export(%L, 'https://api.example.test') $$,
  pg_temp.t('asha')), 'she can ask for a copy of her data');
select tests.authenticate(pg_temp.t('asha'));
select lives_ok($$ select public.get_export() $$, 'and see that it is coming');
select tests.as_postgres();

-- And what she is told.
select is(pg_temp.changes('asha'), 'We have asked everyone to read the notice and agree again.',
  'a round with nothing new in it says so');
update public.app_config set value = '"our own server in Pune"' where key = 'legal_hosting';
update public.app_config set value = '45' where key = 'hard_delete_after_days';
select matches(pg_temp.changes('asha'), 'Where your data is kept: now our own server in Pune\.',
  'where the data moved to');
select matches(pg_temp.changes('asha'), 'erased after 45 days, not 30', 'and how much longer');
select doesnt_match(pg_temp.changes('asha'), 'name on your ID',
  'not what the notice she agreed to already said');

-- Someone whose agreement is from before the name on the ID was in it.
insert into public.consents (user_id, purpose, notice_version, granted, created_at)
values (pg_temp.t('asha'), 'core_service', 'v2', true, clock_timestamp());
select matches(pg_temp.changes('asha'), 'name on your ID', 'an older agreement hears of the words');
select matches(pg_temp.changes('asha'), 'café you book is told', 'and of the café');

select pg_temp.agree('asha');
select ok(public.in_matching_pool(pg_temp.t('asha')), 'agreed again, she is back');
select is(pg_temp.changes('asha'), '', 'with nothing left to tell');

update public.app_config set value = '"v200"' where key = 'consent_notice_version';
select ok(not public.has_core_consent(pg_temp.t('asha')), 'asked once more');
select lives_ok(format($$ select public.delete_account(%L) $$, pg_temp.t('asha')),
  'and she can delete the account instead');

select * from finish();
rollback;
