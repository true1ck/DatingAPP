-- Two texts for a member whose phone takes no push. "How did it go?" has its
-- own words, apart from the question about a date somebody says they missed;
-- and the check-in asks when it is due, not only once it is late.

-- A new template to register (date_review); checkin_due already is one.
insert into public.notification_templates (kind, channel, title, body, category) values
  ('date_review', 'sms', 'Mila', 'Mila: how did your date go? Open Mila and tell us.',
   'general');

-- As before (0200).
CREATE OR REPLACE FUNCTION public.text_kind(p_kind text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $$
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
      'export_ready', 'meet_again', 'no_show_penalty', 'no_show_checking')
      then 'action_needed'
  end;
$$;

-- As before (0200).
CREATE OR REPLACE FUNCTION public.text_is_moot(p_kind text, p_user_id uuid, p_payload jsonb)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
  select case
    -- A time fell through, and another has been held since or the news was read.
    when p_payload ->> 'about' like 'pick\_again:%' then not exists (
        select 1 from public.dates d
        where d.intro_id::text = p_payload ->> 'intro_id' and d.status = 'pending_slot'
          and d.slot_id is null and d.book_by > now())
      or coalesce((
        select bool_and(public.notice_is_moot(x.value::uuid))
        from jsonb_array_elements_text(p_payload -> 'notices') x), false)
    when p_kind = 'pick_time' then not exists (
      select 1 from public.dates d join public.introductions i on i.id = d.intro_id
      where p_user_id in (i.a_id, i.b_id) and d.status = 'pending_slot' and d.slot_id is null
        and d.book_by > now())
    when p_kind = 'booking_due' and p_payload ? 'date_id' then not exists (
      select 1 from public.dates d
      where d.id::text = p_payload ->> 'date_id'
        and ((d.status = 'pending_slot' and d.slot_id is not null
              and d.held_by is distinct from p_user_id and d.held_until > now())
          or (d.status = 'pending_payment' and d.payer_id = p_user_id and d.pay_by > now())))
    when p_kind = 'date_set' and p_payload ? 'date_id' then not exists (
      select 1 from public.dates d join public.venue_slots s on s.id = d.slot_id
      where d.id::text = p_payload ->> 'date_id' and d.status = 'booked' and s.starts_at > now())
    when p_kind = 'checkin_due' and exists (
      select 1 from public.date_checkins c
      where c.date_id::text = p_payload ->> 'date_id' and c.user_id = p_user_id
        and c.answered_at is not null) then true
    when p_kind in ('date_answer', 'date_review') and exists (
      select 1 from public.feedback f
      where f.date_id::text = p_payload ->> 'date_id' and f.user_id = p_user_id) then true
    when p_kind = 'call_missed' then not exists (
      select 1 from public.verifications v
      where v.user_id = p_user_id and v.status = 'pending' and v.step = 'call')
    -- Everything the one text stands for has been dealt with.
    else coalesce((
      select bool_and(public.notice_is_moot(x.value::uuid))
      from jsonb_array_elements_text(p_payload -> 'notices') x), false)
  end;
$$;
