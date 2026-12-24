-- Closing an account as under age erases nothing while a safety case is open:
-- another person's call for help, and what was said, are part of the case. The
-- account is closed at once either way, and is erased as every account is, with
-- what has to be kept noted and the rest of what names them removed.

drop function public.record_underage(uuid, text);

-- Keeps their number out for 90 days, as a hash, and closes the account. True
-- if it may be erased now; otherwise hard-delete erases it once nothing holds
-- it. Safe to repeat.
create function public.record_underage(p_user_id uuid, p_phone_hash text) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if p_phone_hash is not null then
    insert into public.blocked_phones (phone_hash, reason, expires_at)
    values (p_phone_hash, 'underage', now() + interval '90 days')
    on conflict (phone_hash) do update set reason = excluded.reason,
      expires_at = excluded.expires_at;
  end if;
  delete from public.waitlist w using public.private_details d
  where d.user_id = p_user_id and w.phone_e164 = d.phone_e164;
  if exists (select 1 from public.profiles p where p.id = p_user_id) then
    perform public.schedule_erasure(p_user_id, now());
    -- Also for one the identity call had closed itself.
    perform public.close_member(p_user_id, 'delete');
    -- Marked as being erased: there is no taking it back.
    update public.profiles p set deleted_at = coalesce(p.deleted_at, now()),
      deleted_from_state = null, erasing_at = coalesce(p.erasing_at, now())
    where p.id = p_user_id;
    delete from auth.sessions s where s.user_id = p_user_id;
  end if;
  perform public.audit('system', 'underage_refused', 'profile', p_user_id::text, '{}'::jsonb);
  return not public.erasure_is_held(p_user_id);
end $$;
grant execute on function public.record_underage(uuid, text) to service_role;
