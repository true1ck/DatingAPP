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

---------------------------------------------------------------------------
-- Let straight in as a woman, then corrected to man: back into the line
---------------------------------------------------------------------------
-- No room for another man until the city's share is raised.
update public.cities set is_open = true, max_male_share = 0.05 where code = 'blr';

create function pg_temp.joins(p_phone text, p_state public.onboarding_state) returns uuid
language plpgsql as $$
declare v_id uuid := tests.create_member(p_phone, p_state);
begin
  insert into public.waitlist (phone_e164, city_code, gender, admitted_at)
  values (p_phone, 'blr', 'woman', now());
  update public.profiles set interested_in = '{woman}', intent = 'serious',
    area_id = (select id from public.areas where city_code = 'blr' limit 1)
  where id = v_id;
  return v_id;
end $$;
select set_config('t.fresh', pg_temp.joins('+919800084206', 'phone_verified')::text, true);
select set_config('t.checked', pg_temp.joins('+919800084207', 'id_verified')::text, true);
select set_config('t.ready', pg_temp.joins('+919800084208', 'interview_done')::text, true);
select set_config('t.invited', pg_temp.joins('+919800084209', 'id_verified')::text, true);
select set_config('t.partnered', pg_temp.joins('+919800084210', 'id_verified')::text, true);
insert into public.invites (inviter_id, redeemed_by, redeemed_at)
values (pg_temp.t('in'), pg_temp.t('invited'), now());
with partner as (
  insert into public.partners (name, kind, city_code, contact_email)
  values ('Cafe 842', 'cafe', 'blr', 'cafe@t842.test') returning id
)
insert into public.partner_members (user_id, partner_id, share_until)
select pg_temp.t('partnered'), id, now() + interval '6 months' from partner;

create function pg_temp.place(p_who text) returns text language sql as $$
  select case when w.admitted_at is null then 'waiting' else 'in' end
  from public.waitlist w join public.private_details d on d.phone_e164 = w.phone_e164
  where d.user_id = pg_temp.t(p_who);
$$;
create function pg_temp.route(p_who text) returns text language plpgsql as $$
declare v_route text;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  v_route := public.get_onboarding() ->> 'next_route';
  perform tests.as_postgres();
  return v_route;
end $$;

select is(pg_temp.says(w, 'man'), 'man', w || ' corrects to man')
from unnest(array['fresh', 'checked', 'ready', 'invited', 'partnered']) w;
select is(pg_temp.place(w), 'waiting', w || ' is back in line')
from unnest(array['fresh', 'checked', 'ready']) w;
select is(pg_temp.place(w), 'in', w || ' came in by another door and stays')
from unnest(array['invited', 'partnered']) w;
select is(pg_temp.route(w), '/join', w || ' is shown their place')
from unnest(array['fresh', 'checked', 'ready']) w;
select isnt(pg_temp.route('invited'), '/join', 'an invited man goes on');
select throws_ok(format(
  'update public.profiles set onboarding_state = ''profile_submitted'' where id = %L',
  pg_temp.t('ready')), 'P0001', 'waitlisted', 'no review before their turn');

select public.admit_waitlist('blr');
select is(pg_temp.place(w), 'waiting', w || ' is not taken for in by being past a step')
from unnest(array['checked', 'ready']) w;

-- A correction back lets them straight in again.
select is(pg_temp.says('checked', 'woman'), 'woman', 'corrected back');
select is(pg_temp.place('checked'), 'in', 'and in at once, as before');

-- Their turn comes as any man's does.
update public.cities set max_male_share = 1 where code = 'blr';
select public.admit_waitlist('blr');
select is(pg_temp.place(w), 'in', w || ' is let in in turn')
from unnest(array['fresh', 'ready']) w;
select is(pg_temp.route('fresh'), '/onboarding/verify', 'and goes on');
select lives_ok(format(
  'update public.profiles set onboarding_state = ''profile_submitted'' where id = %L',
  pg_temp.t('ready')), 'to review too');

select * from finish();
rollback;
