-- WP1: what members see of each other, answering, expiry, notes, reminders and
-- hand-picked introductions.
begin;
select no_plan();

create function pg_temp.member(p_phone text, p_name text, p_gender public.gender,
  p_state public.onboarding_state default 'active'
) returns uuid language plpgsql as $$
declare v_id uuid;
begin
  v_id := tests.create_member(p_phone, p_state, p_gender);
  update public.profiles set first_name = p_name,
    interested_in = array[case p_gender when 'woman' then 'man' else 'woman' end]::public.gender[],
    area_id = (select id from public.areas where city_code = 'blr' and name = 'Indiranagar')
  where id = v_id;
  return v_id;
end $$;

create function pg_temp.photo(p_user uuid, p_position int,
  p_status public.moderation_status default 'approved') returns uuid language plpgsql as $$
declare v_id uuid := gen_random_uuid(); v_path text := p_user || '/checked/' || v_id || '.jpg';
begin
  insert into storage.objects (bucket_id, name) values ('photos', v_path);
  insert into public.photos (user_id, id, storage_path, position, moderation, width, height)
  values (p_user, v_id, v_path, p_position, p_status, 800, 1000);
  return v_id;
end $$;

create function pg_temp.intro_status_of(p_intro uuid) returns text language sql as $$
  select status::text from public.introductions where id = p_intro;
$$;

-- The caller's card for one introduction.
create function pg_temp.card(p_user uuid, p_intro uuid) returns jsonb language plpgsql as $$
declare v_result jsonb;
begin
  perform tests.authenticate(p_user);
  select i into v_result
  from jsonb_array_elements(public.get_week_intros() -> 'intros') as i
  where i ->> 'intro_id' = p_intro::text;
  perform tests.as_postgres();
  return v_result;
end $$;
grant execute on function pg_temp.card(uuid, uuid) to authenticated;

update public.cities set is_open = true, weekly_matching_open = true where code = 'blr';

select set_config('t.asha', pg_temp.member('+919800000001', 'Asha', 'woman')::text, true);
select set_config('t.ravi', pg_temp.member('+919800000002', 'Ravi', 'man')::text, true);
select set_config('t.zed', pg_temp.member('+919800000003', 'Zed', 'man')::text, true);
select set_config('t.bala', pg_temp.member('+919800000004', 'Bala', 'man')::text, true);
select set_config('t.divya', pg_temp.member('+919800000005', 'Divya', 'woman')::text, true);
select set_config('t.reviewer', tests.create_staff('rev80@example.com', 'reviewer')::text, true);

select set_config('t.photo1', pg_temp.photo(current_setting('t.ravi')::uuid, 0)::text, true);
select set_config('t.photo2', pg_temp.photo(current_setting('t.ravi')::uuid, 1)::text, true);
select set_config('t.photo_pending',
  pg_temp.photo(current_setting('t.ravi')::uuid, 2, 'pending')::text, true);
select set_config('t.asha_photo', pg_temp.photo(current_setting('t.asha')::uuid, 0)::text, true);

insert into public.profile_prompts (user_id, prompt_id, answer, position, moderation)
values
  (current_setting('t.ravi')::uuid, 'sunday_looks_like', 'Filter coffee and a long run', 0,
   'approved'),
  (current_setting('t.ravi')::uuid, 'known_for', 'waiting for a check', 1, 'pending');
select set_config('t.prompt', (select id::text from public.profile_prompts
  where user_id = current_setting('t.ravi')::uuid and moderation = 'approved'), true);

-- A weekly run: Asha and Ravi are introduced, Bala is in the pool with nobody.
insert into public.match_runs (city_code, kind, week_start, params, status)
values ('blr', 'weekly', (now() at time zone 'Asia/Kolkata')::date, '{}', 'approved');
select set_config('t.run', (select id::text from public.match_runs
  where week_start = (now() at time zone 'Asia/Kolkata')::date order by started_at desc limit 1),
  true);
insert into public.match_run_pool (run_id, user_id)
select current_setting('t.run')::uuid, u::uuid
from unnest(array[current_setting('t.asha'), current_setting('t.ravi'),
                  current_setting('t.bala')]) as u;
insert into public.introductions (run_id, city_code, a_id, b_id, source, status, note_for_a,
  note_for_b, final_score, reviewed_by, reviewed_at)
values (current_setting('t.run')::uuid, 'blr',
  least(current_setting('t.asha')::uuid, current_setting('t.ravi')::uuid),
  greatest(current_setting('t.asha')::uuid, current_setting('t.ravi')::uuid),
  'weekly', 'approved', 'note a', 'note b', 0.8, current_setting('t.reviewer')::uuid, now());
select set_config('t.intro', (select id::text from public.introductions
  where run_id = current_setting('t.run')::uuid), true);
select public.send_drop(current_setting('t.run')::uuid);

select isnt((select sent_at from public.match_runs where id = current_setting('t.run')::uuid),
  null, 'sending a run records when');
select is((public.cfg('count_ignored_intros') #>> '{}')::boolean, true,
  'ignored introductions count now that members can answer');

---------------------------------------------------------------------------
-- The drop
---------------------------------------------------------------------------
select tests.authenticate(current_setting('t.asha')::uuid);
select set_config('t.week', public.get_week_intros()::text, true);
select tests.as_postgres();
select is(jsonb_array_length(current_setting('t.week')::jsonb -> 'intros'), 1, 'one introduction');
select is(current_setting('t.week')::jsonb #>> '{intros,0,status}', 'open', 'it can be answered');
select is(current_setting('t.week')::jsonb #>> '{intros,0,other,first_name}', 'Ravi',
  'with the other person');
select is(current_setting('t.week')::jsonb #>> '{intros,0,other,verified}', 'true', 'who is verified');
select is(current_setting('t.week')::jsonb #>> '{intros,0,other,photo,id}',
  current_setting('t.photo1'), 'and their first photo');
select is(current_setting('t.week')::jsonb #>> '{intros,0,note}',
  case when current_setting('t.asha')::uuid < current_setting('t.ravi')::uuid
    then 'note a' else 'note b' end, 'and the note written for them');
select ok(not (current_setting('t.week')::jsonb -> 'intros' -> 0 ? 'is_explore'),
  'exploration is never disclosed');
select is(current_setting('t.week')::jsonb ->> 'matching_open', 'true', 'matching is open');
select ok((current_setting('t.week')::jsonb ->> 'next_drop_at')::timestamptz > now(),
  'the next drop is ahead');
select is(extract(isodow from (current_setting('t.week')::jsonb ->> 'next_drop_at')::timestamptz
  at time zone 'Asia/Kolkata')::int, 4, 'on a Thursday');
select is(current_setting('t.week')::jsonb #>> '{last_drop,outcome}', 'introduced',
  'the last drop introduced them');
select is(current_setting('t.week')::jsonb #>> '{reveal,run_id}', current_setting('t.run'),
  'the drop has not been opened');
select is(current_setting('t.week')::jsonb #>> '{reveal,intro_ids,0}', current_setting('t.intro'),
  'and reveals that introduction');

select tests.authenticate(current_setting('t.zed')::uuid);
select lives_ok(format($$ select public.mark_drop_seen(%L) $$, current_setting('t.run')),
  'marking someone else''s drop does nothing');
select tests.authenticate(current_setting('t.asha')::uuid);
select public.mark_drop_seen(current_setting('t.run')::uuid);
select lives_ok(format($$ select public.mark_drop_seen(%L) $$, current_setting('t.run')),
  'marking it seen twice is fine');
select is(public.get_week_intros() -> 'reveal', 'null'::jsonb, 'the reveal shows once');
select tests.as_postgres();
select is((select count(*)::int from public.drop_views), 1, 'only the caller''s view is recorded');

select tests.authenticate(current_setting('t.bala')::uuid);
select is(public.get_week_intros() #>> '{last_drop,outcome}', 'no_strong_match',
  'someone in the pool without a pair is told so');
select tests.authenticate(current_setting('t.zed')::uuid);
select is(public.get_week_intros() -> 'last_drop', 'null'::jsonb,
  'someone who has never been in a drop has no last one');
select tests.as_postgres();
update public.cities set weekly_matching_open = false where code = 'blr';
select tests.authenticate(current_setting('t.zed')::uuid);
select is(public.get_week_intros() -> 'next_drop_at', 'null'::jsonb,
  'no drop time while matching is closed');
select is(public.get_week_intros() ->> 'matching_open', 'false', 'and it says so');
select tests.as_postgres();
update public.cities set weekly_matching_open = true where code = 'blr';

select is(public.next_drop_at('2027-03-11 19:59+05:30'), '2027-03-11 20:00+05:30'::timestamptz,
  'a minute before the drop it is today');
select is(public.next_drop_at('2027-03-11 20:00+05:30'), '2027-03-18 20:00+05:30'::timestamptz,
  'at the drop it is next week');

---------------------------------------------------------------------------
-- Their profile
---------------------------------------------------------------------------
select tests.authenticate(current_setting('t.asha')::uuid);
select set_config('t.profile', public.get_profile(current_setting('t.ravi')::uuid)::text, true);
select throws_ok(format($$ select public.get_profile(%L) $$, current_setting('t.zed')),
  'P0001', 'not_visible', 'a stranger''s profile isn''t available');
select is(public.get_profile(current_setting('t.asha')::uuid) -> 'intro', 'null'::jsonb,
  'previewing your own profile has no introduction');
select is(jsonb_array_length(public.get_profile(current_setting('t.asha')::uuid) -> 'photos'), 1,
  'and shows your approved photos');
select tests.as_postgres();
select is(jsonb_array_length(current_setting('t.profile')::jsonb -> 'photos'), 2,
  'only approved photos');
select is(jsonb_array_length(current_setting('t.profile')::jsonb -> 'prompts'), 1,
  'and approved answers');
select is(current_setting('t.profile')::jsonb #>> '{intro,intro_id}', current_setting('t.intro'),
  'with the introduction between them');
select ok(current_setting('t.profile')::jsonb -> 'basics' ?& array['intent', 'job_title',
  'company', 'education', 'height_cm', 'languages', 'religion', 'diet', 'smoking', 'drinking',
  'wants_children'], 'and the basics');
select ok(not (current_setting('t.profile') ~ 'reliability|birth_date|phone|is_test'),
  'nothing private is in it');

-- Private photos stay locked, in the profile and in storage, until their yes.
update public.profiles set private_photos = true where id = current_setting('t.ravi')::uuid;
select tests.authenticate(current_setting('t.asha')::uuid);
select is(public.get_profile(current_setting('t.ravi')::uuid) -> 'photos',
  '[{"id":null,"path":null,"locked":true,"width":null,"height":null},
    {"id":null,"path":null,"locked":true,"width":null,"height":null}]'::jsonb,
  'private photos are locked and give nothing away');
select is(public.get_profile(current_setting('t.ravi')::uuid) #>> '{person,photo,locked}', 'true',
  'the card photo too');
select is((select count(*)::int from storage.objects
  where name like current_setting('t.ravi') || '/%'), 0, 'and storage refuses the files');
select throws_ok(format($$ select public.respond_to_intro(%L, 'yes', 'photo', %L) $$,
  current_setting('t.intro'), current_setting('t.photo1')), 'P0001', 'invalid_target',
  'a locked photo can''t be liked');

---------------------------------------------------------------------------
-- Answering: what is refused
---------------------------------------------------------------------------
select throws_ok(format($$ select public.respond_to_intro(%L, 'maybe') $$,
  current_setting('t.intro')), 'P0001', 'invalid_response', 'only yes or pass');
select throws_ok(format($$ select public.respond_to_intro(%L, 'pass') $$,
  current_setting('t.intro')), 'P0001', 'pass_reason_required', 'a pass needs a reason');
select throws_ok(format($$ select public.respond_to_intro(%L, 'pass', pass_reason => 'ugly') $$,
  current_setting('t.intro')), 'P0001', 'invalid_response', 'from the list');
select throws_ok(format(
  $$ select public.respond_to_intro(%L, 'pass', note => 'hi', pass_reason => 'timing') $$,
  current_setting('t.intro')), 'P0001', 'invalid_response', 'and carries no note');
select throws_ok(format($$ select public.respond_to_intro(%L, 'yes', pass_reason => 'timing') $$,
  current_setting('t.intro')), 'P0001', 'invalid_response', 'a yes has no pass reason');
select throws_ok(format($$ select public.respond_to_intro(%L, 'yes', 'voice') $$,
  current_setting('t.intro')), 'P0001', 'invalid_target', 'nothing else can be liked');
select throws_ok(format($$ select public.respond_to_intro(%L, 'yes', note => %L) $$,
  current_setting('t.intro'), repeat('a', 141)), 'P0001', 'note_too_long', 'notes are short');
select throws_ok(format($$ select public.respond_to_intro(%L, 'yes', note => %L) $$,
  current_setting('t.intro'), 'call me on 98765 43210'), 'P0001', 'contains_contact_details',
  'and carry no contact details');
select throws_ok(format($$ select public.respond_to_intro(%L, 'yes', 'photo', %L) $$,
  current_setting('t.intro'), current_setting('t.asha_photo')), 'P0001', 'invalid_target',
  'their own photo is not a target');
select throws_ok(format($$ select public.respond_to_intro(%L, 'yes', 'prompt', %L) $$,
  current_setting('t.intro'), gen_random_uuid()), 'P0001', 'invalid_target', 'nor is nothing');
select tests.authenticate(current_setting('t.zed')::uuid);
select throws_ok(format($$ select public.respond_to_intro(%L, 'yes') $$,
  current_setting('t.intro')), 'P0001', 'not_found', 'a third person cannot answer');
select tests.anonymous();
select throws_ok(format($$ select public.respond_to_intro(%L, 'yes') $$,
  current_setting('t.intro')), '42501', null, 'nor can someone signed out');
select tests.as_postgres();
select is((select count(*)::int from public.intro_responses), 0, 'none of that was saved');

---------------------------------------------------------------------------
-- First yes, then the second
---------------------------------------------------------------------------
select tests.authenticate(current_setting('t.ravi')::uuid);
select is(public.respond_to_intro(current_setting('t.intro')::uuid, 'yes', 'profile',
    current_setting('t.asha')::uuid, '  That walk sounds lovely  '),
  '{"status": "waiting", "date_id": null}'::jsonb, 'the first yes waits');
select is(public.respond_to_intro(current_setting('t.intro')::uuid, 'yes',
    note => 'That walk sounds lovely') ->> 'status', 'waiting',
  'saying the same again changes nothing');
select throws_ok(format(
  $$ select public.respond_to_intro(%L, 'pass', pass_reason => 'timing') $$,
  current_setting('t.intro')), 'P0001', 'already_answered', 'but it can''t be changed');
select throws_ok(format($$ select public.respond_to_intro(%L, 'yes', note => 'other') $$,
  current_setting('t.intro')), 'P0001', 'already_answered', 'nor its note');
select tests.as_postgres();
select is(pg_temp.intro_status_of(current_setting('t.intro')::uuid), 'sent',
  'the introduction itself does not change, so nothing leaks over realtime');
select is(pg_temp.card(current_setting('t.ravi')::uuid, current_setting('t.intro')::uuid)
  ->> 'status', 'waiting', 'their card says waiting');
select is(pg_temp.card(current_setting('t.ravi')::uuid, current_setting('t.intro')::uuid)
  #>> '{my_response,note}', 'That walk sounds lovely', 'with their own answer');

select set_config('t.card', pg_temp.card(current_setting('t.asha')::uuid,
  current_setting('t.intro')::uuid)::text, true);
select is(current_setting('t.card')::jsonb ->> 'status', 'open', 'the other can still answer');
select is(current_setting('t.card')::jsonb #>> '{their_yes_hint,note}', 'That walk sounds lovely',
  'and sees the note');
select is(current_setting('t.card')::jsonb #>> '{their_yes_hint,target_type}', 'profile',
  'and what was liked');
select is(current_setting('t.card')::jsonb #>> '{other,photo,locked}', 'false',
  'their yes opened their private photos');
select tests.authenticate(current_setting('t.asha')::uuid);
select is((select count(*)::int from storage.objects
  where name like current_setting('t.ravi') || '/%'), 2, 'in storage too');
select tests.as_postgres();

update public.feature_flags set enabled = false where key = 'show_first_yes_to_other';
select is(pg_temp.card(current_setting('t.asha')::uuid, current_setting('t.intro')::uuid)
  -> 'their_yes_hint', 'null'::jsonb, 'the flag hides the first yes');
update public.feature_flags set enabled = true where key = 'show_first_yes_to_other';

select tests.authenticate(current_setting('t.asha')::uuid);
select set_config('t.mutual', public.respond_to_intro(current_setting('t.intro')::uuid, 'yes',
  'photo', current_setting('t.asha_photo')::uuid)::text, true) where false;
select set_config('t.mutual', public.respond_to_intro(current_setting('t.intro')::uuid, 'yes',
  'prompt', current_setting('t.prompt')::uuid)::text, true);
select is(current_setting('t.mutual')::jsonb ->> 'status', 'mutual', 'the second yes is mutual');
select is(public.respond_to_intro(current_setting('t.intro')::uuid, 'yes', 'prompt',
    current_setting('t.prompt')::uuid), current_setting('t.mutual')::jsonb,
  'repeating it returns the same date');
select tests.as_postgres();
select is((select count(*)::int from public.dates where intro_id = current_setting('t.intro')::uuid),
  1, 'there is one date');
select is((select status::text from public.dates
  where id = (current_setting('t.mutual')::jsonb ->> 'date_id')::uuid), 'pending_slot',
  'waiting for a time');
select isnt((select mutual_at from public.introductions
  where id = current_setting('t.intro')::uuid), null, 'and the moment is recorded');
select is((select string_agg(channel::text, ',' order by channel::text) from public.notifications
  where kind = 'intro_mutual'), 'in_app,push',
  'the one who is away gets a push, the one answering does not');
select is((select channel::text from public.notifications
  where kind = 'intro_mutual' and user_id = current_setting('t.ravi')::uuid), 'push',
  'the push goes to who answered first');
select is(pg_temp.card(current_setting('t.ravi')::uuid, current_setting('t.intro')::uuid)
  ->> 'date_id', current_setting('t.mutual')::jsonb ->> 'date_id', 'both can find the date');

---------------------------------------------------------------------------
-- A pass: the other learns it closed, not who closed it
---------------------------------------------------------------------------
select set_config('t.pass', tests.create_intro(current_setting('t.asha')::uuid,
  current_setting('t.zed')::uuid)::text, true);
select tests.authenticate(current_setting('t.zed')::uuid);
select is(public.respond_to_intro(current_setting('t.pass')::uuid, 'pass',
    pass_reason => 'distance'), '{"status": "closed", "date_id": null}'::jsonb, 'a pass closes it');
select is(public.respond_to_intro(current_setting('t.pass')::uuid, 'pass',
    pass_reason => 'distance') ->> 'status', 'closed', 'twice is fine');
select set_config('t.card', pg_temp.card(current_setting('t.asha')::uuid,
  current_setting('t.pass')::uuid)::text, true);
select is(current_setting('t.card')::jsonb ->> 'status', 'closed', 'the other sees it closed');
select ok(current_setting('t.card')::jsonb -> 'my_response' = 'null'::jsonb
  and current_setting('t.card')::jsonb -> 'their_yes_hint' = 'null'::jsonb
  and current_setting('t.card') !~ 'distance|pass_reason": "', 'and nothing about who passed');
select tests.authenticate(current_setting('t.asha')::uuid);
select throws_ok(format($$ select public.respond_to_intro(%L, 'yes') $$, current_setting('t.pass')),
  'P0001', 'intro_closed', 'and can''t answer it any more');
select tests.as_postgres();

---------------------------------------------------------------------------
-- Expiry is decided by the clock, before the job has run
---------------------------------------------------------------------------
select set_config('t.late', tests.create_intro(current_setting('t.divya')::uuid,
  current_setting('t.zed')::uuid)::text, true);
update public.introductions set expires_at = now() - interval '1 second'
where id = current_setting('t.late')::uuid;
select tests.authenticate(current_setting('t.divya')::uuid);
select throws_ok(format($$ select public.respond_to_intro(%L, 'yes') $$, current_setting('t.late')),
  'P0001', 'intro_closed', 'a second late is too late');
select tests.as_postgres();
select is(pg_temp.intro_status_of(current_setting('t.late')::uuid), 'sent', 'though not yet marked');
select set_config('t.card', pg_temp.card(current_setting('t.divya')::uuid,
  current_setting('t.late')::uuid)::text, true);
select is(current_setting('t.card')::jsonb ->> 'status', 'expired', 'the card says expired');
select is(current_setting('t.card')::jsonb #>> '{other,photo}', null, 'and shows no photo');

---------------------------------------------------------------------------
-- Notes that need a person first
---------------------------------------------------------------------------
select set_config('t.noted', tests.create_intro(current_setting('t.divya')::uuid,
  current_setting('t.bala')::uuid)::text, true);
select tests.authenticate(current_setting('t.bala')::uuid);
select is(public.respond_to_intro(current_setting('t.noted')::uuid, 'yes',
    note => 'you look sexy') ->> 'status', 'waiting', 'a note under review never delays the yes');
select tests.as_postgres();
select set_config('t.card', pg_temp.card(current_setting('t.divya')::uuid,
  current_setting('t.noted')::uuid)::text, true);
select is(current_setting('t.card')::jsonb #>> '{their_yes_hint,target_type}', 'profile',
  'the other sees the yes');
select is(current_setting('t.card')::jsonb #>> '{their_yes_hint,note}', null, 'but not the note');
select tests.authenticate(current_setting('t.reviewer')::uuid);
select set_config('t.item', (select i::text from jsonb_array_elements(public.admin_moderation_queue())
  as i where i ->> 'item_type' = 'note'), true);
select is(current_setting('t.item')::jsonb ->> 'note_text', 'you look sexy',
  'the reviewer sees the words');
select public.admin_moderate((current_setting('t.item')::jsonb ->> 'queue_id')::uuid, 'approve');
select tests.as_postgres();
select is(pg_temp.card(current_setting('t.divya')::uuid, current_setting('t.noted')::uuid)
  #>> '{their_yes_hint,note}', 'you look sexy', 'once approved it shows');
select ok(public.note_needs_review('Such a SLUT') and not public.note_needs_review('I like Sussex')
  and not public.note_needs_review('A classic pick'), 'whole words only');

---------------------------------------------------------------------------
-- Blocks, holds and pauses
---------------------------------------------------------------------------
update public.profiles set suspended_at = now() where id = current_setting('t.bala')::uuid;
select is(pg_temp.card(current_setting('t.divya')::uuid, current_setting('t.noted')::uuid)
  ->> 'status', 'closed', 'someone on hold looks like a closed introduction');
select tests.authenticate(current_setting('t.divya')::uuid);
select throws_ok(format($$ select public.respond_to_intro(%L, 'yes') $$,
  current_setting('t.noted')), 'P0001', 'intro_closed', 'and can''t be answered');
select tests.authenticate(current_setting('t.bala')::uuid);
select is(public.get_week_intros() ->> 'suspended', 'true', 'the member on hold is told');
select tests.as_postgres();
update public.profiles set suspended_at = null where id = current_setting('t.bala')::uuid;

update public.profiles set onboarding_state = 'paused' where id = current_setting('t.divya')::uuid;
select tests.authenticate(current_setting('t.divya')::uuid);
select is(public.get_week_intros() ->> 'paused', 'true', 'a paused member is told');
select is(public.respond_to_intro(current_setting('t.noted')::uuid, 'yes') ->> 'status', 'mutual',
  'and can still answer');
select tests.as_postgres();
update public.profiles set onboarding_state = 'active' where id = current_setting('t.divya')::uuid;

insert into public.blocks (blocker_id, blocked_id)
values (current_setting('t.zed')::uuid, current_setting('t.asha')::uuid);
select is(pg_temp.card(current_setting('t.asha')::uuid, current_setting('t.pass')::uuid), null,
  'a block takes the introduction off both lists');
select tests.authenticate(current_setting('t.asha')::uuid);
select throws_ok(format($$ select public.get_profile(%L) $$, current_setting('t.zed')),
  'P0001', 'not_visible', 'and hides the profile');
select tests.as_postgres();
delete from public.blocks;

---------------------------------------------------------------------------
-- The reminder
---------------------------------------------------------------------------
select set_config('t.remind', tests.create_intro(current_setting('t.asha')::uuid,
  current_setting('t.bala')::uuid)::text, true);
update public.introductions set expires_at = now() + interval '25 hours'
where id = current_setting('t.remind')::uuid;
select is(public.send_intro_reminders(), 0, 'not before the last day');
update public.introductions set expires_at = now() + interval '23 hours'
where id = current_setting('t.remind')::uuid;
insert into public.intro_responses (intro_id, user_id, kind)
values (current_setting('t.remind')::uuid, current_setting('t.asha')::uuid, 'yes');
select is(public.send_intro_reminders(), 1, 'only who hasn''t answered');
select is(public.send_intro_reminders(), 0, 'and only once');
select is((select user_id from public.notifications where kind = 'intro_reminder'),
  current_setting('t.bala')::uuid, 'the right one');

---------------------------------------------------------------------------
-- Hand-picked introductions
---------------------------------------------------------------------------
select set_config('t.meera', pg_temp.member('+919800000006', 'Meera', 'woman')::text, true);
select set_config('t.arjun', pg_temp.member('+919800000007', 'Arjun', 'man')::text, true);
select set_config('t.karan', pg_temp.member('+919800000008', 'Karan', 'man')::text, true);
select set_config('t.tester', pg_temp.member('+910000080001', 'Test', 'man')::text, true);
update public.profiles set diet = 'non_veg' where id = current_setting('t.karan')::uuid;
update public.profiles set diet = 'veg' where id = current_setting('t.arjun')::uuid;
insert into public.preferences (user_id, attribute, importance, value)
values (current_setting('t.meera')::uuid, 'diet', 'must', '{"any_of":["veg"]}');

create function pg_temp.pick(p_a text, p_b text, p_note_a text default 'For A: you both run.',
  p_note_b text default 'For B: you both read.') returns text language sql as $$
  select format('select public.admin_create_intro(%L, %L, %L, %L)',
    current_setting(p_a), current_setting(p_b), p_note_a, p_note_b);
$$;
grant execute on function pg_temp.pick(text, text, text, text) to authenticated;

select tests.authenticate(current_setting('t.meera')::uuid);
select throws_ok(pg_temp.pick('t.meera', 't.arjun'), 'P0001', 'not_allowed',
  'members cannot introduce anyone');
select tests.authenticate(current_setting('t.reviewer')::uuid);
select throws_ok(pg_temp.pick('t.meera', 't.meera'), 'P0001', 'invalid_pair', 'two people');
select throws_ok(pg_temp.pick('t.meera', 't.divya'), 'P0001', 'invalid_pair',
  'who want to meet each other');
select throws_ok(pg_temp.pick('t.meera', 't.karan'), 'P0001', 'invalid_pair',
  'and meet each other''s musts');
select throws_ok(pg_temp.pick('t.asha', 't.ravi'), 'P0001', 'invalid_pair',
  'who haven''t been introduced');
select throws_ok(pg_temp.pick('t.asha', 't.tester'), 'P0001', 'mixed_world',
  'never a test account with a real one');
select throws_ok(pg_temp.pick('t.meera', 't.arjun', ''), 'P0001', 'note_required', 'both notes');
select throws_ok(pg_temp.pick('t.meera', 't.arjun', repeat('a', 221)), 'P0001', 'too_long',
  'short ones');
select throws_ok(pg_temp.pick('t.meera', 't.arjun', 'find me at instagram.com/x'), 'P0001',
  'contains_contact_details', 'without links');
select set_config('t.manual', public.admin_create_intro(current_setting('t.meera')::uuid,
  current_setting('t.arjun')::uuid, 'For Meera.', 'For Arjun.') ->> 'intro_id', true);
select throws_ok(pg_temp.pick('t.arjun', 't.meera'), 'P0001', 'invalid_pair', 'not twice');
select tests.as_postgres();
select is(pg_temp.card(current_setting('t.meera')::uuid, current_setting('t.manual')::uuid)
  ->> 'note', 'For Meera.', 'each gets their own note');
select is(pg_temp.card(current_setting('t.arjun')::uuid, current_setting('t.manual')::uuid)
  ->> 'note', 'For Arjun.', 'whichever way round they were given');
select is(pg_temp.card(current_setting('t.arjun')::uuid, current_setting('t.manual')::uuid)
  ->> 'source', 'manual', 'marked as hand-picked');
select is((select count(*)::int from public.notifications
  where kind = 'weekly_drop' and payload ->> 'intro_id' = current_setting('t.manual')), 2,
  'both are told');
select is(public.week_load(current_setting('t.meera')::uuid,
  (now() at time zone 'Asia/Kolkata')::date), 1, 'it counts toward the week');
select is((select count(*)::int from public.audit_log
  where action = 'intro_created' and target_id = current_setting('t.manual')), 1,
  'and is in the audit log');

---------------------------------------------------------------------------
-- Nobody is marked for not answering someone who was on hold
---------------------------------------------------------------------------
insert into public.match_runs (city_code, kind, week_start, params, status)
values ('blr', 'weekly', (now() at time zone 'Asia/Kolkata')::date - 14, '{}', 'approved');
select set_config('t.old', (select id::text from public.match_runs
  where week_start = (now() at time zone 'Asia/Kolkata')::date - 14), true);
insert into public.introductions (run_id, city_code, a_id, b_id, status, sent_at, expires_at)
values (current_setting('t.old')::uuid, 'blr',
  least(current_setting('t.meera')::uuid, current_setting('t.zed')::uuid),
  greatest(current_setting('t.meera')::uuid, current_setting('t.zed')::uuid),
  'expired', now() - interval '3 days', now() - interval '1 day');
update public.match_runs set status = 'sent' where id = current_setting('t.old')::uuid;
update public.profiles set suspended_at = now() where id = current_setting('t.zed')::uuid;
select public.settle_run(current_setting('t.old')::uuid);
select is((select ignored_weeks::int from public.profiles
  where id = current_setting('t.meera')::uuid), 0, 'a held counterpart is not the member''s fault');

-- Nor when one of the pair blocked the other, or the other account is gone.
create function pg_temp.lapsed(p_one uuid, p_two uuid, p_weeks_ago int) returns uuid
language plpgsql as $$
declare v_run uuid;
begin
  insert into public.match_runs (city_code, kind, week_start, params, status)
  values ('blr', 'weekly', (now() at time zone 'Asia/Kolkata')::date - 7 * p_weeks_ago, '{}', 'sent')
  returning id into v_run;
  insert into public.introductions (run_id, city_code, a_id, b_id, status, sent_at, expires_at)
  values (v_run, 'blr', least(p_one, p_two), greatest(p_one, p_two), 'expired',
    now() - interval '3 days', now() - interval '1 day');
  return v_run;
end $$;
create function pg_temp.ignored(p_user text) returns int language sql as $$
  select ignored_weeks::int from public.profiles where id = current_setting(p_user)::uuid;
$$;
select set_config('t.uma', pg_temp.member('+919800000011', 'Uma', 'woman')::text, true);
select set_config('t.vik', pg_temp.member('+919800000012', 'Vik', 'man')::text, true);
select set_config('t.wes', pg_temp.member('+919800000013', 'Wes', 'man')::text, true);
select set_config('t.yan', pg_temp.member('+919800000014', 'Yan', 'man')::text, true);
insert into public.blocks (blocker_id, blocked_id)
values (current_setting('t.vik')::uuid, current_setting('t.uma')::uuid);
select public.settle_run(pg_temp.lapsed(current_setting('t.uma')::uuid,
  current_setting('t.vik')::uuid, 3));
select is(pg_temp.ignored('t.uma') + pg_temp.ignored('t.vik'), 0,
  'a blocked pair counts against neither');
update public.profiles set onboarding_state = 'banned' where id = current_setting('t.wes')::uuid;
select public.settle_run(pg_temp.lapsed(current_setting('t.uma')::uuid,
  current_setting('t.wes')::uuid, 4));
select is(pg_temp.ignored('t.uma'), 0, 'a banned counterpart is not the member''s fault');
select public.settle_run(pg_temp.lapsed(current_setting('t.uma')::uuid,
  current_setting('t.yan')::uuid, 5));
select is(pg_temp.ignored('t.uma'), 1, 'one that could have been answered does count');

---------------------------------------------------------------------------
-- Function access
---------------------------------------------------------------------------
select ok(not has_function_privilege('authenticated', f, 'execute'), f || ' is internal')
from unnest(array['public.intro_card(public.introductions, uuid)', 'public.member_card(uuid, boolean)',
  'public.create_date(uuid)', 'public.send_intro_reminders()', 'public.member_can_meet(uuid)',
  'public.pair_is_blocked(uuid, uuid)', 'public.hand_pick_problem(uuid, uuid)']) as f;
select ok(not has_table_privilege('authenticated', 'public.drop_views', 'select'),
  'drop views are not readable');

select * from finish();
rollback;
