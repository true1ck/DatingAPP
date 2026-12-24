-- What a member without push is told. One "there is an update" text used to
-- stand for everything that followed within an hour, a time turned down was
-- folded into "you both said yes", only the first chat message of a day was
-- texted, and nothing asked how a date went. The rule now: nothing that needs
-- the person, has a deadline or changes a date is folded into an earlier or
-- unrelated text.
--
-- Two new texts need a registered template (date_answer, call_missed); three
-- are reworded (date_set, pick_time, date_cancelled). The runbook lists them.

insert into public.notification_templates (kind, channel, title, body, category, critical) values
  ('date_answer', 'sms', 'Mila',
   'Mila: we need your answer about your date by {deadline}. Open Mila.', 'general', false),
  ('call_missed', 'sms', 'Mila',
   'Mila: we tried to ring you to check your ID. We will try again soon.', 'general', false);

update public.notification_templates
set body = 'Mila: your date is {time} at {place}. Open Mila for details.'
where kind = 'date_set' and channel = 'sms';
-- Said after a mutual yes and when times are ready alike, and when one fell through.
update public.notification_templates
set body = 'Mila: your date needs a time. Open Mila to pick one.'
where kind = 'pick_time' and channel = 'sms';
update public.notification_templates
set body = 'Mila: your date ({time}) was cancelled. Open Mila for details.'
where kind = 'date_cancelled' and channel = 'sms';

-- A time as a text says it on the day it goes: "today 8 PM", "tomorrow 8 PM",
-- and otherwise the day, as format_when.
create function public.text_when(p_at timestamptz, p_sent timestamptz default now())
returns text language sql stable set search_path = '' as $$
  select case (p_at at time zone 'Asia/Kolkata')::date - (p_sent at time zone 'Asia/Kolkata')::date
    when 0 then 'today ' || split_part(public.format_when(p_at), ' ', 2)
      || ' ' || split_part(public.format_when(p_at), ' ', 3)
    when 1 then 'tomorrow ' || split_part(public.format_when(p_at), ' ', 2)
      || ' ' || split_part(public.format_when(p_at), ' ', 3)
    else public.format_when(p_at) end;
$$;

-- Which text stands in for a notice, or null for one that can wait.
create or replace function public.text_kind(p_kind text) returns text
language sql immutable set search_path = '' as $$
  select case
    when p_kind in ('weekly_drop', 'event_match', 'intro_reminder') then 'intro_waiting'
    when p_kind in ('new_message', 'staff_message', 'report_update') then 'message_waiting'
    when p_kind in ('intro_mutual', 'slots_ready', 'slot_released', 'booking_lapsed')
      then 'pick_time'
    when p_kind in ('slot_held', 'payment_due') then 'booking_due'
    when p_kind in ('date_booked', 'date_reminder') then 'date_set'
    when p_kind in ('feedback_due', 'no_show_claim') then 'date_answer'
    when p_kind = 'call_missed' then 'call_missed'
    when p_kind in ('profile_changes', 'photo_rejected', 'prompt_rejected',
      'paused_for_inactivity', 'event_spot', 'event_changed', 'picks_open',
      'account_suspended', 'account_restored', 'booking_expired', 'plans_closed',
      'export_ready', 'meet_again', 'no_show_penalty', 'no_show_checking')
      then 'action_needed'
  end;
$$;

-- As before (0080), also carrying the café and the times themselves, for the
-- text to say them as they read on the day it goes.
create or replace function public.tell_date(
  p_date_id uuid, p_user_id uuid, p_kind text, p_dedupe text,
  p_urgent boolean default false, p_channel public.notif_channel default 'push'
) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_row record;
  v_by timestamptz;
begin
  select d.intro_id, o.id as other_id, o.first_name, s.starts_at, v.name as place,
         coalesce(d.pay_by, d.held_until) as deadline
  into v_row
  from public.dates d
  join public.introductions i on i.id = d.intro_id
  join public.profiles o
    on o.id = case when i.a_id = p_user_id then i.b_id else i.a_id end
  join public.profiles me on me.id = p_user_id
    and me.onboarding_state not in ('banned', 'deleted')
  left join public.venue_slots s on s.id = d.slot_id
  left join public.venues v on v.id = s.venue_id
  where d.id = p_date_id;
  if not found then
    return;
  end if;
  v_by := case p_kind
    -- Two days after it started, a date is closed as met.
    when 'feedback_due' then v_row.starts_at + interval '48 hours'
    else v_row.deadline end;
  perform public.enqueue_notification(p_user_id, p_kind,
    jsonb_build_object('date_id', p_date_id, 'intro_id', v_row.intro_id,
      'name', v_row.first_name,
      -- A cancelled date's text says which one, as it reads today.
      'time', case when p_kind = 'date_cancelled'
                   then coalesce(public.text_when(v_row.starts_at), 'time not set')
                   else public.format_when(v_row.starts_at) end,
      'place', left(v_row.place, 30),
      'deadline', public.format_when(v_by),
      'starts_at', v_row.starts_at, 'deadline_at', v_by,
      'dedupe', p_dedupe),
    p_channel, now(), p_urgent);
end $$;

-- As before (0121), but for what one text stands for.
create or replace function public.notifications_text_without_push() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_kind text := public.text_kind(new.kind);
  v_at timestamptz := greatest(new.scheduled_for, now());
  v_local timestamp := greatest(new.scheduled_for, now()) at time zone 'Asia/Kolkata';
  v_day date;
  v_chat text := coalesce(new.payload ->> 'conversation_id', '');
  v_said jsonb := new.payload;
  v_about text;
  v_payload jsonb;
  v_body text;
  v_urgent boolean;
  v_date record;
begin
  if v_kind is null or new.channel <> 'push' or new.critical or new.user_id is null
     or new.payload ->> 'no_text' = 'true'
     or exists (select 1 from public.devices d where d.user_id = new.user_id) then
    return null;
  end if;
  v_day := v_local::date + case when v_local::time >= time '22:00' then 1 else 0 end;

  -- One a day for introductions, and one for the reminder before they close.
  -- One dropped unsent because it was read gives the day back (mark_read).
  if v_kind = 'intro_waiting' then
    perform public.enqueue_notification(new.user_id, v_kind,
      new.payload || jsonb_build_object('about', v_kind, 'dedupe',
        v_day || case when new.kind = 'intro_reminder' then ':closing' else '' end),
      'sms', v_at);
    return null;
  end if;

  if new.kind = 'new_message' then
    select s.starts_at into v_date from public.dates d
    join public.venue_slots s on s.id = d.slot_id
    where d.id::text = new.payload ->> 'date_id' and d.status = 'booked'
      and (v_local::date = (s.starts_at at time zone 'Asia/Kolkata')::date
        or v_at between s.starts_at - interval '3 hours' and s.starts_at + interval '6 hours');
    if not found then
      -- One a chat a day.
      perform public.enqueue_notification(new.user_id, v_kind,
        new.payload || jsonb_build_object('about', v_kind, 'dedupe', v_day || ':' || v_chat),
        'sms', v_at);
    -- On the day of the date a message may be "running late": each is texted,
    -- unless one is still to go, or has just gone and the chat not been opened.
    elsif not exists (
        select 1 from public.notifications x
        where x.user_id = new.user_id and x.channel = 'sms' and x.kind = v_kind
          and x.payload ->> 'conversation_id' = v_chat
          and (x.sent_at is null
            or (x.error is null and x.sent_at > v_at - interval '30 minutes'
                and not exists (select 1 from public.conversation_reads r
                                where r.conversation_id::text = v_chat
                                  and r.user_id = new.user_id and r.read_at >= x.sent_at)))) then
      perform public.enqueue_notification(new.user_id, v_kind,
        new.payload || jsonb_build_object('about', v_kind, 'dedupe', new.id),
        'sms', v_at,
        v_at between v_date.starts_at - interval '3 hours'
                 and v_date.starts_at + interval '6 hours');
    end if;
    return null;
  end if;

  v_about := case
    when new.kind in ('staff_message', 'report_update') then 'staff'
    -- A demand to pay is never swallowed by a notice that a time is held.
    when new.kind = 'payment_due' then 'payment_due:' || coalesce(new.payload ->> 'date_id', '')
    when v_kind in ('booking_due', 'date_set')
      then v_kind || ':' || coalesce(new.payload ->> 'date_id', '')
    -- A time that fell through is news of its own, whatever the match was told.
    when new.kind in ('slot_released', 'booking_lapsed')
      then 'pick_again:' || coalesce(new.payload ->> 'intro_id', '')
    when v_kind = 'pick_time' then v_kind || ':' || coalesce(new.payload ->> 'intro_id', '')
    -- Photos and answers taken down together are one thing to put right.
    when new.kind in ('photo_rejected', 'prompt_rejected') then 'profile_item'
    when v_kind = 'call_missed' then v_kind
    -- Everything else: by what happened, and to which event or date.
    else new.kind || ':' || coalesce(new.payload ->> 'event_id', new.payload ->> 'date_id', '')
  end;

  -- Times as they will read on the day the text goes.
  if v_kind = 'date_set' and new.payload ->> 'starts_at' is not null then
    v_said := v_said || jsonb_build_object('time',
      public.text_when((new.payload ->> 'starts_at')::timestamptz, v_at));
  elsif v_kind in ('booking_due', 'date_answer')
        and new.payload ->> 'deadline_at' is not null then
    v_said := v_said || jsonb_build_object('deadline',
      public.text_when((new.payload ->> 'deadline_at')::timestamptz, v_at));
  end if;
  v_payload := v_said || jsonb_build_object('about', v_about,
    'notices', jsonb_build_array(new.id), 'dedupe', new.kind || ':' || new.id);
  select public.render_text(t.body, v_payload) into v_body
  from public.notification_templates t where t.kind = v_kind and t.channel = 'sms';

  -- One "finish booking or lose the time" text a date an hour, whatever it says:
  -- holding a time and letting it go writes a new deadline each time. One that is
  -- still waiting takes the newest deadline. The rest need the same words.
  update public.notifications n set
    payload = jsonb_set(
      case when v_kind = 'booking_due' and n.sent_at is null and n.payload ->> 'about' = v_about
           then n.payload || jsonb_build_object('deadline', v_said -> 'deadline')
           else n.payload end,
      '{notices}', coalesce(n.payload -> 'notices', '[]'::jsonb) || to_jsonb(new.id)),
    body = case when v_kind = 'booking_due' and n.sent_at is null
                  and n.payload ->> 'about' = v_about then v_body else n.body end
  where n.id = (
    select x.id from public.notifications x
    where x.user_id = new.user_id and x.channel = 'sms' and x.kind = v_kind
      and (x.payload ->> 'about' = v_about
           or (new.kind = 'slot_held'
               and x.payload ->> 'about' = 'payment_due:' || coalesce(new.payload ->> 'date_id', '')))
      and (v_kind = 'booking_due' or x.body = v_body)
      and ((x.sent_at is null and x.scheduled_for <= v_at)
        or (v_about <> 'staff' and x.error is null
            and x.sent_at > now() - case when v_kind = 'call_missed' then interval '6 hours'
                                         else interval '1 hour' end
            -- Something to act on is news again once the last has been seen.
            and (v_kind not in ('action_needed', 'date_answer')
                 or not public.text_is_moot(x.kind, x.user_id, x.payload))))
    order by x.scheduled_for desc limit 1);
  if found then
    return null;
  end if;
  -- A deadline, a date about to start and an urgent reply from a person don't
  -- wait for the morning; their push was not moved there either.
  v_urgent := v_kind = 'booking_due' or new.kind = 'date_reminder' or v_about = 'staff';
  perform public.enqueue_notification(new.user_id, v_kind, v_payload, 'sms', v_at, v_urgent);
  return null;
end $$;

-- As before (0080); also dropping a question already answered, and news of a
-- call that has since happened.
create or replace function public.text_is_moot(p_kind text, p_user_id uuid, p_payload jsonb)
returns boolean
language sql stable security definer set search_path = '' as $$
  select case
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
    when p_kind = 'date_answer' and exists (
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
