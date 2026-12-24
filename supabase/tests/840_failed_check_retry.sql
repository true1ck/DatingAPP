-- A check that failed or ran out can be taken again; it is never shown as done.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
grant execute on function pg_temp.t(text) to authenticated;

-- Someone whose turn it is, with one check of the given outcome.
create function pg_temp.checked(p_phone text, p_status public.verification_status,
  p_reason text default null) returns uuid language plpgsql as $$
declare v_id uuid := tests.create_member(p_phone, 'phone_verified');
begin
  insert into public.waitlist (phone_e164, city_code, gender, admitted_at)
  values (p_phone, 'blr', 'woman', now());
  insert into public.verifications (user_id, provider, provider_ref, status, failure_reason,
    attempts, completed_at, step)
  values (v_id, 'manual', 'r' || right(p_phone, 6), p_status, p_reason, 1, now(), 'done');
  return v_id;
end $$;

create function pg_temp.answer(p_who uuid) returns jsonb language plpgsql as $$
declare v_out jsonb;
begin
  perform tests.authenticate(p_who);
  v_out := public.get_verification();
  perform tests.as_postgres();
  return jsonb_build_object('status', v_out ->> 'status', 'step', v_out ->> 'step',
    'left', v_out -> 'attempts_left');
end $$;

select set_config('t.failed',
  pg_temp.checked('+919800084001', 'failed', 'face_mismatch')::text, true);
select set_config('t.expired', pg_temp.checked('+919800084002', 'expired')::text, true);
select set_config('t.young', pg_temp.checked('+919800084003', 'failed', 'underage')::text, true);
select set_config('t.passed', pg_temp.checked('+919800084004', 'passed')::text, true);
insert into public.verifications (user_id, provider, provider_ref, status, attempts, created_at)
values (pg_temp.t('passed'), 'manual', 'later-840', 'failed', 2, now() + interval '1 second');

select is(pg_temp.answer(pg_temp.t('failed')),
  '{"status": "failed", "step": "start", "left": 2}'::jsonb, 'a failed check starts over');
select is(pg_temp.answer(pg_temp.t('expired')),
  '{"status": "expired", "step": "start", "left": 2}'::jsonb, 'so does one that ran out');
select is(pg_temp.answer(pg_temp.t('young')) ->> 'step', 'done',
  'someone under age is not offered another');
select is(pg_temp.answer(pg_temp.t('passed')) - 'left',
  '{"status": "passed", "step": "done"}'::jsonb, 'a pass stays done');

select is(public.start_verification(pg_temp.t('failed'), 'manual', 'again-840') ->> 'step',
  'selfie', 'and the next one begins with a new picture');
select is(pg_temp.answer(pg_temp.t('failed')) ->> 'status', 'pending', 'which is then under way');

select * from finish();
rollback;
