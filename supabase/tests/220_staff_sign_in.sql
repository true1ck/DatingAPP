-- Wrong two-step codes are limited for each account, and staff sessions end.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

-- What Auth sends after checking a code, and whether it may go on.
create function pg_temp.code(p_user text, p_valid boolean) returns text language sql as $$
  select public.hook_mfa_verification_attempt(jsonb_build_object(
    'user_id', pg_temp.t(p_user), 'factor_id', gen_random_uuid(), 'factor_type', 'totp',
    'valid', p_valid)) ->> 'decision';
$$;

create function pg_temp.codes(p_user text, p_valid boolean, p_n int) returns text
language sql as $$
  select string_agg(pg_temp.code(p_user, p_valid), ' ' order by g)
  from generate_series(1, p_n) as g;
$$;

-- As if that many minutes had gone by. In two steps, so that no row lands on
-- another that has yet to move.
create function pg_temp.wait(p_minutes int) returns void language sql as $$
  update public.rate_limits set window_start = window_start - interval '1000 days'
  where bucket = 'mfa_wrong';
  update public.rate_limits set window_start =
    window_start + interval '1000 days' - make_interval(mins => p_minutes)
  where bucket = 'mfa_wrong';
$$;

create function pg_temp.pages(p_user text) returns int language sql as $$
  select count(*)::int from public.ops_alerts
  where kind = 'mfa_locked' and severity = 'p0' and context ->> 'user_id' = pg_temp.t(p_user)::text;
$$;

select set_config('t.owner', tests.create_staff('own220@test.invalid', 'owner')::text, true);
select set_config('t.safety', tests.create_staff('saf220@test.invalid', 'safety')::text, true);
select set_config('t.web', tests.create_web_user('web220@test.invalid')::text, true);

---------------------------------------------------------------------------
-- Wrong codes
---------------------------------------------------------------------------
select ok(has_function_privilege('supabase_auth_admin',
  'public.hook_mfa_verification_attempt(jsonb)', 'execute'), 'Auth may call the hook');
select ok(not has_function_privilege('authenticated',
    'public.hook_mfa_verification_attempt(jsonb)', 'execute')
  and not has_function_privilege('anon',
    'public.hook_mfa_verification_attempt(jsonb)', 'execute'), 'and nobody else from outside');

select is(pg_temp.codes('owner', false, 4), 'continue continue continue continue',
  'four wrong codes are just wrong');
select is(pg_temp.code('owner', true), 'continue', 'and the right one still works');
select is(pg_temp.pages('owner'), 0, 'nobody is paged');
select is(pg_temp.code('owner', false), 'reject', 'the fifth locks the account');
select is(pg_temp.code('owner', true), 'reject', 'even for the right code');
select is(pg_temp.codes('owner', false, 3), 'reject reject reject', 'and it stays');
select is(pg_temp.pages('owner'), 1, 'the person on call is paged once');
select is(pg_temp.code('safety', true), 'continue', 'other accounts are not affected');

select pg_temp.wait(16);
select is(pg_temp.code('owner', true), 'continue', 'it opens again after 15 minutes');

-- Twenty in a day, however slowly they come.
select pg_temp.codes('safety', false, 4);
select pg_temp.wait(16);
select pg_temp.codes('safety', false, 4);
select pg_temp.wait(16);
select pg_temp.codes('safety', false, 4);
select pg_temp.wait(16);
select pg_temp.codes('safety', false, 4);
select pg_temp.wait(16);
select is(pg_temp.codes('safety', false, 3), 'continue continue continue',
  'nineteen wrong codes spread out');
select is(pg_temp.code('safety', false), 'reject', 'the twentieth locks for the day');
select pg_temp.wait(60);
select is(pg_temp.code('safety', true), 'reject', 'an hour later too');
select pg_temp.wait(1440);
select is(pg_temp.code('safety', true), 'continue', 'and opens the next day');

select is(pg_temp.codes('web', false, 5), 'continue continue continue continue reject',
  'the limit holds for any account');
select is(pg_temp.pages('web'), 0, 'but only staff page anyone');

---------------------------------------------------------------------------
-- Sessions
---------------------------------------------------------------------------
create function pg_temp.session(p_name text, p_user text, p_age interval) returns void
language plpgsql as $$
declare v_id uuid := gen_random_uuid();
begin
  insert into auth.sessions (id, user_id, created_at, updated_at, refreshed_at, aal)
  values (v_id, pg_temp.t(p_user), now() - p_age, now(), now(), 'aal2');
  perform set_config('t.' || p_name, v_id::text, true);
end $$;

create function pg_temp.sign_in(p_user text, p_session text, p_aal text default 'aal2')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', jsonb_strip_nulls(jsonb_build_object(
    'sub', pg_temp.t(p_user), 'role', 'authenticated', 'aal', p_aal,
    'session_id', case when p_session is not null
                       then current_setting('t.' || p_session) end))::text, true);
  perform set_config('role', 'authenticated', true);
end $$;

grant execute on function pg_temp.t(text) to authenticated;

select pg_temp.session('fresh', 'owner', interval '11 hours 59 minutes');
select pg_temp.session('old', 'owner', interval '12 hours 1 minute');
select set_config('t.gone', gen_random_uuid()::text, true);

select pg_temp.sign_in('owner', 'fresh');
select ok(public.is_staff() and public.staff_session_current(), 'under 12 hours: staff');
select lives_ok($$ select public.admin_home() $$, 'with the staff tools');

select tests.as_postgres();
select pg_temp.sign_in('owner', 'old');
select ok(not public.is_staff() and not public.staff_session_current(),
  'over 12 hours, however recently refreshed: not staff');
select throws_ok($$ select public.admin_home() $$, 'P0001', 'not_allowed',
  'no staff tools');
select is((select count(*)::int from public.ops_alerts), 0, 'nor staff rows');
select is((select count(*)::int from public.staff_roles
  where user_id = pg_temp.t('owner')), 1,
  'their own role is still theirs to read, so the web can ask them in again');

select tests.as_postgres();
select pg_temp.sign_in('owner', 'gone');
select ok(not public.is_staff(), 'a signed-out session is not staff either');

select tests.as_postgres();
select pg_temp.sign_in('owner', null);
select ok(public.is_staff(), 'a token with no session is judged as before');

-- The second step is still asked for.
select tests.as_postgres();
update public.app_config set value = 'true' where key = 'staff_mfa_required';
select pg_temp.sign_in('owner', 'fresh', 'aal1');
select ok(not public.is_staff(), 'a new session without the second step is not staff');
select ok(public.staff_session_current(), 'though it is current');

select * from finish();
rollback;
