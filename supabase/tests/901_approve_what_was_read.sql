-- A decision releases only what the reviewer read: a change made while something
-- waited goes back to the queue.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
-- The waiting entry for a member, as the reviewer's page holds it.
create function pg_temp.entry(p_who text, p_type text) returns uuid language sql as $$
  select id from public.moderation_queue
  where user_id = pg_temp.t(p_who) and item_type = p_type and status = 'pending';
$$;
grant execute on function pg_temp.t(text) to authenticated;

select set_config('t.reviewer', tests.create_staff('reviewer@t901.test', 'reviewer')::text, true);
select set_config('t.asha', tests.create_member('919800009011', 'active')::text, true);
select set_config('t.ravi', tests.create_member('919800009012', 'active')::text, true);
update public.profiles set is_reviewed = true, job_title = 'Teacher'
where id in (pg_temp.t('asha'), pg_temp.t('ravi'));
insert into public.profile_prompts (user_id, prompt_id, answer, position, moderation)
select pg_temp.t('asha'), p.id, 'Long walks by the lake', 0, 'approved'
from public.prompts p where p.is_active order by p.id limit 1;
select set_config('t.prompt', (select prompt_id from public.profile_prompts
  where user_id = pg_temp.t('asha') and position = 0), true);

---------------------------------------------------------------------------
-- A prompt answer changed twice
---------------------------------------------------------------------------
select tests.authenticate(pg_temp.t('asha'));
select public.save_prompt(0::smallint, current_setting('t.prompt'), 'Ask me about my garden');
select tests.as_postgres();
select set_config('t.read', pg_temp.entry('asha', 'prompt')::text, true);
select tests.authenticate(pg_temp.t('asha'));
select public.save_prompt(0::smallint, current_setting('t.prompt'), 'Something nobody has read');
select tests.authenticate(pg_temp.t('reviewer'));
select throws_ok($$ select public.admin_moderate(pg_temp.t('read'), 'approve') $$,
  'P0001', 'not_pending', 'approving the words read doesn''t release newer ones');
select tests.as_postgres();
select is((select moderation::text from public.profile_prompts
  where user_id = pg_temp.t('asha') and position = 0), 'pending', 'which still wait');
select set_config('t.next', pg_temp.entry('asha', 'prompt')::text, true);
select isnt(pg_temp.t('next'), pg_temp.t('read'), 'in the queue again');
-- Saving the same words changes nothing.
select tests.authenticate(pg_temp.t('asha'));
select public.save_prompt(0::smallint, current_setting('t.prompt'), 'Something nobody has read');
select tests.as_postgres();
select is(pg_temp.entry('asha', 'prompt'), pg_temp.t('next'), 'saved again unchanged, it stays');
select tests.authenticate(pg_temp.t('reviewer'));
select lives_ok($$ select public.admin_moderate(pg_temp.t('next'), 'approve') $$,
  'and what was read can be approved');

---------------------------------------------------------------------------
-- Work text changed again while it waits
---------------------------------------------------------------------------
select tests.authenticate(pg_temp.t('ravi'));
update public.profiles set job_title = 'Head teacher' where id = pg_temp.t('ravi');
select tests.as_postgres();
select set_config('t.read', pg_temp.entry('ravi', 'profile')::text, true);
select tests.authenticate(pg_temp.t('ravi'));
update public.profiles set job_title = 'Unread title' where id = pg_temp.t('ravi');
select tests.authenticate(pg_temp.t('reviewer'));
select throws_ok($$ select public.admin_moderate(pg_temp.t('read'), 'approve') $$,
  'P0001', 'not_pending', 'nor work text');
select tests.as_postgres();
select is((select job_title from public.held_profile_text where user_id = pg_temp.t('ravi')),
  'Teacher', 'others still see what was approved');
select tests.authenticate(pg_temp.t('reviewer'));
select lives_ok(format($$ select public.admin_moderate(%L, 'approve') $$,
  (select x ->> 'queue_id' from jsonb_array_elements(public.admin_moderation_queue()) x
   where x ->> 'user_id' = pg_temp.t('ravi')::text)), 'read again, it is approved');

---------------------------------------------------------------------------
-- An entry the safety team was asked about stays with them when it changes
---------------------------------------------------------------------------
select tests.authenticate(pg_temp.t('asha'));
select public.save_prompt(0::smallint, current_setting('t.prompt'), 'Invest with me today');
select tests.authenticate(pg_temp.t('reviewer'));
select public.admin_moderate_to_safety(
  (select (x ->> 'queue_id')::uuid from jsonb_array_elements(public.admin_moderation_queue()) x
   where x ->> 'user_id' = pg_temp.t('asha')::text), 'scam', 'Reads like a pitch');
select tests.authenticate(pg_temp.t('asha'));
select public.save_prompt(0::smallint, current_setting('t.prompt'), 'Quite harmless words now');
select tests.authenticate(pg_temp.t('reviewer'));
select throws_ok(format($$ select public.admin_moderate(%L, 'approve') $$,
  (select x ->> 'queue_id' from jsonb_array_elements(public.admin_moderation_queue()) x
   where x ->> 'user_id' = pg_temp.t('asha')::text)), 'P0001', 'with_safety',
  'the change waits for safety too');

---------------------------------------------------------------------------
-- A profile edited while a reviewer reads it
---------------------------------------------------------------------------
select tests.as_postgres();
select set_config('t.meera', tests.create_member('919800009013', 'interview_done')::text, true);
update public.profiles set first_name = 'Meera', job_title = 'Nurse',
  onboarding_state = 'profile_submitted', profile_submitted_at = now()
where id = pg_temp.t('meera');
create function pg_temp.page() returns jsonb language sql as $$
  select x from jsonb_array_elements(public.admin_review_queue()) x
  where x ->> 'user_id' = current_setting('t.meera');
$$;
grant execute on function pg_temp.page() to authenticated;
create function pg_temp.approve(p_edits text) returns text language plpgsql as $$
begin
  perform public.admin_review_profile(current_setting('t.meera')::uuid, 'approve', null, p_edits);
  return 'approved';
exception when sqlstate 'P0001' then
  return sqlerrm;
end $$;
grant execute on function pg_temp.approve(text) to authenticated;

select tests.authenticate(pg_temp.t('reviewer'));
select is(pg_temp.page() ->> 'edits', null, 'nothing has changed yet');
select tests.authenticate(pg_temp.t('meera'));
update public.profiles set job_title = 'Unread title' where id = pg_temp.t('meera');
select tests.authenticate(pg_temp.t('reviewer'));
select is(pg_temp.approve(null), 'changed', 'approving what was read first is refused');
select set_config('t.edits', pg_temp.page() ->> 'edits', true);
select tests.authenticate(pg_temp.t('meera'));
update public.profiles set company = 'Also unread' where id = pg_temp.t('meera');
select tests.authenticate(pg_temp.t('reviewer'));
select is(pg_temp.approve(current_setting('t.edits')), 'changed', 'and after a second change');
-- With nothing newer, the approval gets as far as counting the photos.
select is(pg_temp.approve(pg_temp.page() ->> 'edits'), 'need_3_photos',
  'what was just read can be decided');

select * from finish();
rollback;
