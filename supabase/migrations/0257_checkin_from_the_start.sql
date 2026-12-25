-- Three things a tester met.
-- "I'm okay" tapped before the date stood as the check-in of the date itself, so
-- no reminder or missed check-in followed, and a friend read "all good" before it
-- began: it now opens when the date starts. Asking for help is open as before.
-- A date card went on saying "you both want to meet again" after the other had
-- left. And two ways of writing a contact detail got past the filter.

create or replace function public.checkin(date_id uuid, answer text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_member();
  v_answer text := checkin.answer;
  v_date record;
  v_row public.date_checkins;
  v_in_window boolean;
  v_help_open boolean;
begin
  select d.id, d.status, s.starts_at into v_date
  from public.dates d
  join public.introductions i on i.id = d.intro_id
  left join public.venue_slots s on s.id = d.slot_id
  where d.id = checkin.date_id and v_uid in (i.a_id, i.b_id);
  if not found then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such date.';
  end if;
  if v_answer is null or v_answer not in ('all_good', 'left', 'need_help') then
    raise exception using errcode = 'P0001', message = 'invalid_answer',
      detail = 'Choose one of the answers.';
  end if;
  v_in_window := coalesce(now() between v_date.starts_at
                              and v_date.starts_at + interval '12 hours', false);
  v_help_open := exists (select 1 from public.date_checkins c
                         where c.date_id = v_date.id and c.user_id = v_uid
                           and c.reason = 'need_help' and c.resolved_at is null);
  -- Help can be asked for at any time once there is a time and a place, also
  -- for a day or so after the date was called off.
  if v_date.starts_at is null
     or not (case
       when v_answer = 'need_help' then v_date.status in ('booked', 'completed')
         or (v_date.status = 'cancelled' and now() <= v_date.starts_at + interval '12 hours')
       when v_answer = 'all_good' and v_help_open then true
       else v_in_window and v_date.status in ('booked', 'completed') end) then
    raise exception using errcode = 'P0001', message = 'not_today',
      detail = 'Check-in opens when your date starts. If you''re in danger, call 112.';
  end if;

  insert into public.date_checkins (date_id, user_id, due_at, outside_window)
  values (v_date.id, v_uid, v_date.starts_at + interval '45 minutes', not v_in_window)
  on conflict (date_id, user_id, outside_window) do nothing;
  select * into v_row from public.date_checkins c
  where c.date_id = v_date.id and c.user_id = v_uid and c.outside_window = not v_in_window
  for update;

  update public.date_checkins c set answer = v_answer, answered_at = now()
  where c.id = v_row.id;

  if v_answer = 'need_help' then
    if v_row.reason is distinct from 'need_help' or v_row.resolved_at is not null then
      update public.date_checkins c set reason = 'need_help', priority = 'p0',
        escalated_at = now(), respond_by = public.report_deadline('p0', now()),
        resolved_at = null, resolved_by = null, outcome = null, resolution_note = null
      where c.id = v_row.id;
      -- Its own key: an acknowledged "missed" alert must not silence this.
      perform public.resolve_alert('help:' || v_row.id);
      perform public.raise_alert('checkin_help', 'p0', 'help:' || v_row.id,
        'A member asked for help on a date. Call them now: open the safety queue.',
        jsonb_build_object('checkin_id', v_row.id));
    end if;
  elsif v_row.escalated_at is not null and v_row.resolved_at is null
        and v_row.reason <> 'need_help' then
    -- A missed check-in answered late. Someone who asked for help stays open
    -- until a person has spoken to them: a tap must not cancel that.
    update public.date_checkins c set resolved_at = now() where c.id = v_row.id;
    perform public.resolve_alert('checkin:' || v_row.id);
  end if;

  return jsonb_build_object(
    'checkin', (select jsonb_build_object('due_at', c.due_at, 'answered_at', c.answered_at,
                  'answer', c.answer)
                from public.date_checkins c where c.id = v_row.id),
    'emergency_number', public.cfg('emergency_number'));
end $$;

create or replace function public.date_card(p_date_id uuid, p_viewer uuid)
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
          and now() <= greatest(v_slot.starts_at + interval '14 days', v_theirs.answer_by),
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
    -- Not said of someone this member can no longer see.
    'meet_again', case when v_date.meet_again_both and not public.pair_is_blocked(p_viewer, v_other)
      and exists (select 1 from public.profiles p where p.id = v_other and p.deleted_at is null
                  and p.onboarding_state not in ('banned', 'deleted')) then true end,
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

create or replace function public.contact_detail_in(p_text text) returns text
language plpgsql immutable set search_path = '' as $$
declare
  v_text text := coalesce(p_text, '');
  v_numbers text;
  v_found text;
  v_match text[];
  -- An app's name alone is fine. It counts when it is offered as a way to
  -- reach someone, or comes with a handle.
  v_app constant text := '(?:instagram|insta|snapchat|telegram|whats ?app|linkedin)';
begin
  -- E-mail addresses and UPI ids, then links that say they are links.
  v_found := coalesce(
    (regexp_match(v_text, '[a-z0-9._%+-]+@[a-z0-9.-]+', 'i'))[1],
    (regexp_match(v_text, '(?:https?://|www\.)\S*', 'i'))[1]);
  if v_found is not null then
    return left(v_found, 60);
  end if;

  -- Web addresses without either. A full stop with no space after it is not one:
  -- "gate.In case" and "time.Me and my team" start a new sentence, so an ending
  -- other than .com counts only when it is written all in one case. "B.Com" is a
  -- degree; t.me, x.com and g.co are the one-letter names that are addresses.
  for v_match in
    select regexp_matches(v_text,
      '(\m(?:[a-z0-9-]+\.)*(?:[a-z0-9-]{2,}|t(?=\.me)|x(?=\.com)|g(?=\.co))'
      '\.(com|in|me|io|net|org|co|app|gg|ly)\M(?:/\S*)?)', 'gi')
  loop
    if (lower(v_match[2]) = 'com' or v_match[2] in (lower(v_match[2]), upper(v_match[2])))
       and regexp_replace(v_match[1], '\.[A-Za-z]+(/.*)?$', '') ~* '[a-z]' then
      return left(v_match[1], 60);
    end if;
  end loop;

  -- Handles. "@7pm" is a time.
  for v_match in
    select regexp_matches(v_text, '(?:^|[\s(\[])(@[a-z0-9_.]{3,})', 'gi')
  loop
    if v_match[1] ~* '[a-z_]'
       and v_match[1] !~* '^@\d{1,2}([.:]\d\d)?[ap]\.?m\.?$' then
      return left(v_match[1], 60);
    end if;
  end loop;

  v_found := coalesce(
    -- "find me on insta", "I'm on Telegram"
    (regexp_match(v_text,
      '\m(?:me|us|i''?m|am|there|handle|id)\s+(?:on|via|at)\s+(?:the\s+)?(?:'
      || v_app || '|snap)\M', 'i'))[1],
    -- "my insta", "our WhatsApp"
    (regexp_match(v_text, '\m(?:my|our)\s+(?:' || v_app || '|snap)\M', 'i'))[1],
    -- "add me on snap", "DM on Instagram"
    (regexp_match(v_text,
      '\m(?:add|dm|pm|ping|msg|message|text|follow|find|reach|contact|check out)\s+'
      '(?:(?:me|us)\s+)?(?:(?:on|via|at)\s+)?(?:' || v_app || '|snap)\M', 'i'))[1],
    -- "WhatsApp me", "Telegram id"
    (regexp_match(v_text,
      '\m' || v_app || '\s+(?:me|us|id|handle|username)\M', 'i'))[1],
    -- "insta: asharao", "IG = asha"
    (regexp_match(v_text, '\m(?:' || v_app || '|ig)\s*[:=]\s*\S+', 'i'))[1],
    -- "insta asha_runs", "ig - asha.rao"
    (regexp_match(v_text,
      '\m(?:' || v_app || '|ig)\s*(?:[-–]\s*)?(?=[a-z0-9_.]*[a-z])'
      '(?:[a-z0-9]*_[a-z0-9_.]*|[a-z0-9]{2,}\.[a-z0-9_.]*)[a-z0-9]', 'i'))[1]);
  -- "priya_nair on insta": a name no one writes by chance, then the app.
  v_found := coalesce(v_found, (regexp_match(v_text,
    '\m(?=[a-z]+(?:[_0-9]|\.[a-z]))[a-z][a-z0-9._]{2,29}\s+on\s+(?:' || v_app || '|ig|snap)\M',
    'i'))[1]);
  -- A number spelled out, eight words or more.
  v_found := coalesce(v_found, (regexp_match(v_text,
    '\m(?:(?:zero|oh|one|two|three|four|five|six|seven|eight|nine|double|triple)[\s,.-]+){7,}'
    '(?:zero|oh|one|two|three|four|five|six|seven|eight|nine)\M', 'i'))[1]);
  if v_found is not null then
    return left(v_found, 60);
  end if;

  -- Phone numbers: eight or more digits, allowing spaces, dots, dashes and
  -- brackets between them. Dates, time ranges, year ranges and short price
  -- ranges are taken out first.
  v_numbers := regexp_replace(v_text,
    '\m(0?[1-9]|[12]\d|3[01])[./-](0?[1-9]|1[0-2])[./-](19|20)\d\d\M', 'x', 'g');
  v_numbers := regexp_replace(v_numbers,
    '\m(19|20)\d\d[./-](0?[1-9]|1[0-2])[./-](0?[1-9]|[12]\d|3[01])\M', 'x', 'g');
  v_numbers := regexp_replace(v_numbers,
    '\m([01]?\d|2[0-3])[.:][0-5]\d(\s*[ap]\.?m\.?)?\s*(-|–|—|to)\s*([01]?\d|2[0-3])[.:][0-5]\d(?!\d)',
    'x', 'gi');
  v_numbers := regexp_replace(v_numbers, '\m(19|20)\d\d\s*[-–—]\s*(19|20)\d\d\M', 'x', 'g');
  v_numbers := regexp_replace(v_numbers,
    '(₹|\mrs\.?|\minr)\s*\d{2,4}\s*(-|–|—|to)\s*(₹|rs\.?)?\s*\d{2,4}\M', 'x', 'gi');
  v_found := (regexp_match(v_numbers, '(?:\d[\s().-]*){8,}'))[1];
  return left(btrim(v_found, E' \t\r\n().-'), 60);
end $$;
