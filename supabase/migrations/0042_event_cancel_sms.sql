-- A cancelled event has to reach the people who would travel to it. It is no
-- longer an "event notice" that can be switched off, and when a push can't
-- arrive (no device, the browser app, a refused push) it goes by text.
update public.notification_templates
set body = '{title}, {time}, is cancelled. Please don''t travel to it.',
    category = 'general', critical = true
where kind = 'event_cancelled' and channel = 'push';

insert into public.notification_templates (kind, channel, title, body, category, critical) values
  ('event_cancelled', 'sms', 'Mila',
   'Mila: the event on {time} you signed up for is cancelled. Please don''t travel to it.',
   'general', true);

-- As before (0025); the message says when the event was.
create or replace function public.cancel_event(p_event_id uuid, p_reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_event public.events;
  v_guest record;
begin
  select * into v_event from public.events e where e.id = p_event_id for update;
  if v_event.id is null or v_event.cancelled_at is not null then
    return;
  end if;
  update public.events e
  set cancelled_at = now(), cancel_reason = left(p_reason, 300), submitted_at = null
  where e.id = p_event_id;
  delete from public.notifications n
  where n.sent_at is null and n.kind in ('event_reminder', 'event_spot', 'picks_open')
    and n.payload ->> 'event_id' = p_event_id::text;
  update public.partner_codes c set is_active = false where c.event_id = p_event_id;
  if v_event.approved_at is null then
    return;
  end if;
  for v_guest in
    select r.user_id from public.event_rsvps r
    where r.event_id = p_event_id and r.status in ('going', 'waitlisted')
  loop
    perform public.enqueue_notification(v_guest.user_id, 'event_cancelled', jsonb_build_object(
      'event_id', p_event_id, 'title', v_event.title, 'dedupe', p_event_id,
      -- "Sat 7 Mar, 7:00 PM": short enough for a variable in a registered text.
      'time', to_char(v_event.starts_at at time zone 'Asia/Kolkata', 'Dy FMDD Mon, FMHH12:MI AM')),
      p_urgent => v_event.starts_at < now() + interval '12 hours');
  end loop;
  if v_event.starts_at > now() then
    update public.event_rsvps r set status = 'cancelled', waitlisted_at = null
    where r.event_id = p_event_id and r.status <> 'cancelled';
  end if;
end $$;
