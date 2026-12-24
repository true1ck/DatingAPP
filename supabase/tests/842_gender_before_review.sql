-- A mistaken gender can be put right until the profile is first sent for
-- review, and not after. The waitlist and the ID flag follow the correction.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
grant execute on function pg_temp.t(text) to authenticated;

create function pg_temp.says(p_who text, p_gender text) returns text language plpgsql as $$
begin
  perform tests.authenticate(pg_temp.t(p_who));
  execute format('update public.profiles set gender = %L', p_gender);
  perform tests.as_postgres();
  return (select gender::text from public.profiles where id = pg_temp.t(p_who));
exception when insufficient_privilege then
  return sqlerrm;
end $$;

select set_config('t.new', tests.create_member('+919800084201', 'id_verified')::text, true);
select set_config('t.done', tests.create_member('+919800084202', 'interview_done')::text, true);
select set_config('t.sent',
  tests.create_member('+919800084203', 'profile_submitted')::text, true);
select set_config('t.back', tests.create_member('+919800084204', 'rejected')::text, true);
select set_config('t.in', tests.create_member('+919800084205', 'active')::text, true);
update public.profiles set profile_submitted_at = now()
where id in (pg_temp.t('sent'), pg_temp.t('back'), pg_temp.t('in'));

-- The waitlist's answer, and the flag raised when the ID said otherwise.
insert into public.waitlist (phone_e164, city_code, gender, admitted_at)
values ('+919800084201', 'blr', 'woman', now());
insert into public.verifications (user_id, provider, provider_ref, status, doc_gender,
  completed_at, step)
values (pg_temp.t('new'), 'manual', 'r842', 'passed', 'man', now(), 'done');
select public.queue_for_review('profile', pg_temp.t('new'), pg_temp.t('new'), 'gender_mismatch');

select is(pg_temp.says('new', 'man'), 'man', 'corrected after the check');
select is((select gender::text from public.waitlist where phone_e164 = '+919800084201'), 'man',
  'the waitlist follows');
select is((select status::text from public.moderation_queue
    where user_id = pg_temp.t('new') and reason = 'gender_mismatch'), 'approved',
  'and the flag it now matches is closed');
select ok(exists (select 1 from public.audit_log where action = 'gender_corrected'
    and target_id = pg_temp.t('new')::text and meta = '{"from": "woman", "to": "man"}'),
  'the change is on record');
select is(pg_temp.says('new', 'nonbinary'), 'nonbinary', 'and can be corrected again');
select is((select status::text from public.moderation_queue
    where user_id = pg_temp.t('new') and reason = 'gender_mismatch'), 'approved',
  'without reopening anything');
select is(pg_temp.says('new', null), 'protected_field', 'but not taken back');
select is(pg_temp.says('done', 'man'), 'man', 'still open before the profile is sent');

select is(pg_temp.says('sent', 'man'), 'protected_field', 'not once it is sent');
select is(pg_temp.says('back', 'man'), 'protected_field', 'nor when it came back for changes');
select is(pg_temp.says('in', 'man'), 'protected_field', 'nor for a member');

select * from finish();
rollback;
