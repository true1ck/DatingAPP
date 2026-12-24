-- Changes waiting for a check, event places and picks, codes used from the
-- waitlist, and the smaller things members' own screens read.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

create function pg_temp.keep(p_name text, p_value text) returns void language sql as $$
  select set_config('t.' || p_name, p_value, true);
$$;

create function pg_temp.call(p_who text, p_sql text) returns jsonb language plpgsql as $$
declare v_result jsonb;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  execute p_sql into v_result;
  perform tests.as_postgres();
  return v_result;
end $$;

create function pg_temp.run(p_who text, p_sql text) returns void language plpgsql as $$
begin
  perform tests.authenticate(pg_temp.t(p_who));
  execute p_sql;
  perform tests.as_postgres();
end $$;

create function pg_temp.refused(p_who text, p_sql text, p_code text, p_what text)
returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  v_out := throws_ok(p_sql, 'P0001', p_code, p_what);
  perform tests.as_postgres();
  return v_out;
end $$;

create function pg_temp.member(p_name text, p_phone text, p_gender public.gender,
  p_wants public.gender[], p_state public.onboarding_state default 'active')
returns uuid language plpgsql as $$
declare v_id uuid := tests.create_member(p_phone, p_state, p_gender);
begin
  update public.profiles set first_name = initcap(p_name), interested_in = p_wants,
    is_reviewed = p_state in ('approved', 'active'),
    area_id = (select id from public.areas where city_code = 'blr' order by name limit 1)
  where id = v_id;
  perform pg_temp.keep(p_name, v_id::text);
  return v_id;
end $$;

select pg_temp.member('asha', '+919800000001', 'woman', '{man}');
select pg_temp.member('ravi', '+919800000002', 'man', '{woman}');
select pg_temp.keep('reviewer', tests.create_staff('rev800@test.invalid', 'reviewer')::text);
select pg_temp.keep('intro', tests.create_intro(pg_temp.t('asha'), pg_temp.t('ravi'))::text);

update public.profiles set job_title = 'Designer', company = 'Acme', education = 'NID'
where id = pg_temp.t('asha');
insert into public.profile_prompts (user_id, prompt_id, answer, position, moderation)
select pg_temp.t('asha'), x.id, 'The first answer number ' || x.n, x.n - 1, 'approved'
from (select id, row_number() over (order by id)::int as n from public.prompts
      where is_active order by id limit 3) x;
select pg_temp.keep('prompt', (select id::text from public.profile_prompts
  where user_id = pg_temp.t('asha') and position = 0));
select pg_temp.keep('question', (select gen_random_uuid()::text));
select set_config('t.prompt_id', (select prompt_id from public.profile_prompts
  where id = pg_temp.t('prompt')), true);

create function pg_temp.seen() returns jsonb language sql as $$
  select pg_temp.call('ravi',
    format('select public.get_profile(%L)', pg_temp.t('asha')));
$$;
create function pg_temp.queued(p_reason text) returns uuid language sql as $$
  select id from public.moderation_queue
  where user_id = pg_temp.t('asha') and reason = p_reason and status = 'pending';
$$;

---------------------------------------------------------------------------
-- Work and education wait for their check
---------------------------------------------------------------------------
select pg_temp.run('asha', format(
  $$ update public.profiles set job_title = 'Chief Designer', company = 'Globex'
     where id = %L $$, pg_temp.t('asha')));
select is(pg_temp.seen() #>> '{basics,job_title}', 'Designer',
  'others still see the approved title');
select is(pg_temp.seen() #>> '{basics,company}', 'Acme', 'and employer');
select is(pg_temp.call('ravi', format(
    'select to_jsonb(v) from public.public_profiles v where id = %L', pg_temp.t('asha')))
  ->> 'job_title', 'Designer', 'through the view too');
select is(pg_temp.call('asha', format('select public.get_profile(%L)', pg_temp.t('asha')))
  ->> 'changes_held', 'true', 'she is told something is waiting');
select is(pg_temp.seen() ->> 'changes_held', 'false', 'nobody else is');

select pg_temp.run('asha', format(
  $$ update public.profiles set education = null where id = %L $$, pg_temp.t('asha')));
select is(pg_temp.seen() #>> '{basics,education}', null, 'something taken off goes at once');

select pg_temp.run('reviewer', format('select public.admin_moderate(%L, ''approve'')',
  pg_temp.queued('profile_text_edited')));
select is(pg_temp.seen() #>> '{basics,job_title}', 'Chief Designer', 'approved, it shows');
select is((select count(*)::int from public.held_profile_text), 0, 'nothing is held');

select pg_temp.run('asha', format(
  $$ update public.profiles set job_title = 'Something rude' where id = %L $$,
  pg_temp.t('asha')));
select pg_temp.run('reviewer', format('select public.admin_moderate(%L, ''reject'', ''No.'')',
  pg_temp.queued('profile_text_edited')));
select is(pg_temp.seen() #>> '{basics,job_title}', 'Chief Designer',
  'refused, it never shows');
select pg_temp.run('asha', format(
  $$ update public.profiles set job_title = 'Designer again' where id = %L $$,
  pg_temp.t('asha')));
select is(pg_temp.seen() #>> '{basics,job_title}', 'Chief Designer', 'nor does the fix yet');
update public.profiles set onboarding_state = 'profile_submitted' where id = pg_temp.t('asha');
update public.profiles set onboarding_state = 'active' where id = pg_temp.t('asha');
select is(pg_temp.seen() #>> '{basics,job_title}', 'Designer again',
  'until the whole profile is approved again');

---------------------------------------------------------------------------
-- An edited answer keeps the old one in view
---------------------------------------------------------------------------
select pg_temp.run('asha', format(
  'select public.save_prompt(0::smallint, %L, ''A brand new answer to read'')',
  current_setting('t.prompt_id')));
select is(pg_temp.seen() #>> '{prompts,0,answer}', 'The first answer number 1',
  'the approved answer stays while the new one waits');
select is(jsonb_array_length(pg_temp.seen() -> 'prompts'), 3, 'and none goes missing');
select pg_temp.run('asha', format(
  'select public.save_prompt(0::smallint, %L, ''A second change before a check'')',
  current_setting('t.prompt_id')));
select is(pg_temp.seen() #>> '{prompts,0,answer}', 'The first answer number 1',
  'however often it changes');
select lives_ok(format('select pg_temp.run(''ravi'', %L)', format(
  'select public.respond_to_intro(%L, ''yes'', ''prompt'', %L)',
  pg_temp.t('intro'), pg_temp.t('prompt'))), 'what he sees, he can say yes to');
select is((select target_question from public.intro_responses
  where intro_id = pg_temp.t('intro') and user_id = pg_temp.t('ravi')),
  (select question from public.prompts where id = current_setting('t.prompt_id')),
  'with its question');
select pg_temp.run('reviewer', format('select public.admin_moderate(%L, ''approve'')',
  (select id from public.moderation_queue where item_id = pg_temp.t('prompt')
   and status = 'pending')));
select is(pg_temp.seen() #>> '{prompts,0,answer}', 'A second change before a check',
  'approved, the new one shows');
select pg_temp.run('asha', format(
  'select public.save_prompt(0::smallint, %L, ''A change that is refused'')',
  current_setting('t.prompt_id')));
select pg_temp.run('reviewer', format('select public.admin_moderate(%L, ''reject'', ''No.'')',
  (select id from public.moderation_queue where item_id = pg_temp.t('prompt')
   and status = 'pending')));
select is(jsonb_array_length(pg_temp.seen() -> 'prompts'), 2, 'a refused one is not shown');

---------------------------------------------------------------------------
-- Events: the place you would get, and whom you may pick
---------------------------------------------------------------------------
select pg_temp.member('meera', '+919800000003', 'woman', '{man}');
select pg_temp.member('zoya', '+919800000004', 'woman', '{woman}');
select pg_temp.member('kiran', '+919800000005', 'man', '{woman}');
select pg_temp.member('dev', '+919800000006', 'man', '{man}');

insert into public.venues (name, city_code, area_id, address)
select 'Hall', 'blr', id, '2 Road' from public.areas where city_code = 'blr' limit 1;
with partner as (
  insert into public.partners (name, city_code, kind, contact_email, vetted_at, vetting) values ('Run Club', 'blr', 'run_club', 'run@test.invalid', now(), '{"video_call": true, "two_references": true, "venue_permission": true, "code_of_conduct": true}')
  returning id),
event as (
  insert into public.events (partner_id, venue_id, city_code, title, description, starts_at,
    ends_at, capacity, target_women_share, price_paise, approved_at, picks_close_at)
  select partner.id, v.id, 'blr', 'Morning run', 'Five easy kilometres.',
    now() + interval '5 days', now() + interval '5 days 2 hours', 4, 0.5, 0, now(),
    now() + interval '7 days'
  from partner, public.venues v where v.name = 'Hall'
  returning id)
select pg_temp.keep('event', id::text) from event;
insert into public.event_rsvps (event_id, user_id, status)
select pg_temp.t('event'), pg_temp.t(who), 'going' from unnest(array['asha', 'meera']) who;

create function pg_temp.event(p_who text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.get_event(%L)', pg_temp.t('event')));
$$;
select is(pg_temp.event('zoya') ->> 'spots_left', '2', 'two places are free');
select is(pg_temp.event('zoya') ->> 'room', 'false', 'but they are held for men');
select is(pg_temp.event('kiran') ->> 'room', 'true', 'who get one');

update public.events set starts_at = now() - interval '3 hours',
  ends_at = now() - interval '1 hour', picks_close_at = now() + interval '47 hours'
where id = pg_temp.t('event');
insert into public.event_rsvps (event_id, user_id, status)
select pg_temp.t('event'), pg_temp.t(who), 'going'
from unnest(array['ravi', 'kiran', 'zoya', 'dev']) who;
update public.event_rsvps set checked_in_at = now() where event_id = pg_temp.t('event');

create function pg_temp.pickable(p_who text) returns text language sql as $$
  select string_agg(x #>> '{person,first_name}', ',' order by x #>> '{person,first_name}')
  from jsonb_array_elements(pg_temp.call(p_who,
    format('select public.get_event_people(%L)', pg_temp.t('event')))) x
  where (x ->> 'pickable')::boolean;
$$;
select is(pg_temp.pickable('meera'), 'Dev,Kiran,Ravi', 'she may tick the men');
select is(pg_temp.pickable('kiran'), 'Asha,Meera,Zoya', 'what others want is not told');
select is(pg_temp.pickable('asha'), 'Dev,Kiran',
  'not someone she has already been introduced to');
select is((select count(*)::int from jsonb_array_elements(pg_temp.call('meera',
    format('select public.get_event_people(%L)', pg_temp.t('event'))))), 5,
  'everyone is still listed, so they can be reported');
select pg_temp.refused('meera', format(
  'select public.submit_event_picks(%L, array[%L]::uuid[])', pg_temp.t('event'),
  pg_temp.t('asha')), 'invalid_pick', 'the list is not only the screen''s');
select lives_ok(format('select pg_temp.run(''meera'', %L)', format(
  'select public.submit_event_picks(%L, array[%L]::uuid[])',
  pg_temp.t('event'), pg_temp.t('kiran'))), 'a man can be ticked');

---------------------------------------------------------------------------
-- A code used from the waitlist
---------------------------------------------------------------------------
select pg_temp.member('nila', '+919800000010', 'woman', '{man}', 'phone_verified');
select pg_temp.member('uma', '+919800000011', 'woman', '{man}', 'phone_verified');
update public.profiles set city_code = 'pnq', area_id = null where id = pg_temp.t('uma');
update public.cities set is_open = (code = 'blr');
insert into public.waitlist (phone_e164, city_code, gender, source, created_at)
values ('+919800000010', 'blr', 'woman', 'organic', now() - interval '2 days'),
       ('+919800000011', 'pnq', 'woman', 'organic', now() - interval '2 days');
insert into public.invites (code, inviter_id, expires_at)
values ('INVITE22', pg_temp.t('asha'), now() + interval '7 days'),
       ('INVITE33', pg_temp.t('asha'), now() + interval '7 days');

select pg_temp.call('nila', 'select public.redeem_code(''INVITE22'')');
select isnt((select admitted_at from public.waitlist where phone_e164 = '+919800000010'),
  null, 'their place in the line closes');
select is((select count(*)::int from public.notifications
  where user_id = pg_temp.t('nila') and kind = 'waitlist_admitted'), 0, 'without a message');

select pg_temp.refused('uma', 'select public.redeem_code(''INVITE33'')', 'other_city',
  'a code for another city asks first');
select is((select redeemed_at from public.invites where code = 'INVITE33'), null,
  'and is not spent');
select is(pg_temp.call('uma', 'select public.redeem_code(''INVITE33'', true)') ->> 'city_code',
  'blr', 'agreed, it is used');
select is((select city_code from public.profiles where id = pg_temp.t('uma')), 'blr',
  'and they join that city');
select is((select city_code || ' ' || (admitted_at is not null)::text from public.waitlist
  where phone_e164 = '+919800000011'), 'blr true', 'as does their place');

-- Rows left open before this: closed by the next admission, silently.
select pg_temp.member('old', '+919800000012', 'woman', '{man}');
insert into public.waitlist (phone_e164, city_code, gender, source, created_at)
values ('+919800000012', 'blr', 'woman', 'organic', now() - interval '9 days');
select public.admit_waitlist('blr');
select isnt((select admitted_at from public.waitlist where phone_e164 = '+919800000012'),
  null, 'a member''s row is closed');
select is((select count(*)::int from public.notifications
  where user_id = pg_temp.t('old') and kind = 'waitlist_admitted'), 0,
  'and they are not told it is their turn');

---------------------------------------------------------------------------
-- What the member's own screens read
---------------------------------------------------------------------------
select is(pg_temp.call('asha', 'select public.get_week_intros()') ->> 'had_intros', 'true',
  'a hand-picked introduction counts');
select is(pg_temp.call('meera', 'select public.get_week_intros()') ->> 'had_intros', 'false',
  'none yet');

select lives_ok($$ select pg_temp.run('asha',
  'select public.contact_support(''appeal'', ''Please look at this again.'')') $$,
  'an appeal is a topic');
select is((select topic from public.support_requests where user_id = pg_temp.t('asha')),
  'appeal', 'and is filed as one');

insert into public.payments (user_id, event_id, purpose, amount_paise, status, idempotency_key)
values (pg_temp.t('asha'), pg_temp.t('event'), 'event_ticket', 10000, 'captured', 'k800');
select is((select value ->> 'place' from jsonb_each(
    pg_temp.call('asha', 'select public.get_receipt_summaries()'))), 'Morning run',
  'a receipt says what it was for');
select is(pg_temp.call('ravi', 'select public.get_receipt_summaries()'), '{}'::jsonb,
  'only their own');

select * from finish();
rollback;
