-- Someone who has set up a second step is staff only in a session that used it,
-- whether or not the service requires one of all staff: the database then asks
-- what the website already asks.

-- As before (0032), with that.
create or replace function public.is_staff(roles public.staff_role[] default null)
returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
      select 1 from public.staff_roles s
      where s.user_id = auth.uid() and s.revoked_at is null
        and (roles is null or s.role = any (roles)))
    and (coalesce(auth.jwt() ->> 'aal', '') = 'aal2'
         or (public.cfg('staff_mfa_required') is distinct from 'true'::jsonb
             and not exists (select 1 from auth.mfa_factors f
                             where f.user_id = auth.uid() and f.status = 'verified')))
    and public.staff_session_current();
$$;
