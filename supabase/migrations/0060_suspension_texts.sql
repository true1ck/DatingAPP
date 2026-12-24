-- Being suspended, and being let back, reach a member whose phone takes no push
-- the way other things that need them do: by the "something on your account
-- needs you" text. No template of their own has to be registered.

-- As before (0043), with the two account notices.
create or replace function public.text_kind(p_kind text) returns text
language sql immutable set search_path = '' as $$
  select case
    when p_kind in ('weekly_drop', 'event_match', 'intro_reminder') then 'intro_waiting'
    when p_kind = 'new_message' then 'message_waiting'
    when p_kind in ('intro_mutual', 'slots_ready', 'slot_held', 'slot_released',
      'booking_lapsed', 'date_booked', 'date_reminder', 'profile_changes', 'photo_rejected',
      'prompt_rejected', 'staff_message', 'report_update', 'paused_for_inactivity',
      'event_spot', 'event_changed', 'picks_open', 'account_suspended', 'account_restored')
      then 'action_needed'
  end;
$$;
