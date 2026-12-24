-- A time that falls through: which one it was is said, on the date, in Updates
-- and by text; every one is texted; a time turned down is not offered again; and
-- a text about a date more than a day off says the date.

---------------------------------------------------------------------------
-- Columns. None is granted to members: functions read them.
---------------------------------------------------------------------------
alter table public.dates
  -- Times one of the two said did not work.
  add column declined_slot_ids uuid[] not null default '{}',
  -- The time let go or run out, until another is held.
  add column released_slot_id uuid references public.venue_slots(id) on delete set null,
  add column released_by uuid references public.profiles(id) on delete set null,
  add column released_how text check (released_how in ('declined', 'took_back', 'lapsed'));

update public.notification_templates
set title = 'That time is off', body = '{why}Pick another to keep your date.'
where kind = 'slot_released' and channel = 'push';
update public.notification_templates
set body = '{why}Open Mila to see new times.'
where kind = 'booking_lapsed' and channel = 'push';

---------------------------------------------------------------------------
-- Offers
---------------------------------------------------------------------------
-- As before (0019), leaving out every time turned down.
CREATE OR REPLACE FUNCTION public.pick_slots(p_intro_id uuid, p_exclude uuid[] DEFAULT '{}'::uuid[])
 RETURNS uuid[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  v_ids uuid[] := array[]::uuid[];
  v_venues uuid[] := array[]::uuid[];
  v_part text;
  v_row record;
  -- A time one of the two turned down is not put to them again.
  v_declined uuid[] := coalesce((select d.declined_slot_ids from public.dates d
                                 where d.intro_id = p_intro_id), '{}');
begin
  foreach v_part in array array['weekend', 'weekday'] loop
    select o.* into v_row from public.open_slots(p_intro_id) o
    where o.part = v_part and o.slot_id <> all (coalesce(p_exclude, '{}') || v_declined || v_ids)
    order by (o.venue_id = any (v_venues)), o.travel, o.starts_at, o.slot_id
    limit 1;
    if found then
      v_ids := v_ids || v_row.slot_id;
      v_venues := v_venues || v_row.venue_id;
    end if;
  end loop;
  while cardinality(v_ids) < 2 loop
    select o.* into v_row from public.open_slots(p_intro_id) o
    where o.slot_id <> all (coalesce(p_exclude, '{}') || v_declined || v_ids)
    order by (o.venue_id = any (v_venues)), o.travel, o.starts_at, o.slot_id
    limit 1;
    exit when not found;
    v_ids := v_ids || v_row.slot_id;
    v_venues := v_venues || v_row.venue_id;
  end loop;
  return v_ids;
end $$;

-- As before (0019), remembering which time was let go.
CREATE OR REPLACE FUNCTION public.reopen_booking(p_date_id uuid, p_now timestamp with time zone DEFAULT now(), p_keep uuid DEFAULT NULL::uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  v_date public.dates;
  v_offers uuid[];
  v_released uuid;
begin
  select * into v_date from public.dates d where d.id = p_date_id for update;
  if v_date.book_by <= p_now then
    perform public.cancel_booking(p_date_id, 'lapsed');
    return 'expired';
  end if;
  v_released := v_date.slot_id;
  if v_released is not null then
    perform public.slot_return(v_released);
  end if;
  update public.dates d set status = 'pending_slot', slot_id = null, held_by = null,
    held_until = null, pay_by = null, payer_id = null, picked_by = null,
    -- Named until another time is held. release_slot says who and how.
    released_slot_id = v_released, released_by = null,
    released_how = case when v_released is not null then 'lapsed' end
  where d.id = p_date_id;

  v_offers := public.pick_slots(v_date.intro_id,
    v_date.offered_slot_ids || coalesce(v_released, '00000000-0000-0000-0000-000000000000'));
  if p_keep = any (v_date.offered_slot_ids) and p_keep is distinct from v_released
     and public.slot_bookable(p_keep, v_date.intro_id) then
    v_offers := (p_keep || v_offers)[1:2];
  end if;
  -- Too few new ones: what was offered before and still works fills the gap.
  if cardinality(v_offers) < 2 then
    v_offers := v_offers || array(
      select o.id from unnest(v_date.offered_slot_ids) as o(id)
      where o.id is distinct from v_released and o.id <> all (v_offers)
        and o.id <> all (v_date.declined_slot_ids)
        and public.slot_bookable(o.id, v_date.intro_id)
      limit 2 - cardinality(v_offers));
  end if;
  update public.dates d set offered_slot_ids = v_offers, offers_round = d.offers_round + 1,
    no_slots_since = case when cardinality(v_offers) = 0 then p_now end
  where d.id = p_date_id;
  return 'reopened';
end $$;

-- As before (0121), remembering a time turned down and who let it go.
CREATE OR REPLACE FUNCTION public.release_slot(date_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  v_uid uuid := public.require_consented_member();
  v_date public.dates := public.lock_my_date(release_slot.date_id, v_uid);
  v_other uuid := public.other_of_date(v_date.id, v_uid);
  v_how text;
begin
  if v_date.status in ('pending_slot', 'pending_payment') and v_date.slot_id is not null then
    -- Far more than anyone arranging a date needs; a repeat with nothing held
    -- isn't counted.
    if not public.consume_rate_limit(v_uid, 'release_slot', 10, 86400) then
      raise exception using errcode = 'P0001', message = 'release_limit',
        detail = 'You''ve let go of too many times today. Try again tomorrow.';
    end if;
    update public.payments p set released_at = now()
    where p.date_id = v_date.id and p.status in ('created', 'authorized', 'failed')
      and p.released_at is null;
    -- Taking back one's own pick is not turning a time down.
    v_how := case when v_date.status = 'pending_slot' and v_date.held_by = v_uid
                  then 'took_back' else 'declined' end;
    if v_how = 'declined' then
      update public.dates d set declined_slot_ids = d.declined_slot_ids || v_date.slot_id
      where d.id = v_date.id;
    end if;
    if public.reopen_booking(v_date.id) = 'reopened' then
      update public.dates d set released_by = v_uid, released_how = v_how
      where d.id = v_date.id;
      perform public.tell_date(v_date.id, v_other, 'slot_released',
        v_date.id::text || ':' || (v_date.offers_round + 1));
    end if;
  elsif v_date.status <> 'pending_slot' then
    raise exception using errcode = 'P0001', message = 'not_open',
      detail = 'There is no held time to release.';
  end if;
  return public.date_card(v_date.id, v_uid);
end $$;

-- As before (0081).
CREATE OR REPLACE FUNCTION public.dates_remember_offers()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $$
begin
  if new.offered_slot_ids is distinct from old.offered_slot_ids then
    new.seen_slot_ids := array(
      select distinct u.x from unnest(old.seen_slot_ids || old.offered_slot_ids) as u(x));
  end if;
  if new.slot_id is not null and new.slot_id is distinct from old.slot_id then
    new.withdrawn_slot_id := null;
    new.released_slot_id := null;
    new.released_by := null;
    new.released_how := null;
  end if;
  return new;
end $$;

---------------------------------------------------------------------------
-- What is said
---------------------------------------------------------------------------
-- "Thursday 31 Dec 7 PM".
create function public.format_day_when(p_at timestamptz) returns text
language sql stable set search_path = '' as $$
  select replace(to_char(p_at at time zone 'Asia/Kolkata', 'FMDay FMDD Mon FMHH12:MI AM'),
    ':00 ', ' ');
$$;

-- As before (0141), with the date on any other day.
CREATE OR REPLACE FUNCTION public.text_when(p_at timestamp with time zone, p_sent timestamp with time zone DEFAULT now())
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $$
  select case (p_at at time zone 'Asia/Kolkata')::date - (p_sent at time zone 'Asia/Kolkata')::date
    when 0 then 'today ' || split_part(public.format_when(p_at), ' ', 2)
      || ' ' || split_part(public.format_when(p_at), ' ', 3)
    when 1 then 'tomorrow ' || split_part(public.format_when(p_at), ' ', 2)
      || ' ' || split_part(public.format_when(p_at), ' ', 3)
    else public.format_day_when(p_at) end;
$$;

-- As before (0143), naming the time that fell through.
CREATE OR REPLACE FUNCTION public.tell_date(p_date_id uuid, p_user_id uuid, p_kind text, p_dedupe text, p_urgent boolean DEFAULT false, p_channel notif_channel DEFAULT 'push'::notif_channel)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  v_row record;
  v_by timestamptz;
begin
  select d.intro_id, o.id as other_id, o.first_name, s.starts_at, v.name as place,
         coalesce(d.pay_by, d.held_until) as deadline,
         r.starts_at as released_at, d.released_how
  into v_row
  from public.dates d
  join public.introductions i on i.id = d.intro_id
  join public.profiles o
    on o.id = case when i.a_id = p_user_id then i.b_id else i.a_id end
  join public.profiles me on me.id = p_user_id
    and me.onboarding_state not in ('banned', 'deleted')
  left join public.venue_slots s on s.id = d.slot_id
  left join public.venues v on v.id = s.venue_id
  left join public.venue_slots r on r.id = d.released_slot_id
  where d.id = p_date_id;
  if not found then
    return;
  end if;
  v_by := case p_kind
    -- Two days after it started, a date is closed as met.
    when 'feedback_due' then v_row.starts_at + interval '48 hours'
    when 'no_show_claim' then (
      select f.answer_by from public.feedback f
      where f.date_id = p_date_id and f.user_id = v_row.other_id)
    else v_row.deadline end;
  perform public.enqueue_notification(p_user_id, p_kind,
    jsonb_build_object('date_id', p_date_id, 'intro_id', v_row.intro_id,
      'name', v_row.first_name,
      'time', case
        -- A cancelled date's text says which one, as it reads today.
        when p_kind = 'date_cancelled'
          then coalesce(public.text_when(v_row.starts_at), 'time not set')
        -- A time that is off is named with its date: a day alone reads as this week.
        when p_kind = 'date_changed' then public.format_day_when(v_row.starts_at)
        when p_kind in ('slot_released', 'booking_lapsed')
          then public.format_day_when(v_row.released_at)
        else public.format_when(v_row.starts_at) end,
      -- Which time fell through, and why. Nothing when it isn't known.
      'why', case p_kind
        when 'slot_released' then v_row.first_name
          || case v_row.released_how when 'took_back' then ' took back ' else ' can''t make ' end
          || public.format_day_when(v_row.released_at) || '. '
        when 'booking_lapsed'
          then 'The hold on ' || public.format_day_when(v_row.released_at) || ' ran out. '
      end,
      'place', left(v_row.place, 30),
      'deadline', public.format_when(v_by),
      'starts_at', v_row.starts_at, 'deadline_at', v_by,
      'dedupe', p_dedupe),
    p_channel, now(), p_urgent);
end $$;

-- As before (0143), with a time turned down said as one.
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
    when p_kind in ('feedback_due', 'no_show_claim') then 'date_answer'
    when p_kind = 'call_missed' then 'call_missed'
    when p_kind in ('profile_changes', 'photo_rejected', 'prompt_rejected',
      'paused_for_inactivity', 'event_spot', 'event_changed', 'picks_open',
      'account_suspended', 'account_restored', 'booking_expired', 'plans_closed',
      'export_ready', 'meet_again', 'no_show_penalty', 'no_show_checking')
      then 'action_needed'
  end;
$$;

-- As before (0141).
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

-- As before (0141), with every time that falls through texted.
CREATE OR REPLACE FUNCTION public.notifications_text_without_push()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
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
  v_latest boolean;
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
  -- still waiting takes the newest deadline, and one about a time that fell
  -- through the newest time. The rest need the same words. Every time turned
  -- down is told: the one before was acted on, or none of this would have happened.
  v_latest := v_kind = 'booking_due' or v_about like 'pick\_again:%';
  update public.notifications n set
    payload = jsonb_set(
      case when v_latest and n.sent_at is null and n.payload ->> 'about' = v_about
           then n.payload || jsonb_strip_nulls(jsonb_build_object(
             'deadline', v_said -> 'deadline', 'time', v_said -> 'time'))
           else n.payload end,
      '{notices}', coalesce(n.payload -> 'notices', '[]'::jsonb) || to_jsonb(new.id)),
    body = case when v_latest and n.sent_at is null
                  and n.payload ->> 'about' = v_about then v_body else n.body end
  where n.id = (
    select x.id from public.notifications x
    where x.user_id = new.user_id and x.channel = 'sms' and x.kind = v_kind
      and (x.payload ->> 'about' = v_about
           or (new.kind = 'slot_held'
               and x.payload ->> 'about' = 'payment_due:' || coalesce(new.payload ->> 'date_id', '')))
      and (v_latest or x.body = v_body)
      and ((x.sent_at is null and x.scheduled_for <= v_at)
        or (v_about <> 'staff' and v_about not like 'pick\_again:%' and x.error is null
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

---------------------------------------------------------------------------
-- What a member sees
---------------------------------------------------------------------------
-- As before (0143), with released {starts_at, venue, how}: the time the other
-- person let go, or that ran out, while another is being chosen.
CREATE OR REPLACE FUNCTION public.date_card(p_date_id uuid, p_viewer uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  v_date public.dates;
  v_intro public.introductions;
  v_other uuid;
  v_slot public.venue_slots;
  v_tz text;
  v_payment public.payments;
  v_live boolean;
  v_other_ok boolean;
  v_step text;
  v_payer text;
  v_chat record;
  v_paid boolean;
  v_can_cancel boolean;
  v_given boolean;
  v_mine public.feedback;
  v_theirs public.feedback;
  v_missed jsonb;
begin
  select * into v_date from public.dates d where d.id = p_date_id;
  select * into v_intro from public.introductions i where i.id = v_date.intro_id;
  v_other := case when v_intro.a_id = p_viewer then v_intro.b_id else v_intro.a_id end;
  select c.timezone into v_tz from public.cities c where c.code = v_intro.city_code;
  if v_date.slot_id is not null then
    select * into v_slot from public.venue_slots s where s.id = v_date.slot_id;
  end if;
  v_live := v_date.slot_id is not null and (v_date.status = 'pending_payment'
    or (v_date.status = 'pending_slot' and v_date.held_until > now()));
  v_live := coalesce(v_live, false);
  v_other_ok := public.member_can_meet(v_other)
    and not public.pair_is_blocked(p_viewer, v_other);
  v_given := exists (select 1 from public.feedback f
                     where f.date_id = v_date.id and f.user_id = p_viewer);

  if v_date.status in ('booked', 'completed')
     and v_slot.starts_at + interval '3 hours' <= now() then
    select * into v_mine from public.feedback f
    where f.date_id = v_date.id and f.user_id = p_viewer;
    select * into v_theirs from public.feedback f
    where f.date_id = v_date.id and f.user_id = v_other;
    if v_mine.showed_up is false then
      v_missed := jsonb_build_object('by', 'them', 'state', case
        when v_mine.no_show_outcome in ('penalty', 'upheld') then 'confirmed'
        when v_mine.no_show_outcome = 'lifted' then 'closed'
        else 'checking' end, 'can_contest', false);
    elsif v_theirs.showed_up is false
          and v_theirs.no_show_outcome in ('penalty', 'upheld') then
      -- Having said they were there, they are told it is being looked at.
      v_missed := jsonb_build_object('by', 'me', 'state',
        case when v_given and exists (
            select 1 from public.reports r
            where r.context_type = 'feedback' and r.context_id = v_date.id
              and r.category = 'no_show' and r.status in ('open', 'in_review'))
          then 'checking' else 'confirmed' end,
        'can_contest', not v_given and now() <= v_slot.starts_at + interval '14 days');
    elsif v_theirs.showed_up is false and (v_theirs.no_show_outcome is null
          or v_theirs.no_show_outcome = 'disputed') then
      -- Asked until they answer; then being looked at.
      v_missed := case when v_given or v_theirs.no_show_outcome = 'disputed' then
        jsonb_build_object('by', 'me', 'state', 'checking', 'can_contest', false)
      else
        jsonb_build_object('by', 'me', 'state', 'asked', 'can_contest',
          now() <= v_slot.starts_at + interval '14 days', 'answer_by', v_theirs.answer_by)
      end;
    end if;
  end if;

  v_step := case v_date.status
    when 'pending_payment' then
      case when v_date.payer_id = p_viewer then 'pay' else 'wait_for_payment' end
    when 'booked' then case
      when v_slot.starts_at + interval '3 hours' <= now() then
        case when v_given then 'completed' else 'feedback_due' end
      when (v_slot.starts_at at time zone v_tz)::date = (now() at time zone v_tz)::date
        or v_slot.starts_at - interval '3 hours' <= now() then 'today'
      else 'booked' end
    when 'pending_slot' then case
      when v_live then
        case when v_date.held_by = p_viewer then 'wait_for_other' else 'confirm_slot' end
      when v_other_ok and v_date.book_by > now() and exists (
          select 1 from unnest(v_date.offered_slot_ids) as o(id)
          where public.slot_bookable(o.id, v_intro.id)) then 'choose_slot'
      else 'no_slots_yet' end
    else v_date.status::text
  end;
  -- While only asked, nothing is marked: they are asked how it went.
  if v_missed ->> 'state' = 'asked' then
    v_step := 'feedback_due';
  elsif v_missed is not null then
    v_step := 'no_show';
  end if;

  v_payer := case
    when v_date.payer_id is not null then
      case when v_date.payer_id = p_viewer then 'me' else 'other' end
    when v_date.status not in ('pending_slot', 'pending_payment') or not public.payments_on()
      then 'nobody'
    when public.owes_date_pass(p_viewer) and public.owes_date_pass(v_other) then
      case when not v_live then 'first_to_pick'
           when v_date.picked_by = p_viewer then 'me' else 'other' end
    when public.owes_date_pass(p_viewer) then 'me'
    when public.owes_date_pass(v_other) then 'other'
    else 'nobody'
  end;

  -- Only ever the viewer's own payment: the open one while they are being asked
  -- to pay, otherwise money that was actually received.
  select * into v_payment from public.payments p
  where p.date_id = v_date.id and p.user_id = p_viewer and p.purpose = 'date_pass'
    and case when v_date.status = 'pending_payment' then p.status in ('created', 'authorized')
             else p.status in ('captured', 'refunded', 'partially_refunded') end
  order by (p.status = 'captured') desc, p.created_at desc, p.id desc limit 1;

  v_paid := exists (select 1 from public.payments p
                    where p.date_id = v_date.id and p.user_id = p_viewer
                      and p.purpose = 'date_pass' and p.status = 'captured');
  v_can_cancel := v_date.status in ('pending_slot', 'pending_payment', 'booked')
    and (v_slot.id is null or v_slot.starts_at > now());

  select * into v_chat from public.date_chat_state(v_date.id, p_viewer);

  return jsonb_build_object(
    'date_id', v_date.id,
    'intro_id', v_date.intro_id,
    'other', public.member_card(v_other,
      not public.pair_is_blocked(p_viewer, v_other) and exists (
        select 1 from public.profiles p where p.id = v_other and p.deleted_at is null
          and p.onboarding_state not in ('banned', 'deleted'))),
    'status', v_date.status,
    'step', v_step,
    'slot', case when v_slot.id is not null
      and (v_live or v_date.status not in ('pending_slot', 'pending_payment')) then
      public.slot_json(v_slot.id, p_viewer, v_slot.cancelled_at is null,
                       case when v_other_ok then v_other end) end,
    'held_by_me', case when v_live then coalesce(v_date.held_by = p_viewer, false) end,
    'held_until', case when v_live then
      case when v_date.status = 'pending_payment' then v_date.pay_by else v_date.held_until end end,
    'book_by', case when v_date.status = 'pending_slot' then v_date.book_by end,
    'payer', v_payer,
    'payment', case
      when v_payment.id is not null then jsonb_build_object(
        'payment_id', v_payment.id, 'amount_paise', v_payment.amount_paise, 'currency', 'INR',
        'status', v_payment.status, 'receipt_number', v_payment.invoice_number,
        'refund', public.refund_json(v_payment.id))
      when v_date.status = 'pending_payment' and v_date.payer_id = p_viewer then
        jsonb_build_object('payment_id', null,
          'amount_paise', (public.cfg('date_pass_price_paise') #>> '{}')::int,
          'currency', 'INR', 'status', null, 'receipt_number', null, 'refund', null)
    end,
    'conversation_id', v_chat.conversation_id,
    'chat_open', v_chat.chat_open,
    'unread', v_chat.unread,
    'cancelled_by', case when v_date.status = 'cancelled' then case
      when v_date.cancel_kind = 'venue' then 'venue'
      when v_date.cancel_kind = 'lapsed' then 'lapsed'
      when v_date.cancelled_by = p_viewer then 'me'
      when v_date.cancel_kind = 'member' then 'other'
      when v_date.cancel_kind = 'account' then
        case when v_date.account_closed_by = p_viewer then 'my_account' else 'unknown' end
      -- A block or report (staff give a reason): neither is blamed, and Mila
      -- did not decide it.
      when v_date.cancel_kind = 'safety' and v_date.cancel_reason is null then
        case when v_date.slot_id is null then 'closed' else 'unknown' end
      else 'mila' end end,
    'withdrawn', (
      select jsonb_build_object('starts_at', w.starts_at, 'venue', vv.name)
      from public.venue_slots w join public.venues vv on vv.id = w.venue_id
      where w.id = v_date.withdrawn_slot_id and v_date.status = 'pending_slot'
        and not v_live),
    'released', (
      select jsonb_build_object('starts_at', w.starts_at, 'venue', vv.name,
                                'how', v_date.released_how)
      from public.venue_slots w join public.venues vv on vv.id = w.venue_id
      where w.id = v_date.released_slot_id and v_date.status = 'pending_slot'
        and not v_live and v_date.released_by is distinct from p_viewer),
    'missed', v_missed,
    'meet_again', case when v_date.meet_again_both then true end,
    'cancel_policy', jsonb_build_object(
      'can_cancel', v_can_cancel,
      'refund_if_i_cancel_now',
        case when v_can_cancel then public.refund_due(v_date.id, p_viewer)
             else 'not_applicable' end,
      'free_until', case when v_can_cancel and v_paid and v_slot.id is not null
                         then v_slot.starts_at - interval '6 hours' end),
    'checkin', (
      select jsonb_build_object('due_at', c.due_at, 'answered_at', c.answered_at,
                                'answer', c.answer)
      from public.date_checkins c where c.date_id = v_date.id and c.user_id = p_viewer
      order by (c.outside_window and c.resolved_at is null and not coalesce(
                  now() between v_slot.starts_at - interval '1 hour'
                    and v_slot.starts_at + interval '12 hours', false)) desc,
               c.outside_window
      limit 1),
    'feedback_given', v_given,
    'created_at', v_date.created_at);
end $$;

-- As before (0143), saying when a time is lost to another date of one's own.
CREATE OR REPLACE FUNCTION public.date_options(p_date_id uuid, p_viewer uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  v_date public.dates;
  v_live boolean;
  v_other uuid;
begin
  select * into v_date from public.dates d where d.id = p_date_id;
  v_live := coalesce(v_date.slot_id is not null and (v_date.status = 'pending_payment'
    or v_date.held_until > now()), false);
  v_other := public.other_of_date(p_date_id, p_viewer);
  if not public.member_can_meet(v_other) or public.pair_is_blocked(p_viewer, v_other) then
    v_other := null;
  end if;
  return jsonb_build_object(
    'date', public.date_card(p_date_id, p_viewer),
    -- Twice in all; the app says so before the last one.
    'new_times_left', greatest(2 - v_date.times_requested, 0),
    'options', coalesce((
      select jsonb_agg(public.slot_json(s.id, p_viewer, case
          when v_live then s.id = v_date.slot_id
          else v_date.book_by > now() and public.slot_bookable(s.id, v_date.intro_id) end,
          v_other)
          -- A time lost to the viewer's own other date is not the café's doing.
          -- Whether the other person has one is not said.
          || case when not v_live and public.has_date_near(p_viewer, s.starts_at, v_date.intro_id)
                  then jsonb_build_object('busy', true) else '{}'::jsonb end
        order by s.starts_at, s.id)
      from public.venue_slots s
      where s.id = any (v_date.offered_slot_ids)), '[]'::jsonb));
end $$;
