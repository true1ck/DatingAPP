-- A suspension stays with the phone number across an erased account, and the
-- name a member gives is compared with the name on their ID.

---------------------------------------------------------------------------
-- Suspensions outlast the account
---------------------------------------------------------------------------
-- A keyed hash of the number, kept as long as a block is.
create table public.erased_suspensions (
  phone_key text primary key,
  reason text,
  suspended_at timestamptz not null,
  expires_at timestamptz not null default now() + interval '12 months'
);
alter table public.erased_suspensions enable row level security;  -- server only

-- Before the delete, so that the number is still there to read.
create function public.keep_erased_suspension() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.erased_suspensions as s (phone_key, reason, suspended_at)
  select public.phone_key(d.phone_e164), old.suspend_reason, old.suspended_at
  from public.private_details d where d.user_id = old.id
  on conflict (phone_key) do update set reason = excluded.reason,
    suspended_at = excluded.suspended_at, expires_at = excluded.expires_at;
  return old;
end $$;
create trigger profiles_keep_suspension before delete on public.profiles
  for each row when (old.suspended_at is not null)
  execute function public.keep_erased_suspension();

-- Joining again with the number: on hold as before, until staff lift it. The
-- audit row is what they see as its history.
create function public.restore_erased_suspension() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_kept public.erased_suspensions;
begin
  delete from public.erased_suspensions s
  where s.phone_key = public.phone_key(new.phone_e164) and s.expires_at > now()
  returning s.* into v_kept;
  if v_kept.phone_key is not null then
    update public.profiles p
    set suspended_at = v_kept.suspended_at, suspend_reason = v_kept.reason
    where p.id = new.user_id;
    perform public.audit('system', 'member_suspended', 'profile', new.user_id::text,
      jsonb_build_object('reason', v_kept.reason, 'carried_over', true));
  end if;
  return null;
end $$;
create trigger private_details_suspension after insert on public.private_details
  for each row execute function public.restore_erased_suspension();

select cron.schedule('purge-erased-suspensions', '41 2 * * *',
  'delete from public.erased_suspensions where expires_at < now()');

---------------------------------------------------------------------------
-- The name on the ID
---------------------------------------------------------------------------
-- The identity check comes before the name is asked for, so the two first meet
-- when the profile goes to review. A difference is for the reviewer to judge.
create function public.flag_name_mismatch() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (
      select 1 from public.private_details d
      where d.user_id = new.id and d.legal_name is not null
        and not starts_with(lower(btrim(d.legal_name)), lower(btrim(new.first_name)))) then
    perform public.queue_for_review('profile', new.id, new.id, 'name_mismatch');
  end if;
  return null;
end $$;
create trigger profiles_name_check
  after update of first_name, onboarding_state on public.profiles
  for each row when (new.onboarding_state = 'profile_submitted'
    and (old.onboarding_state is distinct from new.onboarding_state
         or old.first_name is distinct from new.first_name))
  execute function public.flag_name_mismatch();
