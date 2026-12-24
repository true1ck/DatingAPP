-- What a member whose phone takes no push is texted, and when.
--
-- * Each text says what kind of thing happened: a match, a time to finish
--   booking (with the deadline), a confirmed date (with the day and time), a
--   message from a person, and otherwise "there is an update".
-- * A notice from a person at Mila is never swallowed by a routine text.
-- * The same words about the same thing go once: not while one is waiting to be
--   sent, and, unless a person wrote, not again within the hour. A text whose
--   matter is already dealt with is dropped.

---------------------------------------------------------------------------
-- Wording. Three templates join the three of 0043, and the variable of each is
-- named in docs/runbooks/production.md.
---------------------------------------------------------------------------
insert into public.notification_templates (kind, channel, title, body, category, critical) values
  ('pick_time', 'sms', 'Mila',
   'Mila: you both said yes. Open Mila to pick a time for your date.', 'general', false),
  ('booking_due', 'sms', 'Mila',
   'Mila: your date time is held. Finish booking in Mila by {deadline} or it is released.',
   'general', false),
  ('date_set', 'sms', 'Mila',
   'Mila: your date is confirmed for {time}. Open Mila for the place.', 'general', false);

update public.notification_templates
set body = 'Mila: there is an update for you. Open Mila to see it.'
where kind = 'action_needed' and channel = 'sms';

-- The person who has to pay is told when the other one confirms.
insert into public.notification_templates (kind, channel, title, body, route, category, critical)
values ('payment_due', 'push', '{name} confirmed your time', 'Pay by {deadline} to book it.',
  '/dates/book/{intro_id}', 'general', false);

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
    when p_kind in ('profile_changes', 'photo_rejected', 'prompt_rejected',
      'paused_for_inactivity', 'event_spot', 'event_changed', 'picks_open',
      'account_suspended', 'account_restored') then 'action_needed'
  end;
$$;

-- A notification about a date, naming the other person. As before (0019), with
-- the time by which a held date has to be finished.
create or replace function public.tell_date(
  p_date_id uuid, p_user_id uuid, p_kind text, p_dedupe text,
  p_urgent boolean default false, p_channel public.notif_channel default 'push'
) returns void
language plpgsql security definer set search_path = '' as $$
declare v_row record;
begin
  select d.intro_id, o.first_name, s.starts_at, coalesce(d.pay_by, d.held_until) as deadline
  into v_row
  from public.dates d
  join public.introductions i on i.id = d.intro_id
  join public.profiles o
    on o.id = case when i.a_id = p_user_id then i.b_id else i.a_id end
  join public.profiles me on me.id = p_user_id
    and me.onboarding_state not in ('banned', 'deleted')
  left join public.venue_slots s on s.id = d.slot_id
  where d.id = p_date_id;
  if not found then
    return;
  end if;
  perform public.enqueue_notification(p_user_id, p_kind,
    jsonb_build_object('date_id', p_date_id, 'intro_id', v_row.intro_id,
      'name', v_row.first_name, 'time', public.format_when(v_row.starts_at),
      'deadline', public.format_when(v_row.deadline), 'dedupe', p_dedupe),
    p_channel, now(), p_urgent);
end $$;

---------------------------------------------------------------------------
-- The text beside a push nobody can receive
---------------------------------------------------------------------------
-- A notice switched off in the settings never became a push, so it is not
-- texted either; critical notices fall back on their own; 'no_text' marks what
-- the member has just done themselves (the acknowledgement of their message).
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
    when v_kind in ('booking_due', 'date_set')
      then v_kind || ':' || coalesce(new.payload ->> 'date_id', '')
    when new.kind in ('account_suspended', 'account_restored') then new.kind
    else v_kind end;
  v_payload := new.payload || jsonb_build_object('about', v_about,
    'notices', jsonb_build_array(new.id), 'dedupe', new.kind || ':' || new.id);
  select public.render_text(t.body, v_payload) into v_body
  from public.notification_templates t where t.kind = v_kind and t.channel = 'sms';

  update public.notifications n set payload = jsonb_set(n.payload, '{notices}',
    coalesce(n.payload -> 'notices', '[]'::jsonb) || to_jsonb(new.id))
  where n.id = (
    select x.id from public.notifications x
    where x.user_id = new.user_id and x.channel = 'sms' and x.kind = v_kind
      and x.payload ->> 'about' = v_about and x.body = v_body
      and ((x.sent_at is null and x.scheduled_for <= v_at)
        or (v_about <> 'staff' and x.error is null and x.sent_at > now() - interval '1 hour'))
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

---------------------------------------------------------------------------
-- Texts that have nothing left to say
---------------------------------------------------------------------------
-- Read in the app, or about an event that has since been called off (which is
-- told by itself).
create function public.notice_is_moot(p_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select n.read_at is not null
      or (n.kind in ('event_changed', 'event_spot', 'picks_open') and exists (
        select 1 from public.events e
        where e.id::text = n.payload ->> 'event_id' and e.cancelled_at is not null))
    from public.notifications n where n.id = p_id), false);
$$;

create function public.text_is_moot(p_kind text, p_user_id uuid, p_payload jsonb)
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
    -- Everything the one text stands for has been dealt with.
    else coalesce((
      select bool_and(public.notice_is_moot(x.value::uuid))
      from jsonb_array_elements_text(p_payload -> 'notices') x), false)
  end;
$$;

-- As before (0018), dropping the moot texts first.
create or replace function public.claim_push(p_limit int default 200) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_claimed jsonb;
begin
  -- News that is days old is not worth a buzz; it stays in the list.
  update public.notifications n set sent_at = now(), error = 'stale'
  where n.channel in ('push', 'sms') and n.sent_at is null
    and n.scheduled_for < now() - case when n.critical then interval '72 hours'
                                       else interval '24 hours' end;

  -- Nor is a text about something already dealt with. It frees its place, so
  -- the next one of its kind is sent.
  update public.notifications n set sent_at = now(), error = 'moot', dedupe_key = null
  where n.channel = 'sms' and n.sent_at is null and n.scheduled_for <= now()
    and (n.next_attempt_at is null or n.next_attempt_at <= now())
    and (n.claimed_at is null or n.claimed_at < now() - interval '3 minutes')
    and public.text_is_moot(n.kind, n.user_id, n.payload);

  with due as (
    select n.id from public.notifications n
    where n.channel in ('push', 'sms') and n.sent_at is null and n.scheduled_for <= now()
      and (n.next_attempt_at is null or n.next_attempt_at <= now())
      and (n.claimed_at is null or n.claimed_at < now() - interval '3 minutes')
    order by n.critical desc, n.scheduled_for
    limit least(greatest(coalesce(p_limit, 200), 1), 500)
    for update skip locked
  ), claimed as (
    update public.notifications n set claimed_at = now(), attempts = n.attempts + 1
    from due where n.id = due.id
    returning n.*
  )
  select jsonb_agg(jsonb_build_object(
    'id', c.id, 'user_id', c.user_id, 'kind', c.kind, 'channel', c.channel,
    'title', c.title, 'body', c.body, 'route', c.route, 'critical', c.critical,
    -- Messages about one chat or one check-in replace each other on the phone.
    'collapse', case
      when c.kind = 'new_message' then 'chat:' || (c.payload ->> 'conversation_id')
      when c.kind in ('checkin_due', 'checkin_followup')
        then 'checkin:' || (c.payload ->> 'date_id')
    end,
    'devices', coalesce((
      select jsonb_agg(jsonb_build_object('token', d.fcm_token, 'platform', d.platform))
      from public.devices d where d.user_id = c.user_id), '[]'::jsonb),
    'sms', case when c.critical or c.channel = 'sms' then jsonb_build_object(
      -- A test number can't receive one, so production doesn't try.
      'phone', (select pd.phone_e164 from public.private_details pd
                join public.profiles p on p.id = pd.user_id
                where pd.user_id = c.user_id
                  and not (p.is_test and public.is_production())),
      'template_id', t.dlt_template_id,
      'variables', coalesce((
        select jsonb_object_agg(m[1], coalesce(c.payload ->> m[1], ''))
        from regexp_matches(t.body, '\{([a-z_]+)\}', 'g') as m), '{}'::jsonb)) end)
    order by c.critical desc, c.scheduled_for, c.id)
  into v_claimed
  from claimed c
  left join public.notification_templates t on t.kind = c.kind and t.channel = 'sms';

  return coalesce(v_claimed, '[]'::jsonb);
end $$;

-- As before (0043); a text dropped unsent no longer counts as the day's one.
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
  update public.notifications n set sent_at = now(), error = 'read', read_at = now(),
    dedupe_key = case when n.channel = 'sms' then null else n.dedupe_key end
  where n.user_id = v_uid and n.kind in ('new_message', 'message_waiting') and n.sent_at is null
    and n.payload ->> 'conversation_id' = v_conv.id::text;
end $$;

---------------------------------------------------------------------------
-- Support
---------------------------------------------------------------------------
-- As before (0035); the acknowledgement is not texted: they have just written
-- and the screen shows the reference.
create or replace function public.contact_support(topic text, message text)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_message text := btrim(coalesce(contact_support.message, ''), E' \t\r\n');
  v_reference text;
  v_id uuid;
  v_email text;
  v_by timestamptz;
  v_text text;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_signed_in', detail = 'Sign in again.';
  elsif not exists (select 1 from public.profiles p where p.id = v_uid) then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  elsif contact_support.topic is null
     or contact_support.topic not in ('help', 'payment', 'safety', 'grievance', 'privacy') then
    raise exception using errcode = 'P0001', message = 'invalid_value',
      detail = 'Choose what your message is about.';
  elsif char_length(v_message) < 10 then
    raise exception using errcode = 'P0001', message = 'too_short',
      detail = 'Tell us a little more.';
  elsif char_length(v_message) > 2000 then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = 'Keep it under 2000 characters.';
  elsif not public.consume_rate_limit(v_uid, 'contact_support', 5, 86400) then
    raise exception using errcode = 'P0001', message = 'rate_limited',
      detail = 'You''ve sent several messages today. We''ll answer the ones we have.';
  end if;

  v_by := now() + case when contact_support.topic in ('safety', 'grievance')
                       then interval '24 hours' else interval '72 hours' end;
  loop
    v_reference := 'ML-' || public.random_code(6);
    insert into public.support_requests (reference, user_id, topic, message, respond_by)
    values (v_reference, v_uid, contact_support.topic, v_message, v_by)
    on conflict (reference) do nothing
    returning id into v_id;
    exit when v_id is not null;
  end loop;
  if contact_support.topic = 'safety' then
    perform public.raise_alert('support_safety', 'warn', 'support:' || v_id,
      'A message about safety is waiting in support.',
      jsonb_build_object('request_id', v_id));
  end if;

  -- The acknowledgement, with the reference.
  select d.email::text into v_email from public.private_details d where d.user_id = v_uid;
  v_text := 'We have your message, reference ' || v_reference || '. We will answer here'
    || case when v_email is null then '.' else ' or by email.' end;
  -- At once: they are holding the phone.
  perform public.enqueue_notification(v_uid, 'staff_message',
    jsonb_build_object('text', v_text, 'reference', v_reference, 'dedupe', v_id::text,
      'no_text', true), 'push', now(), true);
  if v_email is not null then
    perform public.enqueue_notification(v_uid, 'staff_message',
      jsonb_build_object('text', v_text, 'dedupe', 'email:' || v_id), 'email');
  end if;
  return jsonb_build_object('reference', v_reference);
end $$;

-- As before (0035), also saying what became of the text that stands in for the
-- push: 'waiting', 'sent' or 'failed'.
create or replace function public.reply_delivery(p_user_id uuid, p_reply_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'push', (
      select case
        when n.read_at is not null then 'seen'
        when n.sent_at is null then 'waiting'
        when n.error is null then 'delivered'
        when n.error = 'no_device' then 'no_phone'
        else 'not_delivered' end
      from public.notifications n
      where n.dedupe_key = p_user_id::text || ':staff_message:' || p_reply_id::text),
    'text', (
      select case
        when t.sent_at is null then 'waiting'
        when t.error is null then 'sent'
        when t.error in ('read', 'moot') then null
        else 'failed' end
      from public.notifications n
      join public.notifications t on t.user_id = n.user_id and t.channel = 'sms'
        and t.payload -> 'notices' ? n.id::text
      where n.dedupe_key = p_user_id::text || ':staff_message:' || p_reply_id::text
      order by t.scheduled_for desc limit 1),
    'email', (
      select case
        when n.sent_at is null then 'waiting'
        when n.error is null then 'delivered'
        else 'not_delivered' end
      from public.notifications n
      where n.dedupe_key = p_user_id::text || ':staff_message:email:' || p_reply_id::text));
$$;

---------------------------------------------------------------------------
-- Booking
---------------------------------------------------------------------------
-- As before (0019); when the second person confirms and the first has to pay,
-- the first is told, with the time they have.
create or replace function public.book_date(date_id uuid, slot_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_consented_member();
  v_date_id uuid := book_date.date_id;
  v_slot_id uuid := book_date.slot_id;
  v_date public.dates;
  v_intro public.introductions;
  v_other uuid;
  v_slot public.venue_slots;
  v_payer uuid;
  v_member uuid;
begin
  -- One booking per member at a time, so two at once can't both pass the
  -- clash check. Taken in one order, before any row lock.
  for v_member in select m from public.date_members(v_date_id) as x(m) order by m loop
    perform pg_advisory_xact_lock(hashtextextended('mila-date:' || v_member::text, 0));
  end loop;
  v_date := public.lock_my_date(v_date_id, v_uid);
  select * into v_intro from public.introductions i where i.id = v_date.intro_id;
  v_other := case when v_intro.a_id = v_uid then v_intro.b_id else v_intro.a_id end;

  -- A repeat of what already happened gets the same answer.
  if v_date.slot_id = v_slot_id and v_date.status in ('booked', 'pending_payment') then
    return jsonb_build_object('date', public.date_card(v_date.id, v_uid),
      'needs_payment', v_date.status = 'pending_payment' and v_date.payer_id = v_uid);
  end if;
  if v_date.status <> 'pending_slot' then
    raise exception using errcode = 'P0001', message = 'not_open',
      detail = 'This date isn''t choosing a time.';
  end if;
  if not public.member_can_meet(v_uid) then
    raise exception using errcode = 'P0001', message = 'suspended',
      detail = 'Your dates are on hold. Contact support.';
  end if;
  if not public.member_can_meet(v_other) or public.pair_is_blocked(v_uid, v_other) then
    raise exception using errcode = 'P0001', message = 'not_open',
      detail = 'This date can''t be booked.';
  end if;

  -- A hold that ran out, before the clock got to it.
  if v_date.slot_id is not null and v_date.held_until <= clock_timestamp() then
    if v_date.slot_id = v_slot_id then
      raise exception using errcode = 'P0001', message = 'hold_expired',
        detail = 'That hold ran out. Pick a time again.';
    end if;
    perform public.reopen_booking(v_date.id, now(), v_slot_id);
    select * into v_date from public.dates d where d.id = v_date.id;
    if v_date.status <> 'pending_slot' then
      raise exception using errcode = 'P0001', message = 'not_open',
        detail = 'The time to book this date has passed.';
    end if;
  end if;

  if v_date.slot_id is not null then
    if v_date.slot_id <> v_slot_id then
      raise exception using errcode = 'P0001', message = 'other_slot_held',
        detail = 'Another time is being held. Release it first.';
    end if;
    if v_date.held_by = v_uid then
      return jsonb_build_object('date', public.date_card(v_date.id, v_uid),
        'needs_payment', false);
    end if;
    -- The second person confirms.
    select * into v_slot from public.venue_slots s where s.id = v_slot_id;
    if v_slot.cancelled_at is not null or v_slot.starts_at <= now()
       or not exists (select 1 from public.venues v
                      where v.id = v_slot.venue_id and v.is_active) then
      raise exception using errcode = 'P0001', message = 'slot_taken',
        detail = 'That time is no longer possible.';
    end if;
    v_payer := public.date_payer(v_date.held_by, v_uid);
    if v_payer is not null then
      update public.dates d set status = 'pending_payment', payer_id = v_payer,
        pay_by = least(now() + make_interval(mins =>
          (public.cfg('payment_hold_minutes') #>> '{}')::int), v_slot.starts_at),
        held_until = least(now() + make_interval(mins =>
          (public.cfg('payment_hold_minutes') #>> '{}')::int), v_slot.starts_at)
      where d.id = v_date.id;
      if v_payer <> v_uid then
        perform public.tell_date(v_date.id, v_payer, 'payment_due',
          v_date.id::text || ':' || v_date.offers_round || ':' || v_slot_id::text, true);
      end if;
      return jsonb_build_object('date', public.date_card(v_date.id, v_uid),
        'needs_payment', v_payer = v_uid);
    end if;
    perform public.confirm_booking(v_date.id, v_uid);
    return jsonb_build_object('date', public.date_card(v_date.id, v_uid),
      'needs_payment', false);
  end if;

  -- The first pick.
  if v_date.book_by <= clock_timestamp() then
    raise exception using errcode = 'P0001', message = 'not_open',
      detail = 'The time to book this date has passed.';
  end if;
  if v_slot_id is null or not (v_slot_id = any (v_date.offered_slot_ids)) then
    raise exception using errcode = 'P0001', message = 'not_offered',
      detail = 'Pick one of the times offered.';
  end if;
  select * into v_slot from public.venue_slots s where s.id = v_slot_id;
  if public.has_date_near(v_uid, v_slot.starts_at, v_intro.id)
     or public.has_date_near(v_other, v_slot.starts_at, v_intro.id) then
    raise exception using errcode = 'P0001', message = 'slot_taken',
      detail = 'One of you has another date around then. Pick another time.';
  end if;
  if not public.slot_bookable(v_slot_id, v_intro.id) or not public.slot_take(v_slot_id) then
    raise exception using errcode = 'P0001', message = 'slot_taken',
      detail = 'That time has just gone. Pick another.';
  end if;
  update public.dates d set slot_id = v_slot_id, held_by = v_uid, picked_by = v_uid,
    -- Long enough to answer, and over well before the date itself.
    held_until = least(now() + make_interval(hours =>
      (public.cfg('slot_hold_hours') #>> '{}')::int), v_slot.starts_at - interval '12 hours'),
    no_slots_since = null
  where d.id = v_date.id
  returning * into v_date;
  perform public.tell_date(v_date.id, v_other, 'slot_held',
    v_date.id::text || ':' || v_date.offers_round || ':' || v_slot_id::text,
    v_date.held_until < now() + interval '11 hours');
  return jsonb_build_object('date', public.date_card(v_date.id, v_uid), 'needs_payment', false);
end $$;
