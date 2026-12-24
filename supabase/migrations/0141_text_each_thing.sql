-- A member without push got one "there is an update" text, and for the next
-- hour every other thing that needed them was folded into it: a place at an
-- event, picks that close, a photo taken down. Each thing now has its own text,
-- and one already seen no longer stands for what happens after it.

-- As before (0121), but for what one text stands for.
create or replace function public.notifications_text_without_push() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_kind text := public.text_kind(new.kind);
  v_at timestamptz := greatest(new.scheduled_for, now());
  v_local timestamp := greatest(new.scheduled_for, now()) at time zone 'Asia/Kolkata';
  v_about text;
  v_payload jsonb;
  v_body text;
begin
  if v_kind is null or new.channel <> 'push' or new.critical or new.user_id is null
     or new.payload ->> 'no_text' = 'true'
     or exists (select 1 from public.devices d where d.user_id = new.user_id) then
    return null;
  end if;

  -- At most one a day for introductions and for chat messages. One dropped
  -- unsent because it was read gives the day back (mark_read).
  if v_kind = 'intro_waiting' or new.kind = 'new_message' then
    perform public.enqueue_notification(new.user_id, v_kind,
      new.payload || jsonb_build_object('about', v_kind, 'dedupe',
        v_local::date + case when v_local::time >= time '22:00' then 1 else 0 end),
      'sms', v_at);
    return null;
  end if;

  v_about := case
    when new.kind in ('staff_message', 'report_update') then 'staff'
    -- A demand to pay is never swallowed by a notice that a time is held.
    when new.kind = 'payment_due' then 'payment_due:' || coalesce(new.payload ->> 'date_id', '')
    when v_kind in ('booking_due', 'date_set')
      then v_kind || ':' || coalesce(new.payload ->> 'date_id', '')
    -- One for each match that needs a time.
    when v_kind = 'pick_time' then v_kind || ':' || coalesce(new.payload ->> 'intro_id', '')
    -- Photos and answers taken down together are one thing to put right.
    when new.kind in ('photo_rejected', 'prompt_rejected') then 'profile_item'
    -- Everything else that needs them: by what happened, and to which event.
    when v_kind = 'action_needed' then new.kind || ':' || coalesce(new.payload ->> 'event_id', '')
    else v_kind end;
  v_payload := new.payload || jsonb_build_object('about', v_about,
    'notices', jsonb_build_array(new.id), 'dedupe', new.kind || ':' || new.id);
  select public.render_text(t.body, v_payload) into v_body
  from public.notification_templates t where t.kind = v_kind and t.channel = 'sms';

  -- One "finish booking or lose the time" text a date an hour, whatever it says:
  -- holding a time and letting it go writes a new deadline each time. One that is
  -- still waiting takes the newest deadline. The rest need the same words.
  update public.notifications n set
    payload = jsonb_set(
      case when v_kind = 'booking_due' and n.sent_at is null and n.payload ->> 'about' = v_about
           then n.payload || jsonb_build_object('deadline', new.payload -> 'deadline')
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
        or (v_about <> 'staff' and x.error is null and x.sent_at > now() - interval '1 hour'
            -- Something to act on is news again once the last has been seen.
            and (v_kind <> 'action_needed'
                 or not public.text_is_moot(x.kind, x.user_id, x.payload))))
    order by x.scheduled_for desc limit 1);
  if found then
    return null;
  end if;
  -- A deadline, a date about to start and an urgent reply from a person don't
  -- wait for the morning; their push was not moved there either.
  perform public.enqueue_notification(new.user_id, v_kind, v_payload, 'sms', v_at,
    v_kind = 'booking_due' or new.kind = 'date_reminder' or v_about = 'staff');
  return null;
end $$;
