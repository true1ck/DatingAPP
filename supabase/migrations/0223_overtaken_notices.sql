-- Two notices that were no longer right by the time they were read.
--
-- A suspension made and lifted overnight still sent both at 08:00, the first
-- saying chats and bookings were off.

-- As before (0036). What was still waiting to go when the opposite happened
-- stays in the list, and neither it nor the news that undoes it is sent.
create or replace function public.profiles_tell_suspension() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_kind text := case when new.suspended_at is null then 'account_restored'
                      else 'account_suspended' end;
  v_other text := case when new.suspended_at is null then 'account_suspended'
                       else 'account_restored' end;
  v_unsent int;
begin
  if new.onboarding_state in ('banned', 'deleted') or new.deleted_at is not null then
    return null;
  end if;
  -- The notice itself, and the text that stands in for it without push.
  with gone as (
    update public.notifications n set sent_at = now(), error = 'moot', dedupe_key = null
    where n.user_id = new.id and n.sent_at is null and n.channel <> 'in_app'
      and (n.claimed_at is null or n.claimed_at < now() - interval '3 minutes')
      and (n.kind = v_other or n.payload ->> 'about' like v_other || ':%')
    returning n.kind
  )
  select count(*) filter (where g.kind = v_other) into v_unsent from gone g;
  perform public.enqueue_notification(new.id, v_kind,
    jsonb_build_object('dedupe', clock_timestamp()::text),
    case when v_unsent > 0 then 'in_app' else 'push' end::public.notif_channel);
  return null;
end $$;

-- When the other account is closed, this one's date is erased with it within
-- minutes: "open Mila to see what happens next" then opened on nothing.
create function public.notifications_date_off_alone() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.dates d
             where d.id::text = new.payload ->> 'date_id' and d.cancel_kind = 'account') then
    -- The whole of it, without saying why.
    new.body := coalesce('Your date on '
        || public.cafe_when((new.payload ->> 'starts_at')::timestamptz)
        || ' is cancelled: please don''t go.', 'Your date is cancelled.')
      || ' If you paid anything for it, you get it all back.';
    new.route := '/you/updates';
  end if;
  return new;
end $$;
create trigger notifications_date_off_alone before insert on public.notifications
  for each row when (new.kind = 'date_cancelled' and new.channel <> 'sms')
  execute function public.notifications_date_off_alone();
