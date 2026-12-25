-- Being asked to agree again stops new introductions, and nothing said so. Each
-- member whose agreement is to another notice than the one in force is now
-- told, once for each version: in the app and by push, and without push by the
-- text already registered for something that needs them.

insert into public.notification_templates (kind, channel, title, body, route, category) values
  ('notice_changed', 'push', 'Our privacy notice has changed',
   'Open Mila and agree to it. Until you do, you get no new introductions.', '/consent',
   'general');

-- As before (0202), with the above.
create or replace function public.text_kind(p_kind text) returns text
language sql immutable set search_path = '' as $$
  select case
    when p_kind in ('weekly_drop', 'event_match', 'intro_reminder') then 'intro_waiting'
    when p_kind in ('new_message', 'staff_message', 'report_update') then 'message_waiting'
    -- A time turned down is named: "your date on {time} is off".
    when p_kind = 'slot_released' then 'date_changed'
    when p_kind in ('intro_mutual', 'slots_ready', 'booking_lapsed') then 'pick_time'
    when p_kind in ('slot_held', 'payment_due') then 'booking_due'
    when p_kind in ('date_booked', 'date_reminder') then 'date_set'
    -- "How did it go?" must not read on a lock screen like a question about
    -- what somebody did.
    when p_kind = 'feedback_due' then 'date_review'
    when p_kind = 'no_show_claim' then 'date_answer'
    when p_kind = 'checkin_due' then 'checkin_due'
    when p_kind = 'call_missed' then 'call_missed'
    when p_kind in ('profile_changes', 'photo_rejected', 'prompt_rejected',
      'paused_for_inactivity', 'event_spot', 'event_changed', 'picks_open',
      'account_suspended', 'account_restored', 'booking_expired', 'plans_closed',
      'export_ready', 'meet_again', 'no_show_penalty', 'no_show_checking',
      'notice_changed')
      then 'action_needed'
  end;
$$;

create function public.tell_notice_changed() returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_version text := public.cfg('consent_notice_version') #>> '{}';
  v_user uuid;
begin
  -- One still waiting to go is overtaken, and may be said again if its version
  -- comes back.
  update public.notifications n
  set sent_at = now(), read_at = now(), error = 'moot', dedupe_key = null
  where n.kind = 'notice_changed' and n.channel = 'push' and n.sent_at is null
    and n.payload ->> 'version' is distinct from v_version;
  for v_user in
    select latest.user_id
    from (
      select distinct on (c.user_id) c.user_id, c.granted, c.notice_version
      from public.consents c
      where c.purpose = 'core_service'
      order by c.user_id, c.created_at desc, c.id desc
    ) latest
    join public.profiles p on p.id = latest.user_id
    where latest.granted and latest.notice_version <> v_version
      and p.deleted_at is null and p.onboarding_state not in ('banned', 'deleted')
  loop
    perform public.enqueue_notification(v_user, 'notice_changed',
      jsonb_build_object('version', v_version, 'dedupe', v_version));
  end loop;
end $$;

-- However the version moved: by itself, by staff or by a change of words.
create function public.notice_version_is_told() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform public.tell_notice_changed();
  return null;
end $$;
create trigger app_config_tells_members after update of value on public.app_config
  for each row when (new.key = 'consent_notice_version' and new.value is distinct from old.value)
  execute function public.notice_version_is_told();

-- Agreed: what was said about it is done with, sent or not. A text still
-- waiting is then dropped as for anything read.
create function public.consents_settle_notice() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.purpose = 'core_service' and new.granted
     and new.notice_version = public.cfg('consent_notice_version') #>> '{}' then
    update public.notifications n
    set read_at = coalesce(n.read_at, now()),
        sent_at = coalesce(n.sent_at, now()),
        error = case when n.sent_at is null then 'moot' else n.error end
    where n.user_id = new.user_id and n.kind = 'notice_changed';
  end if;
  return null;
end $$;
create trigger consents_settle_notice after insert on public.consents
  for each row execute function public.consents_settle_notice();

-- Whoever the versions before this one have already left behind.
select public.tell_notice_changed();
