-- A member is not offered times with someone a report or a suspension holds
-- back, nor asked to pick one: every pick would be refused.

-- Whether the two of a date may arrange it now. Neither while a report or a
-- suspension holds one of them back.
create function public.date_can_be_arranged(p_date_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select public.member_can_meet(i.a_id) and public.member_can_meet(i.b_id)
      and not public.pair_is_blocked(i.a_id, i.b_id)
    from public.dates d join public.introductions i on i.id = d.intro_id
    where d.id = p_date_id), false);
$$;

-- As before (0200), asking for nothing that would be refused.
CREATE OR REPLACE FUNCTION public.tell_date(p_date_id uuid, p_user_id uuid, p_kind text, p_dedupe text, p_urgent boolean DEFAULT false, p_channel notif_channel DEFAULT 'push'::notif_channel)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  v_row record;
  v_by timestamptz;
  v_kind text := p_kind;
begin
  -- Nobody is asked to pick a time that can't be booked. One a café takes back
  -- is then simply off.
  if not public.date_can_be_arranged(p_date_id) then
    if p_kind in ('slot_released', 'booking_lapsed', 'slots_ready') then
      return;
    elsif p_kind = 'date_changed' then
      v_kind := 'date_cancelled';
    end if;
  end if;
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
  v_by := case v_kind
    -- Two days after it started, a date is closed as met.
    when 'feedback_due' then v_row.starts_at + interval '48 hours'
    when 'no_show_claim' then (
      select f.answer_by from public.feedback f
      where f.date_id = p_date_id and f.user_id = v_row.other_id)
    else v_row.deadline end;
  perform public.enqueue_notification(p_user_id, v_kind,
    jsonb_build_object('date_id', p_date_id, 'intro_id', v_row.intro_id,
      'name', v_row.first_name,
      'time', case
        -- A cancelled date's text says which one, as it reads today.
        when v_kind = 'date_cancelled'
          then coalesce(public.text_when(v_row.starts_at), 'time not set')
        -- A time that is off is named with its date: a day alone reads as this week.
        when v_kind = 'date_changed' then public.format_day_when(v_row.starts_at)
        when v_kind in ('slot_released', 'booking_lapsed')
          then public.format_day_when(v_row.released_at)
        else public.format_when(v_row.starts_at) end,
      -- Which time fell through, and why. Nothing when it isn't known.
      'why', case v_kind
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

-- As before (0201), with on_hold: nothing can be picked for now.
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
  v_state text;
  v_on_hold boolean;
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
        else 'checking' end, 'can_contest', false)
        -- While the other is asked, until when they have.
        || case when v_mine.no_show_outcome is null and v_mine.answer_by > now()
                then jsonb_build_object('answer_by', v_mine.answer_by) else '{}'::jsonb end;
    elsif v_theirs.showed_up is false
          and v_theirs.no_show_outcome is distinct from 'lifted' then
      -- Said of the viewer. Asked until they answer, whatever a check-in says.
      v_state := case
        when v_theirs.no_show_outcome in ('penalty', 'upheld') then
          -- Having said they were there, they are told it is being looked at.
          case when v_given and exists (
              select 1 from public.reports r
              where r.context_type = 'feedback' and r.context_id = v_date.id
                and r.category = 'no_show' and r.status in ('open', 'in_review'))
            then 'checking' else 'confirmed' end
        when v_given or v_theirs.no_show_outcome = 'disputed' then 'checking'
        else 'asked' end;
      v_missed := jsonb_strip_nulls(jsonb_build_object('by', 'me', 'state', v_state,
        'can_contest', not v_given and v_theirs.no_show_outcome is distinct from 'upheld'
          and now() <= v_slot.starts_at + interval '14 days',
        'answered', v_given,
        'was_there', v_mine.was_there,
        'checked_in', exists (
          select 1 from public.date_checkins c
          where c.date_id = v_date.id and c.user_id = p_viewer
            and c.answer in ('all_good', 'left') and not c.outside_window),
        'answer_by', case when v_state = 'asked' then v_theirs.answer_by end,
        -- The pause on introductions, while it runs.
        'paused_until', case when v_theirs.no_show_outcome in ('penalty', 'upheld') then
          (select p.cooldown_until from public.profiles p
           where p.id = p_viewer and p.cooldown_until > now()) end));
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
  -- Held back by a report or a suspension, theirs or the viewer's own: there
  -- is nothing to pick, confirm or pay for now. Which of them is not said.
  v_on_hold := v_date.status in ('pending_slot', 'pending_payment')
    and not (v_other_ok and public.member_can_meet(p_viewer));
  if v_on_hold then
    v_step := 'no_slots_yet';
  end if;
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
        and not v_live and not v_on_hold and v_date.released_by is distinct from p_viewer),
    'on_hold', case when v_on_hold then true end,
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

-- As before (0200), offering nothing while on hold.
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
      where s.id = any (v_date.offered_slot_ids)
        and public.date_can_be_arranged(p_date_id)), '[]'::jsonb));
end $$;

-- As before (0202).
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
          and d.slot_id is null and d.book_by > now()
          and public.date_can_be_arranged(d.id))
      or coalesce((
        select bool_and(public.notice_is_moot(x.value::uuid))
        from jsonb_array_elements_text(p_payload -> 'notices') x), false)
    when p_kind = 'pick_time' then not exists (
      select 1 from public.dates d join public.introductions i on i.id = d.intro_id
      where p_user_id in (i.a_id, i.b_id) and d.status = 'pending_slot' and d.slot_id is null
        and d.book_by > now() and public.date_can_be_arranged(d.id))
    when p_kind = 'booking_due' and p_payload ? 'date_id' then not exists (
      select 1 from public.dates d
      where d.id::text = p_payload ->> 'date_id' and public.date_can_be_arranged(d.id)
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
