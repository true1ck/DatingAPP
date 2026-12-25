-- Staff read date feedback, each view holding only what members agreed to; and
-- a reviewer opens two whole profiles side by side.
begin;
select no_plan();

create temp table ids (who text primary key, id uuid not null);
grant select on ids to authenticated;
insert into ids select 'asha', tests.create_member('+919870000001', 'active', 'woman');
insert into ids select 'bela', tests.create_member('+919870000002', 'active', 'woman');
insert into ids select 'ravi', tests.create_member('+919870000003', 'active', 'man');
insert into ids select 'dev', tests.create_member('+919870000004', 'active', 'man');
update public.profiles set first_name = initcap(i.who),
  area_id = (select id from public.areas where city_code = 'blr' and name = 'Indiranagar')
from ids i where i.id = profiles.id;
insert into ids select 'owner', tests.create_staff('fb-owner@example.test', 'owner');
insert into ids select 'safety', tests.create_staff('fb-safety@example.test', 'safety');
insert into ids select 'reviewer', tests.create_staff('fb-reviewer@example.test', 'reviewer');

create function pg_temp.id(p text) returns uuid language sql as $$
  select id from ids where who = p
$$;

-- Asha agreed to research; Bela did not.
insert into public.consents (user_id, purpose, notice_version, granted)
values (pg_temp.id('asha'), 'research', 'v1', true),
       (pg_temp.id('bela'), 'research', 'v1', false);

insert into ids select 'intro1', tests.create_intro(pg_temp.id('asha'), pg_temp.id('ravi'), 'closed');
insert into ids select 'intro2', tests.create_intro(pg_temp.id('bela'), pg_temp.id('dev'), 'closed');
insert into ids select 'date1', tests.create_date(pg_temp.id('intro1'));
insert into public.dates (intro_id, offered_slot_ids, status)
values (pg_temp.id('intro2'), '{}', 'completed');

insert into public.feedback (date_id, user_id, showed_up, meet_again, matched_profile, felt_safe, comment)
values (pg_temp.id('date1'), pg_temp.id('asha'), true, 'yes', 'yes', true, 'We talked for hours.');
insert into public.feedback (date_id, user_id, showed_up, meet_again, matched_profile, felt_safe, comment)
values ((select id from public.dates where intro_id = pg_temp.id('intro2')), pg_temp.id('bela'),
        true, 'no', 'no', false, 'Photos were years old.');
-- An answer only to a no-show claim is not date feedback.
insert into public.feedback (date_id, user_id, was_there)
values (pg_temp.id('date1'), pg_temp.id('ravi'), true);

create function pg_temp.page(p_show text) returns jsonb language sql as $$
  select public.admin_date_feedback(p_show)
$$;

grant execute on function pg_temp.page(text), pg_temp.id(text) to authenticated;
select tests.authenticate(pg_temp.id('owner'));
select is(pg_temp.page('matching') #>> '{totals,answers}', '2', 'the counts are of everyone');
select is(pg_temp.page('matching') #>> '{totals,research}', '1', 'and say how many may be studied');
select is(pg_temp.page('matching') #>> '{totals,felt_unsafe}', '1', 'one felt unsafe');
select is(jsonb_array_length(pg_temp.page('matching') -> 'rows'), 1,
  'the matching view holds only those who agreed to research');
select is(pg_temp.page('matching') #>> '{rows,0,comment}', 'We talked for hours.', 'with their words');
select is(pg_temp.page('matching') #>> '{rows,0,other}', 'Ravi', 'and who it was about');
select is(jsonb_array_length(pg_temp.page('concerns') -> 'rows'), 1,
  'the concerns view holds what is about safety');
select is(pg_temp.page('concerns') #>> '{rows,0,member}', 'Bela',
  'from anyone, research or not');
select throws_ok($$ select public.admin_date_feedback('all') $$, 'P0001', 'invalid_value',
  'there is no view of everything');
select is(public.admin_date_feedback('matching', 'pnq') #>> '{totals,answers}', '0', 'by city');

select tests.authenticate(pg_temp.id('safety'));
select is(jsonb_array_length(pg_temp.page('concerns') -> 'rows'), 1, 'safety staff read it');
select tests.authenticate(pg_temp.id('reviewer'));
select throws_ok($$ select public.admin_date_feedback() $$, 'P0001', 'not_allowed',
  'reviewers do not');
select tests.authenticate(pg_temp.id('asha'));
select throws_ok($$ select public.admin_date_feedback() $$, 'P0001', 'not_allowed',
  'nor members');
select tests.as_postgres();
select ok((select count(*) >= 1 from public.audit_log
           where action = 'feedback_read' and actor_id = pg_temp.id('owner')),
  'reading it is recorded');

---------------------------------------------------------------------------
-- Two whole profiles
---------------------------------------------------------------------------
update public.profiles set job_title = 'Engineer', company = 'Acme', education = 'BSc',
  height_cm = 170, languages = '{English,Kannada}', religion = 'Hindu', diet = 'veg',
  smoking = 'never', drinking = 'sometimes', has_children = false, wants_children = 'open',
  intent = 'serious'
where id = pg_temp.id('asha');
insert into public.photos (user_id, id, storage_path, position, moderation)
select pg_temp.id('asha'), x.id, pg_temp.id('asha') || '/checked/' || x.id || '.jpg', x.n, x.m::public.moderation_status
from (values (gen_random_uuid(), 1, 'approved'), (gen_random_uuid(), 0, 'approved'),
             (gen_random_uuid(), 2, 'pending')) x(id, n, m);
insert into public.profile_prompts (user_id, prompt_id, answer, position, moderation)
values (pg_temp.id('asha'), 'known_for', 'My filter coffee.', 0, 'approved'),
       (pg_temp.id('asha'), 'small_joy', 'Not yet looked at.', 1, 'pending');
insert into public.interview_answers (user_id, question_id, choice_ids)
values (pg_temp.id('asha'), 'weekend_style', '{cafes,reading}');
insert into public.interview_answers (user_id, question_id, written)
values (pg_temp.id('asha'), 'written_care', 'Cleaning up the lakes near home, one weekend a month.');
insert into public.preferences (user_id, attribute, importance, value)
values (pg_temp.id('asha'), 'age', 'must', '{"min": 25, "max": 35}');

select tests.authenticate(pg_temp.id('reviewer'));
select set_config('t.pair', public.admin_pair_profiles(pg_temp.id('intro1'))::text, true);
create function pg_temp.asha() returns jsonb language sql as $$
  select case when (current_setting('t.pair')::jsonb #>> '{a,id}')::uuid = pg_temp.id('asha')
    then current_setting('t.pair')::jsonb -> 'a' else current_setting('t.pair')::jsonb -> 'b' end
$$;
grant execute on function pg_temp.asha() to authenticated;
select is(jsonb_array_length(pg_temp.asha() -> 'photos'), 2, 'every approved photo');
select ok(pg_temp.asha() #>> '{photos,0}' like '%/checked/%', 'as stored paths, in order');
select is(jsonb_array_length(pg_temp.asha() -> 'prompts'), 1, 'only approved prompts');
select is(pg_temp.asha() #>> '{preferences,0,attribute}', 'age', 'what she asks of the other');
select is((select x ->> 'answer' from jsonb_array_elements(pg_temp.asha() -> 'interview') x
           where x ->> 'question' like 'Pick what your weekends%'), 'Cafés, Reading',
  'choices in words');
select is(pg_temp.asha() ->> 'religion', 'Hindu', 'the basics');
select ok(not (pg_temp.asha() ?| array['birth_date', 'phone', 'email']),
  'no birth date or contact details');
select tests.authenticate(pg_temp.id('safety'));
select throws_ok(format($$ select public.admin_pair_profiles(%L) $$, pg_temp.id('intro1')),
  'P0001', 'not_allowed', 'for those who review pairs');
select tests.as_postgres();
select is((select count(*)::int from public.audit_log
           where action = 'match_member_viewed' and actor_id = pg_temp.id('reviewer')), 2,
  'each profile read is recorded');

select * from finish();
rollback;
