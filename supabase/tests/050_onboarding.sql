-- M2: verification results, interview, preferences, photos, prompts, submission
-- and staff review.
begin;
select no_plan();

create function pg_temp.hint_of(p_sql text) returns text language plpgsql as $$
declare v_hint text;
begin
  execute p_sql;
  return null;
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint;
  return v_hint;
end $$;
grant execute on function pg_temp.hint_of(text) to authenticated;

-- Records a photo the way the upload function does.
create function pg_temp.photo(
  p_user uuid, p_position int, p_moderation public.moderation_status default 'pending',
  p_has_face boolean default null, p_matches boolean default null
) returns uuid language plpgsql as $$
declare v_id uuid := gen_random_uuid();
begin
  perform public.register_photo(p_user, v_id, p_user || '/checked/' || v_id || '.jpg',
    p_position::smallint, p_moderation, p_has_face, p_matches);
  return v_id;
end $$;

update public.cities set is_open = true where code = 'blr';

---------------------------------------------------------------------------
-- Verification
---------------------------------------------------------------------------
select set_config('t.m', tests.create_member('+919400000001', 'phone_verified', 'woman')::text, true);
update public.profiles set birth_date = null, first_name = 'Asha' where id = current_setting('t.m')::uuid;

select throws_ok(format($$ select public.start_verification(%L, 'sandbox', 'r0') $$,
  current_setting('t.m')), 'P0001', 'not_admitted', 'waitlisted people cannot verify yet');
insert into public.waitlist (phone_e164, city_code, gender, admitted_at)
values ('+919400000001', 'blr', 'woman', now());

select lives_ok(format($$ select public.start_verification(%L, 'sandbox', 'r1') $$,
  current_setting('t.m')), 'an admitted member can start');
select is(public.apply_verification_result('r1', false, false, p_failure_reason => 'face_mismatch')
  ->> 'outcome', 'failed', 'a failed check is recorded');
select is((select onboarding_state::text from public.profiles where id = current_setting('t.m')::uuid),
  'phone_verified', 'and the member stays where they were');
select lives_ok(format($$ select public.start_verification(%L, 'sandbox', 'r2') $$,
  current_setting('t.m')), 'second try');
select lives_ok(format($$ select public.start_verification(%L, 'sandbox', 'r3') $$,
  current_setting('t.m')), 'third try');
select throws_ok(format($$ select public.start_verification(%L, 'sandbox', 'r4') $$,
  current_setting('t.m')), 'P0001', 'too_many_attempts', 'three tries a day');

select is(public.apply_verification_result('r2', true, true, 0.97, false, date '1996-02-03',
  'XXXX-9012', 'Ashwini Rao', 'woman') ->> 'outcome', 'passed', 'a pass is applied');
select is((select onboarding_state::text || ' ' || birth_date from public.profiles
  where id = current_setting('t.m')::uuid), 'id_verified 1996-02-03', 'state and birth date set');
select is((select doc_last4 || ' ' || legal_name from public.private_details
  where user_id = current_setting('t.m')::uuid), '9012 Ashwini Rao', 'only the last 4 digits are kept');
select is((select count(*)::int from public.moderation_queue
  where user_id = current_setting('t.m')::uuid and reason = 'name_mismatch'), 1,
  'a different legal name is flagged for the reviewer');
select is(public.apply_verification_result('r2', false, false) ->> 'outcome', 'duplicate',
  'a replayed webhook changes nothing');
select is(public.apply_verification_result('nope', true, true) ->> 'outcome', 'unknown',
  'an unknown reference is ignored');
select throws_ok(format($$ select public.start_verification(%L, 'sandbox', 'r5') $$,
  current_setting('t.m')), 'P0001', 'already_verified', 'no need to verify twice');

-- Under age: nothing is stored about them beyond a hashed number.
select set_config('t.kid', tests.create_member('+919400000002', 'phone_verified', 'man')::text, true);
insert into public.waitlist (phone_e164, city_code, gender, admitted_at)
values ('+919400000002', 'blr', 'man', now());
select public.start_verification(current_setting('t.kid')::uuid, 'sandbox', 'kid1');
select is(public.apply_verification_result('kid1', true, true,
  p_dob => ((now() at time zone 'Asia/Kolkata')::date - interval '21 years' + interval '1 day')::date,
  p_legal_name => 'Young One') ->> 'outcome', 'underage', 'one day short of 21 is refused');
select is((select dob from public.verifications where provider_ref = 'kid1'), null,
  'their date of birth is not stored');
select is((select legal_name from public.private_details where user_id = current_setting('t.kid')::uuid),
  null, 'nor their name');
select is(public.apply_verification_result('kid1', true, true) ->> 'outcome', 'underage',
  'a retried webhook still asks for erasure');
select public.record_underage(current_setting('t.kid')::uuid, 'hash-of-kid');
select ok((select expires_at > now() + interval '89 days' from public.blocked_phones
  where phone_hash = 'hash-of-kid'), 'the number is blocked for 90 days');
select is((select count(*)::int from public.waitlist where phone_e164 = '+919400000002'), 0,
  'the waitlist entry is erased');
delete from auth.users where id = current_setting('t.kid')::uuid;
select is((select count(*)::int from public.verifications where provider_ref = 'kid1'), 0,
  'deleting the account removes the rest');

-- The 21st birthday itself is old enough.
select set_config('t.bday', tests.create_member('+919400000003', 'phone_verified', 'man')::text, true);
insert into public.waitlist (phone_e164, city_code, gender, admitted_at)
values ('+919400000003', 'blr', 'man', now());
select public.start_verification(current_setting('t.bday')::uuid, 'sandbox', 'bday1');
select is(public.apply_verification_result('bday1', true, true,
  p_dob => ((now() at time zone 'Asia/Kolkata')::date - interval '21 years')::date) ->> 'outcome',
  'passed', 'turning 21 today is enough');

---------------------------------------------------------------------------
-- Interview
---------------------------------------------------------------------------
select tests.authenticate(current_setting('t.m')::uuid);

select throws_ok($$ select public.save_interview_answer('fitness', '{daily}') $$, 'P0001',
  'invalid_choice', 'unknown options are refused');
select throws_ok($$ select public.save_interview_answer('fitness', '{often,rarely}') $$, 'P0001',
  'invalid_choice', 'single choice means one');
select throws_ok($$ select public.save_interview_answer('weekend_style', '{treks,treks}') $$,
  'P0001', 'invalid_choice', 'no repeats');
select throws_ok($$ select public.save_interview_answer('social_energy', null, 6::smallint) $$,
  'P0001', 'invalid_choice', 'the scale stops at 5');
select throws_ok($$ select public.save_interview_answer('written_week', null, null, 'Short.') $$,
  'P0001', 'too_short', 'written answers need 40 characters');
select throws_ok(format($$ select public.save_interview_answer('written_week', null, null, %L) $$,
  repeat('a', 401)), 'P0001', 'too_long', 'and stop at 400');
select throws_ok($$ select public.save_interview_answer('nope', '{a}') $$, 'P0001',
  'invalid_choice', 'unknown questions are refused');

select throws_ok($$ select public.submit_interview() $$, 'P0001', 'incomplete',
  'cannot submit an empty interview');
select ok(pg_temp.hint_of('select public.submit_interview()')::jsonb
  ?& array['area_id', 'intent', 'interested_in', 'preferences', 'question:fitness'],
  'the error lists what is missing');

select lives_ok($$
  select public.save_interview_answer(q.id,
    case when q.kind in ('single', 'multi') then array[q.options -> 0 ->> 'id'] end,
    case when q.kind = 'scale' then 3::smallint end,
    case when q.kind = 'written' then 'Long walks, home food and a book I can''t put down.' end)
  from public.interview_questions q $$, 'every question can be answered');
select lives_ok($$ select public.save_interview_answer('fitness', '{often}') $$,
  'and answered again');
select throws_ok($$ select embedding from public.interview_answers $$, '42501', null,
  'embeddings are not readable');

---------------------------------------------------------------------------
-- Preferences
---------------------------------------------------------------------------
select throws_ok($$ select public.save_preferences(
  '[{"attribute":"age","importance":"must","value":{"min":18,"max":30}}]') $$, 'P0001',
  'invalid_preference', 'nobody can ask for under-21s');
select throws_ok($$ select public.save_preferences(
  '[{"attribute":"diet","importance":"must","value":{"any_of":["keto"]}}]') $$, 'P0001',
  'invalid_preference', 'unknown values are refused');
select throws_ok($$ select public.save_preferences(
  '[{"attribute":"caste","importance":"must","value":{"any_of":["x"]}}]') $$, 'P0001',
  'invalid_preference', 'only the listed attributes exist');
select throws_ok($$ select public.save_preferences(
  '[{"attribute":"age","importance":"must","value":{"min":"25","max":30}}]') $$, 'P0001',
  'invalid_preference', 'numbers must be numbers');

select tests.as_postgres();
update public.profiles set interested_in = '{man}', intent = 'serious',
  area_id = (select id from public.areas where city_code = 'blr' order by name limit 1)
where id = current_setting('t.m')::uuid;
-- 20 men who are interested in women: half vegetarian.
select tests.create_member('+9194100000' || lpad(n::text, 2, '0'), 'active', 'man')
from generate_series(1, 20) n;
update public.profiles p set interested_in = '{woman}',
  diet = case when right(d.phone_e164, 2)::int <= 10 then 'veg' else 'non_veg' end,
  area_id = (select area_id from public.profiles where id = current_setting('t.m')::uuid)
from public.private_details d
where d.user_id = p.id and d.phone_e164 like '+9194100000%';
select tests.authenticate(current_setting('t.m')::uuid);

select set_config('t.shares', public.save_preferences('[
  {"attribute":"diet","importance":"must","value":{"any_of":["veg"]}},
  {"attribute":"travel_minutes","importance":"must","value":{"max":30}},
  {"attribute":"height","importance":"nice","value":{"min":170,"max":190}}
]')::text, true);
select is((current_setting('t.shares')::jsonb ->> 'pool_size')::int, 20, 'the pool is counted');
select is((current_setting('t.shares')::jsonb -> 'excluded_share' ->> 'diet')::numeric, 0.500,
  'a must reports the share it rules out');
select is((current_setting('t.shares')::jsonb -> 'excluded_share' ->> 'travel_minutes')::numeric,
  0.000, 'people in your own area are within reach');
select is(current_setting('t.shares')::jsonb -> 'excluded_share' ? 'height', false,
  'nice-to-haves report nothing');

select is(public.submit_interview() ->> 'state', 'interview_done', 'the interview is submitted');
select is(public.submit_interview() ->> 'state', 'interview_done', 'resubmitting is harmless');

---------------------------------------------------------------------------
-- Prompts
---------------------------------------------------------------------------
select throws_ok($$ select public.save_prompt(0::smallint, 'good_sunday_missing', 'A long enough answer') $$,
  'P0001', 'invalid_prompt', 'unknown prompt');
select set_config('t.p1', (select id from public.prompts order by sort limit 1), true);
select set_config('t.p2', (select id from public.prompts order by sort offset 1 limit 1), true);
select set_config('t.p3', (select id from public.prompts order by sort offset 2 limit 1), true);

select throws_ok(format($$ select public.save_prompt(0::smallint, %L, 'ok') $$,
  current_setting('t.p1')), 'P0001', 'too_short', 'too short');
select throws_ok(format($$ select public.save_prompt(0::smallint, %L, %L) $$,
  current_setting('t.p1'), repeat('a ', 120)), 'P0001', 'too_long', 'too long');
select throws_ok(format($$ select public.save_prompt(0::smallint, %L, %L) $$,
  current_setting('t.p1'), answer), 'P0001', 'contains_contact_details', 'refused: ' || answer)
from unnest(array[
  'Call me on 98765 43210 any evening',
  'Write to asha.rao@example.com please',
  'My pictures are at www.example.in/asha',
  'Find me at @asha_runs for more',
  'Easier to find me on insta honestly'
]) as answer;

select lives_ok(format($$ select public.save_prompt(0::smallint, %L, 'Filter coffee, then a slow 10k in Cubbon Park.') $$,
  current_setting('t.p1')), 'an ordinary answer with a number is fine');
select throws_ok(format($$ select public.save_prompt(1::smallint, %L, 'Another long enough answer.') $$,
  current_setting('t.p1')), 'P0001', 'duplicate_prompt', 'each prompt once');
select public.save_prompt(1::smallint, current_setting('t.p2'), 'Another long enough answer.');
select public.save_prompt(2::smallint, current_setting('t.p3'), 'A third long enough answer.');

---------------------------------------------------------------------------
-- Photos and submission
---------------------------------------------------------------------------
select throws_ok($$ select public.submit_profile() $$, 'P0001', 'need_3_photos', 'no photos yet');
select throws_ok(format($$ select public.register_photo(%L, gen_random_uuid(), 'x', 0::smallint, 'approved') $$,
  current_setting('t.m')), '42501', null, 'members cannot record photos themselves');

select tests.as_postgres();
select set_config('t.ph0', pg_temp.photo(current_setting('t.m')::uuid, 0, 'pending', true, true)::text, true);
select set_config('t.ph1', pg_temp.photo(current_setting('t.m')::uuid, 1, 'pending', false, null)::text, true);
select set_config('t.ph2', pg_temp.photo(current_setting('t.m')::uuid, 2)::text, true);
select is(public.register_photo(current_setting('t.m')::uuid, current_setting('t.ph2')::uuid,
  'ignored', 2::smallint, 'approved') ->> 'replaced_path', null, 'a retried upload changes nothing');
select throws_ok(format($$ select public.register_photo(%L, gen_random_uuid(), %L, 3::smallint, 'pending') $$,
  current_setting('t.m'), gen_random_uuid()::text || '/checked/a.jpg'), '23514', null,
  'a photo cannot point into someone else''s folder');
select set_config('t.other_photo',
  pg_temp.photo(tests.create_member('+919400000009', 'interview_done'), 0)::text, true);

select tests.authenticate(current_setting('t.m')::uuid);
select throws_ok(format($$ select public.reorder_photos(array[%L, %L, %L]::uuid[]) $$,
  current_setting('t.ph1'), current_setting('t.ph0'), current_setting('t.ph2')),
  'P0001', 'no_face', 'the first photo must show a face');
select lives_ok(format($$ select public.reorder_photos(array[%L, %L, %L]::uuid[]) $$,
  current_setting('t.ph0'), current_setting('t.ph2'), current_setting('t.ph1')), 'photos reorder');
select throws_ok(format($$ select public.reorder_photos(array[%L, %L]::uuid[]) $$,
  current_setting('t.ph0'), current_setting('t.ph2')), 'P0001', 'invalid_order',
  'every photo must be listed');
select throws_ok(format($$ select public.delete_photo(%L) $$, current_setting('t.other_photo')),
  'P0001', 'not_found', 'cannot delete someone else''s photo');

select is(public.submit_profile() ->> 'state', 'profile_submitted', 'the profile is submitted');
select throws_ok(format($$ select public.save_prompt(0::smallint, %L, 'Changed while under review.') $$,
  current_setting('t.p1')), 'P0001', 'under_review', 'nothing changes during review');
select throws_ok(format($$ select public.delete_photo(%L) $$, current_setting('t.ph1')),
  'P0001', 'under_review', 'photos neither');

---------------------------------------------------------------------------
-- Staff review
---------------------------------------------------------------------------
select throws_ok($$ select public.admin_review_queue() $$, 'P0001', 'not_allowed',
  'members cannot see the queue');
select throws_ok(format($$ select public.admin_review_profile(%L, 'approve') $$,
  current_setting('t.m')), 'P0001', 'not_allowed', 'or approve themselves');

select tests.as_postgres();
select set_config('t.reviewer', tests.create_staff('reviewer@test.invalid', 'reviewer')::text, true);
select set_config('t.support', tests.create_staff('support@test.invalid', 'support')::text, true);
select tests.authenticate(current_setting('t.support')::uuid);
select throws_ok($$ select public.admin_review_queue() $$, 'P0001', 'not_allowed',
  'support staff do not review profiles');

select tests.authenticate(current_setting('t.reviewer')::uuid);
select set_config('t.queue', public.admin_review_queue()::text, true);
select is(jsonb_array_length(current_setting('t.queue')::jsonb), 1, 'one profile is waiting');
select is(current_setting('t.queue')::jsonb -> 0 ->> 'legal_initial', 'A',
  'the reviewer sees only the initial of the legal name');
select ok(current_setting('t.queue')::jsonb -> 0 -> 'flags' ? 'name_mismatch', 'with the flag');
select is(jsonb_array_length(current_setting('t.queue')::jsonb -> 0 -> 'photos'), 3, 'and photos');

select throws_ok(format($$ select public.admin_review_profile(%L, 'request_changes') $$,
  current_setting('t.m')), 'P0001', 'reason_required', 'changes need a reason');
select is(public.admin_review_profile(current_setting('t.m')::uuid, 'request_changes',
  'Add a photo without sunglasses.') ->> 'state', 'rejected', 'changes requested');
select throws_ok(format($$ select public.admin_review_profile(%L, 'approve') $$,
  current_setting('t.m')), 'P0001', 'not_pending', 'no double decisions');

select tests.authenticate(current_setting('t.m')::uuid);
select is((select review_note from public.profiles), 'Add a photo without sunglasses.',
  'the member can read why');
select is(public.get_onboarding() ->> 'next_route', '/onboarding/review', 'and is sent there');
select is(public.submit_profile() ->> 'state', 'profile_submitted', 'and can resubmit');

select tests.authenticate(current_setting('t.reviewer')::uuid);
select is(public.admin_review_profile(current_setting('t.m')::uuid, 'approve') ->> 'state',
  'approved', 'approved while the city pool is closed');

select tests.as_postgres();
select is((select count(*)::int from public.photos
  where user_id = current_setting('t.m')::uuid and moderation = 'approved'), 3,
  'approval covers the photos');
select is((select count(*)::int from public.audit_log
  where target_id = current_setting('t.m') and action like 'profile_%'), 2,
  'both decisions are in the audit log');
select is((select string_agg(kind, ',' order by kind) from public.notifications
  where user_id = current_setting('t.m')::uuid and kind like 'profile_%'),
  'profile_approved,profile_changes', 'and the member is told');

update public.cities set weekly_matching_open = true where code = 'blr';
select is((select onboarding_state::text from public.profiles where id = current_setting('t.m')::uuid),
  'active', 'opening the pool activates approved members');

---------------------------------------------------------------------------
-- Edits after approval are reviewed on their own
---------------------------------------------------------------------------
select tests.authenticate(current_setting('t.m')::uuid);
update public.profiles set job_title = 'Designer' where id = current_setting('t.m')::uuid;
select public.save_prompt(0::smallint, current_setting('t.p1'), 'A brand new answer after approval.');
select is((select moderation::text from public.profile_prompts where position = 0), 'pending',
  'the edited prompt waits for review');
select throws_ok(format($$ select public.delete_photo(%L) $$, current_setting('t.ph1')),
  'P0001', 'need_3_photos', 'a live profile keeps 3 photos');

select tests.authenticate(current_setting('t.reviewer')::uuid);
select set_config('t.mq', public.admin_moderation_queue()::text, true);
select ok((select count(*) = 2 from jsonb_array_elements(current_setting('t.mq')::jsonb) e
  where e ->> 'user_id' = current_setting('t.m')
    and e ->> 'reason' in ('edited', 'profile_text_edited')), 'both edits are queued');
select set_config('t.qid', (select e ->> 'queue_id'
  from jsonb_array_elements(current_setting('t.mq')::jsonb) e where e ->> 'reason' = 'edited'), true);
select throws_ok(format($$ select public.admin_moderate(%L, 'reject') $$, current_setting('t.qid')),
  'P0001', 'reason_required', 'a rejection needs a reason');
select lives_ok(format($$ select public.admin_moderate(%L, 'reject', 'Keep it kind.') $$,
  current_setting('t.qid')), 'the edit is rejected');
select throws_ok(format($$ select public.admin_moderate(%L, 'approve') $$, current_setting('t.qid')),
  'P0001', 'not_pending', 'only once');

select tests.authenticate(current_setting('t.m')::uuid);
select is((select rejection_reason from public.profile_prompts where position = 0),
  'Keep it kind.', 'the member sees why');

---------------------------------------------------------------------------
-- Pause and devices
---------------------------------------------------------------------------
select is(public.set_pause(true) ->> 'state', 'paused', 'pause');
select is(public.set_pause(false) ->> 'state', 'active', 'resume');
select lives_ok($$ select public.register_device(repeat('t', 40), 'android', '1.0') $$,
  'a device registers');
select throws_ok($$ select public.register_device('short', 'android') $$, 'P0001',
  'invalid_device', 'nonsense tokens are refused');
select tests.as_postgres();
select set_config('t.man', (select id::text from auth.users where phone = '+919410000001'), true);
select tests.authenticate(current_setting('t.man')::uuid);
select public.register_device(repeat('t', 40), 'android', '1.0');
select is((select count(*)::int from public.devices), 1, 'the token follows the signed-in member');

---------------------------------------------------------------------------
-- Embeddings
---------------------------------------------------------------------------
select tests.as_postgres();
select is((select count(*)::int from public.pending_embeddings(100)), 3, 'written answers queue up');
select is((select public.save_embedding(user_id, question_id, updated_at,
  '[' || repeat('0.1,', 1535) || '0.1]') from public.pending_embeddings(1)), true,
  'an embedding is stored');
select is((select public.save_embedding(user_id, question_id, updated_at - interval '1 second',
  '[' || repeat('0.1,', 1535) || '0.1]') from public.pending_embeddings(1)), false,
  'a stale one is dropped');
select is((select count(*)::int from public.pending_embeddings(100)), 2, 'two remain');
select is(public.invoke_edge_function('embed-answers'), null,
  'nothing is called until the Vault secrets exist');

---------------------------------------------------------------------------
-- Abandoned uploads
---------------------------------------------------------------------------
insert into storage.objects (bucket_id, name, created_at)
values ('photos', 'sweep/raw.jpg', now() - interval '2 days'),
       ('photos', 'sweep/just-uploaded.jpg', now());
select results_eq(
  $$ select n from public.orphan_photo_uploads() n where n like 'sweep/%' $$,
  array['sweep/raw.jpg'], 'only old, unused uploads are swept');
select is((select count(*)::int from public.orphan_photo_uploads() n
  where n in (select storage_path from public.photos)), 0, 'profile photos are never swept');

select * from finish();
rollback;
