-- A suspension outlives the account, and the name is compared with the ID.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

create function pg_temp.call(p_user uuid, p_sql text) returns jsonb language plpgsql as $$
declare v_result jsonb;
begin
  perform tests.authenticate(p_user);
  execute p_sql into v_result;
  perform tests.as_postgres();
  return v_result;
end $$;

-- Deleted by the member, the 30 days passed, erased.
create function pg_temp.erase(p_user uuid) returns boolean language plpgsql as $$
begin
  perform public.delete_account(p_user);
  update public.profiles set erase_after = now() - interval '1 minute' where id = p_user;
  return public.erase_member(p_user);
end $$;

create function pg_temp.on_hold(p_user uuid) returns text language sql as $$
  select concat_ws(' ', p.suspended_at is not null, p.suspend_reason)
  from public.profiles p where p.id = p_user;
$$;

grant execute on function pg_temp.t(text) to authenticated;

select set_config('t.safety', tests.create_staff('saf200@test.invalid', 'safety')::text, true);

---------------------------------------------------------------------------
-- Suspensions
---------------------------------------------------------------------------
select set_config('t.kiran', tests.create_member('+919710000001', 'active', 'man')::text, true);
select set_config('t.plain', tests.create_member('+919710000002', 'active', 'man')::text, true);
select set_config('t.lifted', tests.create_member('+919710000003', 'active', 'man')::text, true);
select set_config('t.old', tests.create_member('+919710000004', 'active', 'man')::text, true);

select pg_temp.call(pg_temp.t('safety'), format(
  'select public.admin_suspend(%L, ''Reported twice; being looked at.'')', pg_temp.t(who)))
from unnest(array['kiran', 'lifted', 'old']) as who;
select pg_temp.call(pg_temp.t('safety'), format(
  'select public.admin_unsuspend(%L, ''Looked into; nothing found.'')', pg_temp.t('lifted')));

select ok(pg_temp.erase(pg_temp.t(who)), who || ' is erased')
from unnest(array['kiran', 'plain', 'lifted', 'old']) as who;
select is((select count(*)::int from public.erased_suspensions), 2,
  'only suspensions still standing are remembered');
select is((select count(*)::int from public.erased_suspensions
  where phone_key like '%9710000001%'), 0, 'as a keyed hash, not the number');
update public.erased_suspensions set expires_at = now() - interval '1 day'
where phone_key = public.phone_key('+919710000004');

select set_config('t.kiran2', tests.create_member('+919710000001', 'phone_verified', 'man')::text, true);
select is(pg_temp.on_hold(pg_temp.t('kiran2')), 't Reported twice; being looked at.',
  'the same number comes back on hold, for the same reason');
select is(pg_temp.on_hold(tests.create_member('+919710000002', 'phone_verified', 'man')), 'f',
  'an account never suspended starts clean');
select is(pg_temp.on_hold(tests.create_member('+919710000003', 'phone_verified', 'man')), 'f',
  'so does one whose suspension was lifted');
select is(pg_temp.on_hold(tests.create_member('+919710000004', 'phone_verified', 'man')), 'f',
  'and one past the 12 months');

select ok(exists (
  select 1
  from jsonb_array_elements(pg_temp.call(pg_temp.t('safety'),
    'select public.admin_restricted_members()')) as m
  where m ->> 'user_id' = pg_temp.t('kiran2')::text and m ->> 'status' = 'suspended'
    and m #>> '{history,0,action}' = 'member_suspended'),
  'staff see them on the restricted list with why');

select ok(pg_temp.erase(pg_temp.t('kiran2')), 'erased again');
select is((select count(*)::int from public.erased_suspensions
  where phone_key = public.phone_key('+919710000001')), 1, 'and remembered again');
select is((select count(*)::int from cron.job where jobname = 'purge-erased-suspensions'), 1,
  'old records are purged');

select tests.authenticate(pg_temp.t('safety'));
select throws_ok($$ select * from public.erased_suspensions $$, '42501', null,
  'the table is for the server only');
select tests.as_postgres();

---------------------------------------------------------------------------
-- The name on the ID
---------------------------------------------------------------------------
-- A member ready to submit: identity checked first, name given afterwards.
create function pg_temp.ready(p_name text, p_no int, p_legal text, p_first text)
returns void language plpgsql as $$
declare
  v_id uuid := tests.create_member('+91971000' || lpad(p_no::text, 4, '0'), 'interview_done');
  v_photo uuid;
begin
  update public.private_details set legal_name = p_legal where user_id = v_id;
  update public.profiles set first_name = p_first where id = v_id;
  for i in 0..2 loop
    v_photo := gen_random_uuid();
    perform public.register_photo(v_id, v_photo, v_id || '/checked/' || v_photo || '.jpg',
      i::smallint, 'approved', true, true);
  end loop;
  insert into public.profile_prompts (user_id, prompt_id, answer, position)
  select v_id, q.id, 'A long enough answer.', row_number() over (order by q.sort) - 1
  from public.prompts q order by q.sort limit 3;
  perform set_config('t.' || p_name, v_id::text, true);
end $$;

create function pg_temp.flags(p_name text) returns int language sql as $$
  select count(*)::int from public.moderation_queue
  where user_id = pg_temp.t(p_name) and reason = 'name_mismatch' and status = 'pending';
$$;

select pg_temp.ready('other', 11, 'Arun Kumar', 'Zoltan');
select pg_temp.ready('same', 12, 'Meera Iyer', ' meera ');
select pg_temp.ready('noid', 13, null, 'Sana');

select is(pg_temp.call(pg_temp.t(who), 'select public.submit_profile()') ->> 'state',
  'profile_submitted', who || ' submits')
from unnest(array['other', 'same', 'noid']) as who;
select is(pg_temp.flags('other'), 1, 'a name that isn''t the one on the ID is flagged');
select is(pg_temp.flags('same'), 0, 'the same name is not');
select is(pg_temp.flags('noid'), 0, 'nor is there anything to compare without an ID name');

-- A change while the profile waits is compared too.
select pg_temp.call(pg_temp.t('same'), format(
  'with u as (update public.profiles set first_name = ''Zed'' where id = %L returning 1)
   select to_jsonb(count(*)) from u', pg_temp.t('same')));
select is(pg_temp.flags('same'), 1, 'changed during review: flagged');

select * from finish();
rollback;
