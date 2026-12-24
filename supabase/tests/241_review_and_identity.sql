-- What a reviewer sees, a refusal that holds, staff not doubling up, and the
-- identity check made by video call.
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

create function pg_temp.refused(p_who text, p_sql text, p_code text, p_what text)
returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  v_out := throws_ok(p_sql, 'P0001', p_code, p_what);
  perform tests.as_postgres();
  return v_out;
end $$;

-- A member waiting for review, with a passed video check and a selfie.
create function pg_temp.applicant(p_name text, p_no int) returns void language plpgsql as $$
declare
  v_id uuid := tests.create_member('+9197241000' || lpad(p_no::text, 2, '0'), 'interview_done');
  v_photo uuid;
  v_check uuid;
begin
  update public.profiles set first_name = initcap(p_name), intent = 'serious',
    height_cm = 168, languages = array['English', 'Kannada'],
    area_id = (select id from public.areas where city_code = 'blr' and name = 'Indiranagar')
  where id = v_id;
  update public.private_details set legal_name = initcap(p_name) || ' Rao' where user_id = v_id;
  for i in 0..2 loop
    v_photo := gen_random_uuid();
    insert into public.photos (user_id, id, storage_path, position, moderation, has_face,
      width, height)
    values (v_id, v_photo, v_id || '/checked/' || v_photo || '.jpg', i, 'pending', true,
      800, 1000);
  end loop;
  insert into public.profile_prompts (user_id, prompt_id, position, answer)
  select v_id, q.id, row_number() over () - 1, 'An answer about the weekend.'
  from (select id from public.prompts order by id limit 3) q;
  insert into public.interview_answers (user_id, question_id, written)
  select v_id, q.id, 'Sundays are for long walks around the lake, then a slow breakfast with the papers.' from public.interview_questions q
  where q.kind = 'written' order by q.sort limit 1;
  insert into public.verifications (user_id, provider, provider_ref, status, step,
    liveness_passed, reviewed_by, selfie_at, completed_at, dob)
  values (v_id, 'manual', 'r241-' || p_name, 'passed', 'call', true, pg_temp.t('safety'),
    now(), now(), date '1997-05-01')
  returning id into v_check;
  insert into storage.objects (bucket_id, name)
  values ('selfies', v_id || '/' || v_check || '.jpg');
  update public.profiles set onboarding_state = 'profile_submitted',
    profile_submitted_at = now() where id = v_id;
  perform pg_temp.keep(p_name, v_id);
  perform pg_temp.keep(p_name || '_v', v_check);
end $$;

create function pg_temp.queued(p_name text) returns jsonb language sql as $$
  select x from jsonb_array_elements(
    pg_temp.call('reviewer', 'select public.admin_review_queue()')) x
  where x ->> 'user_id' = pg_temp.t(p_name)::text;
$$;

create function pg_temp.selfies_seen(p_who text) returns int language plpgsql as $$
declare v_n int;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  select count(*) into v_n from storage.objects where bucket_id = 'selfies';
  perform tests.as_postgres();
  return v_n;
end $$;

grant execute on function pg_temp.t(text) to authenticated;

update public.cities set is_open = true where code = 'blr';
select pg_temp.keep('reviewer', tests.create_staff('rev241@test.invalid', 'reviewer'));
select pg_temp.keep('reviewer2', tests.create_staff('rev241b@test.invalid', 'reviewer'));
select pg_temp.keep('safety', tests.create_staff('saf241@test.invalid', 'safety'));
select pg_temp.keep('safety2', tests.create_staff('saf241b@test.invalid', 'safety'));
select pg_temp.keep('owner', tests.create_staff('own241@test.invalid', 'owner'));

select pg_temp.applicant('asha', 1);
select pg_temp.applicant('mira', 2);
select pg_temp.applicant('nila', 3);

---------------------------------------------------------------------------
-- What the reviewer sees
---------------------------------------------------------------------------
select is(pg_temp.queued('asha') ->> 'intent', 'serious', 'what they are looking for');
select is(pg_temp.queued('asha') ->> 'height_cm', '168', 'height');
select is(pg_temp.queued('asha') #>> '{languages,1}', 'Kannada', 'languages');
select is(pg_temp.queued('asha') #>> '{interview,0,answer}', 'Sundays are for long walks around the lake, then a slow breakfast with the papers.',
  'and what they wrote');
select is(pg_temp.queued('asha') #>> '{verification,name_match}', 'true',
  'a video check says whether the names agree');
select is(pg_temp.queued('asha') #>> '{verification,checked_by}', 'saf241@test.invalid',
  'and who made the call');
select is(pg_temp.queued('asha') #>> '{verification,selfie}', 'true', 'there is a selfie');

select is(pg_temp.selfies_seen('reviewer'), 3, 'reviewers may see selfies under review');
select is(pg_temp.call('reviewer', format('select to_jsonb(public.admin_review_selfie(%L))',
  pg_temp.t('asha'))) #>> '{}', pg_temp.t('asha') || '/' || pg_temp.t('asha_v') || '.jpg',
  'and are told where it is');
select is((select count(*)::int from public.audit_log where action = 'selfie_viewed'
           and target_id = pg_temp.t('asha')::text), 1, 'which is logged');

---------------------------------------------------------------------------
-- Two reviewers
---------------------------------------------------------------------------
select is(pg_temp.call('reviewer', format('select public.admin_claim(''review'', %L)',
  pg_temp.t('asha'))) ->> 'mine', 'true', 'the first to open it has it');
select is(pg_temp.call('reviewer2', format('select public.admin_claim(''review'', %L)',
  pg_temp.t('asha'))) ->> 'by', 'rev241@test.invalid', 'the second is told who');
select is(pg_temp.call('reviewer2', format(
  'select public.admin_claim(''review'', %L, true)', pg_temp.t('asha'))) ->> 'mine', 'true',
  'and may take it over');
select pg_temp.refused('safety', format('select public.admin_claim(''review'', %L)',
  pg_temp.t('asha')), 'not_allowed', 'other roles don''t claim profiles');

---------------------------------------------------------------------------
-- Request changes, or refuse for good
---------------------------------------------------------------------------
select pg_temp.call('reviewer', format(
  'select public.admin_review_profile(%L, ''request_changes'', ''A clearer first photo.'')',
  pg_temp.t('mira')));
select is(pg_temp.call('mira', 'select public.submit_profile()') ->> 'state',
  'profile_submitted', 'after a request for changes it can be sent again');

select pg_temp.call('reviewer', format(
  'select public.admin_review_profile(%L, ''reject'', ''Photos of someone else.'')',
  pg_temp.t('asha')));
select ok((select rejected_final_at is not null from public.profiles
           where id = pg_temp.t('asha')), 'a refusal is recorded as final');
select pg_temp.refused('asha', 'select public.submit_profile()', 'profile_refused',
  'and the profile can''t be sent again');
select ok(exists (select 1 from public.notifications
  where user_id = pg_temp.t('asha') and kind = 'staff_message'
    and payload ->> 'text' like '%write to us%'), 'they are told how to appeal');
select is(pg_temp.selfies_seen('reviewer'), 2, 'its selfie is closed again');
select is(pg_temp.call('reviewer2', format('select public.admin_review_decided(%L)',
  pg_temp.t('asha'))) ->> 'decision', 'reject', 'the other reviewer learns what was decided');
select is(pg_temp.call('reviewer2', format('select public.admin_review_decided(%L)',
  pg_temp.t('asha'))) ->> 'first_name', 'Asha', 'and about whom');

select pg_temp.call('asha',
  'select public.contact_support(''help'', ''Those photos are of me.'')');
select is((select x ->> 'status' || ' ' || jsonb_array_length(x -> 'appeals')
  from jsonb_array_elements(pg_temp.call('safety',
    'select public.admin_restricted_members()')) x
  where x ->> 'user_id' = pg_temp.t('asha')::text), 'rejected 1',
  'safety see the refusal and the appeal together');
select pg_temp.refused('reviewer', format(
  'select to_jsonb(public.admin_reopen_profile(%L, ''She is who she says.''))',
  pg_temp.t('asha')), 'not_allowed', 'reviewers can''t undo it');
select pg_temp.call('safety', format(
  'select to_jsonb(public.admin_reopen_profile(%L, ''She is who she says.''))',
  pg_temp.t('asha')));
select is(pg_temp.call('asha', 'select public.submit_profile()') ->> 'state',
  'profile_submitted', 'once reopened it can be sent in');

---------------------------------------------------------------------------
-- A concern for the safety team
---------------------------------------------------------------------------
select ok(pg_temp.call('reviewer', format(
  'select public.admin_review_flag(%L, ''underage'', ''Looks about seventeen.'')',
  pg_temp.t('nila'))) ? 'report_id', 'a reviewer sends it on');
select is((select priority::text || ' ' || context_type from public.reports
  where reported_id = pg_temp.t('nila')), 'p0 profile', 'to the safety queue');
select is(pg_temp.queued('nila') ->> 'with_safety', 'true', 'the review queue says so');
select pg_temp.refused('reviewer', format(
  'select public.admin_review_profile(%L, ''approve'')', pg_temp.t('nila')), 'with_safety',
  'and it isn''t approved meanwhile');
select pg_temp.refused('reviewer', format(
  'select public.admin_review_flag(%L, ''fake'', ''Sent twice.'')', pg_temp.t('nila')),
  'already_sent', 'once is enough');

---------------------------------------------------------------------------
-- The video call
---------------------------------------------------------------------------
select pg_temp.keep('call', tests.create_member('+919724100009', 'phone_verified'));
-- As it is at this step: gender hasn't been asked for yet.
update public.profiles set gender = null where id = pg_temp.t('call');
insert into public.verifications (id, user_id, provider, provider_ref, status, step,
  selfie_at, attempts)
values ('00000000-0000-0000-0000-000000000241', pg_temp.t('call'), 'manual', 'r241-call',
  'pending', 'call', now(), 1);
select pg_temp.keep('call_v', '00000000-0000-0000-0000-000000000241');

select pg_temp.call('safety', format('select public.admin_claim(''verification'', %L)',
  pg_temp.t('call_v')));
select is((select x #>> '{claim,by}' from jsonb_array_elements(pg_temp.call('safety2',
  'select public.admin_verification_queue()')) x
  where x ->> 'verification_id' = pg_temp.t('call_v')::text), 'saf241@test.invalid',
  'a colleague sees who is calling');
select pg_temp.refused('safety2', format(
  'select public.admin_verification_missed(%L)', pg_temp.t('call_v')), 'already_claimed',
  'and can''t record over them');
select pg_temp.call('safety', format(
  'select public.admin_verification_missed(%L, ''Rang twice.'')', pg_temp.t('call_v')));
select is((select x ->> 'call_note_by' from jsonb_array_elements(pg_temp.call('safety2',
  'select public.admin_verification_queue()')) x
  where x ->> 'verification_id' = pg_temp.t('call_v')::text), 'saf241@test.invalid',
  'the note carries a name');

select is(pg_temp.call('safety2', format(
  'select public.admin_verify_member(%L, ''pass'', ''1996-02-01'', ''Test Rao'', ''passport'', '
  || '''1234'', true, null, ''man'')', pg_temp.t('call_v'))) ->> 'status', 'passed',
  'the check passes with the gender on the ID');
select is((select doc_gender from public.verifications where id = pg_temp.t('call_v')), 'man',
  'which is kept');
update public.profiles set gender = 'woman' where id = pg_temp.t('call');
select is((select count(*)::int from public.moderation_queue
  where user_id = pg_temp.t('call') and reason = 'gender_mismatch'), 0, 'not compared yet');
update public.profiles set onboarding_state = 'profile_submitted', profile_submitted_at = now()
where id = pg_temp.t('call');
select is((select count(*)::int from public.moderation_queue
  where user_id = pg_temp.t('call') and reason = 'gender_mismatch'), 1,
  'a different gender on the profile is flagged when it is sent in');

---------------------------------------------------------------------------
-- Flagged items say who
---------------------------------------------------------------------------
update public.profiles set onboarding_state = 'active' where id = pg_temp.t('call');
select public.queue_for_review('profile', pg_temp.t('mira'), pg_temp.t('mira'), 'other');
update public.profiles set onboarding_state = 'active' where id = pg_temp.t('mira');
select is((select x ->> 'city_code' || ' ' || (x ? 'age') || ' ' || (x ->> 'refused_30d')
    || ' ' || (x ? 'main_photo_path')
  from jsonb_array_elements(pg_temp.call('reviewer',
    'select public.admin_moderation_queue()')) x
  where x ->> 'user_id' = pg_temp.t('mira')::text limit 1), 'blr true 0 true',
  'the flag queue says who it is about');

select * from finish();
rollback;
