-- Members whose phone takes no push (the web app, which is what an iPhone has,
-- or notifications refused) heard only of what goes by text anyway. The few
-- other notices that need them to act are now texted too. Three texts cover
-- them, each needing one registered template, and none says who it is about.
insert into public.notification_templates (kind, channel, title, body, category, critical) values
  ('intro_waiting', 'sms', 'Mila',
   'Mila: an introduction is waiting for your answer. Open Mila to see it before it closes.',
   'general', false),
  ('message_waiting', 'sms', 'Mila', 'Mila: you have a new message. Open Mila to read it.',
   'general', false),
  ('action_needed', 'sms', 'Mila',
   'Mila: something on your account needs you. Open Mila to see what it is.',
   'general', false);

-- Which text stands in for a notice, or null for one that can wait.
create function public.text_kind(p_kind text) returns text
language sql immutable set search_path = '' as $$
  select case
    when p_kind in ('weekly_drop', 'event_match', 'intro_reminder') then 'intro_waiting'
    when p_kind = 'new_message' then 'message_waiting'
    when p_kind in ('intro_mutual', 'slots_ready', 'slot_held', 'slot_released',
      'booking_lapsed', 'date_booked', 'date_reminder', 'profile_changes', 'photo_rejected',
      'prompt_rejected', 'staff_message', 'report_update', 'paused_for_inactivity',
      'event_spot', 'event_changed', 'picks_open') then 'action_needed'
  end;
$$;

-- A push nobody can receive gets a text row beside it. A notice switched off in
-- the settings never became a push, so it is not texted either, and the text
-- waits out the quiet hours. Critical notices already fall back on their own.
create function public.notifications_text_without_push() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_kind text := public.text_kind(new.kind);
  v_at timestamptz := greatest(new.scheduled_for, now());
  v_local timestamp := greatest(new.scheduled_for, now()) at time zone 'Asia/Kolkata';
  v_day date;
begin
  if v_kind is null or new.channel <> 'push' or new.critical or new.user_id is null
     or exists (select 1 from public.devices d where d.user_id = new.user_id) then
    return null;
  end if;
  -- The day it will arrive: at most one text a day for introductions and for
  -- messages, and one for each other thing to do.
  v_day := v_local::date + case when v_local::time >= time '22:00' then 1 else 0 end;
  perform public.enqueue_notification(new.user_id, v_kind,
    new.payload || jsonb_build_object('dedupe',
      case v_kind when 'action_needed'
        then new.kind || ':' || coalesce(new.route, '') || ':' else '' end || v_day),
    'sms', v_at);
  return null;
end $$;
create trigger notifications_text_without_push after insert on public.notifications
  for each row execute function public.notifications_text_without_push();

-- As before (0021); a message read in time is not texted about either.
create or replace function public.mark_read(conversation_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_member();
  v_conv public.conversations := public.my_conversation(mark_read.conversation_id, v_uid);
begin
  insert into public.conversation_reads (conversation_id, user_id, read_at)
  values (v_conv.id, v_uid, clock_timestamp())
  on conflict (conversation_id, user_id) do update set read_at = excluded.read_at;
  -- No buzz for something already seen.
  update public.notifications n set sent_at = now(), error = 'read', read_at = now()
  where n.user_id = v_uid and n.kind in ('new_message', 'message_waiting') and n.sent_at is null
    and n.payload ->> 'conversation_id' = v_conv.id::text;
end $$;
