-- Staff sign-in: a limit on wrong two-step codes for each account, and sessions
-- that stop counting as staff after 12 hours.

---------------------------------------------------------------------------
-- Wrong two-step codes
---------------------------------------------------------------------------
-- Auth's MFA verification attempt hook: Auth asks after checking every code.
-- Five wrong codes in 15 minutes, or twenty in a day, and every code is refused,
-- right or wrong, until enough of them are that old. Auth ends the person's
-- sessions when told to reject. Counts live in rate_limits, which keeps a day.
create function public.hook_mfa_verification_attempt(event jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_user uuid := (event ->> 'user_id')::uuid;
  v_recent int;
  v_day int;
begin
  -- One attempt at a time for this person, so that every one is counted.
  perform pg_advisory_xact_lock(hashtextextended('mfa_wrong:' || v_user::text, 0));
  select coalesce(sum(r.count) filter (
           where r.window_start > now() - interval '15 minutes'), 0),
         coalesce(sum(r.count), 0)
  into v_recent, v_day
  from public.rate_limits r
  where r.user_id = v_user and r.bucket = 'mfa_wrong'
    and r.window_start > now() - interval '24 hours';

  if v_recent < 5 and v_day < 20 then
    if coalesce((event ->> 'valid')::boolean, false) then
      return jsonb_build_object('decision', 'continue');
    end if;
    insert into public.rate_limits as r (user_id, bucket, window_start, count)
    values (v_user, 'mfa_wrong', date_trunc('minute', now()), 1)
    on conflict (user_id, bucket, window_start) do update set count = r.count + 1;
    if v_recent < 4 and v_day < 19 then
      return jsonb_build_object('decision', 'continue');
    end if;
    -- Only a staff account pages the person on call.
    if exists (select 1 from public.staff_roles s
               where s.user_id = v_user and s.revoked_at is null) then
      perform public.raise_alert('mfa_locked', 'p0',
        'mfa_locked:' || v_user::text || ':' || (now() at time zone 'Asia/Kolkata')::date,
        'A staff account is locked after repeated wrong two-step codes. Ring them. If it '
        || 'wasn''t them, someone else can sign in as them: remove their access now.',
        jsonb_build_object('user_id', v_user));
    end if;
  end if;
  return jsonb_build_object('decision', 'reject',
    'message', 'Too many wrong codes. Sign in again later.');
end $$;
grant execute on function public.hook_mfa_verification_attempt(jsonb) to supabase_auth_admin;

---------------------------------------------------------------------------
-- Staff sessions
---------------------------------------------------------------------------
-- Counted from sign-in, however often the session was refreshed since. A token
-- with no session (the database tests, server calls) is not a browser left open.
create function public.staff_session_current() returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.jwt() ->> 'session_id' is null
    or exists (select 1 from auth.sessions s
               where s.id = (auth.jwt() ->> 'session_id')::uuid
                 and s.created_at > now() - interval '12 hours');
$$;
grant execute on function public.staff_session_current() to authenticated;

create or replace function public.is_staff(roles public.staff_role[] default null)
returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
      select 1 from public.staff_roles s
      where s.user_id = auth.uid() and s.revoked_at is null
        and (roles is null or s.role = any (roles)))
    and (public.cfg('staff_mfa_required') is distinct from 'true'::jsonb
         or coalesce(auth.jwt() ->> 'aal', '') = 'aal2')
    and public.staff_session_current();
$$;
