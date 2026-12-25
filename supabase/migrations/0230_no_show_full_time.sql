-- "They didn't come": the one it is said of has the whole time they are told
-- they have to answer, also where that ends after the two weeks in which a date
-- can be talked about.

---------------------------------------------------------------------------
-- The time to answer
---------------------------------------------------------------------------

-- As before (0201): a claim made late in the two weeks can still be answered for
-- as long as was said.
create or replace function public.answer_no_show(date_id uuid, was_there boolean, note text default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_member();
  v_there boolean := answer_no_show.was_there;
  v_note text := nullif(btrim(coalesce(answer_no_show.note, '')), '');
  v_date public.dates := public.lock_my_date(answer_no_show.date_id, v_uid);
  v_other uuid := public.other_of_date(v_date.id, v_uid);
  v_claim public.feedback;
  v_start timestamptz;
  v_report uuid;
begin
  select s.starts_at into v_start from public.venue_slots s where s.id = v_date.slot_id;
  select * into v_claim from public.feedback f
  where f.date_id = v_date.id and f.user_id = v_other and f.showed_up is false for update;
  if v_there is null then
    raise exception using errcode = 'P0001', message = 'incomplete',
      detail = 'Say whether you were there.';
  elsif v_claim.user_id is null then
    raise exception using errcode = 'P0001', message = 'not_asked',
      detail = 'Nobody has said you didn''t make this date.';
  elsif exists (select 1 from public.feedback f
                where f.date_id = v_date.id and f.user_id = v_uid) then
    raise exception using errcode = 'P0001', message = 'already_submitted',
      detail = 'You''ve already told us about this date.';
  elsif v_claim.no_show_outcome in ('upheld', 'lifted') then
    raise exception using errcode = 'P0001', message = 'already_decided',
      detail = 'This has been decided. To question it, write to us under Help.';
  -- Two weeks, or the time they were told they had where that ends later.
  elsif now() > greatest(v_start + interval '14 days', v_claim.answer_by) then
    raise exception using errcode = 'P0001', message = 'too_late',
      detail = 'The time to answer this has passed. You can still write to us under Help.';
  elsif char_length(v_note) > 500 then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = 'Keep it under 500 characters.';
  end if;

  insert into public.feedback (date_id, user_id, was_there, comment)
  values (v_date.id, v_uid, v_there, v_note);

  if v_there then
    if v_claim.no_show_outcome = 'penalty' then
      perform public.file_report(v_uid, v_other, 'feedback', v_date.id, 'no_show',
        'Says they were there, after a no-show penalty was applied to them.', 'p2', false);
    elsif v_claim.no_show_outcome is null then
      -- Two accounts that disagree: staff look, and nothing is applied.
      perform public.apply_no_show(v_date.id, v_other);
    end if;
  elsif v_claim.no_show_outcome is distinct from 'penalty' then
    -- They agree, so there is nothing left for staff to decide.
    if v_claim.no_show_outcome = 'disputed' then
      update public.feedback f set no_show_outcome = null
      where f.date_id = v_date.id and f.user_id = v_other;
      for v_report in
        update public.reports r set status = 'actioned',
          resolution = 'no_show uphold: they said they couldn''t make it', resolved_at = now()
        where r.context_type = 'feedback' and r.context_id = v_date.id
          and r.category = 'no_show' and r.status in ('open', 'in_review')
        returning r.id
      loop
        perform public.resolve_alert('report:' || v_report);
      end loop;
    end if;
    perform public.apply_no_show(v_date.id, v_other);
  end if;
  return public.date_card(v_date.id, v_uid);
end $$;

-- As before (0201), likewise.
create or replace function public.submit_feedback(date_id uuid, other_showed_up boolean, meet_again text DEFAULT NULL::text, matched_profile text DEFAULT NULL::text, felt_safe boolean DEFAULT NULL::boolean, comment text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_member();
  v_showed boolean := submit_feedback.other_showed_up;
  v_meet text := submit_feedback.meet_again;
  v_matched text := submit_feedback.matched_profile;
  v_safe boolean := submit_feedback.felt_safe;
  v_comment text := nullif(btrim(coalesce(submit_feedback.comment, '')), '');
  v_date public.dates;
  v_intro public.introductions;
  v_other uuid;
  v_start timestamptz;
  v_theirs public.feedback;
  v_both boolean;
  v_since timestamptz;
begin
  v_date := public.lock_my_date(submit_feedback.date_id, v_uid);
  select * into v_intro from public.introductions i where i.id = v_date.intro_id;
  v_other := case when v_intro.a_id = v_uid then v_intro.b_id else v_intro.a_id end;
  select s.starts_at into v_start from public.venue_slots s where s.id = v_date.slot_id;
  if v_date.status = 'cancelled' then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such date.';
  elsif exists (select 1 from public.feedback f
                where f.date_id = v_date.id and f.user_id = v_uid) then
    raise exception using errcode = 'P0001', message = 'already_submitted',
      detail = 'You''ve already told us about this date.';
  elsif v_date.status not in ('booked', 'completed') or v_start is null
        or now() < v_start + interval '3 hours' then
    raise exception using errcode = 'P0001', message = 'too_early',
      detail = 'You can tell us about it after your date.';
  -- Someone said not to have come also has the time they were told they had.
  elsif now() > greatest(v_start + interval '14 days', (
      select f.answer_by from public.feedback f
      where f.date_id = v_date.id and f.user_id = v_other and not f.showed_up)) then
    raise exception using errcode = 'P0001', message = 'too_late',
      detail = 'Feedback closes two weeks after a date. You can still report someone.';
  elsif char_length(v_comment) > 500 then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = 'Keep it under 500 characters.';
  elsif v_showed is null
        or (v_showed and (v_meet is null or v_matched is null or v_safe is null)) then
    raise exception using errcode = 'P0001', message = 'incomplete',
      detail = 'Answer all the questions.';
  elsif (v_meet is not null and v_meet not in ('yes', 'not_sure', 'no'))
        or (v_matched is not null and v_matched not in ('yes', 'mostly', 'no')) then
    raise exception using errcode = 'P0001', message = 'incomplete',
      detail = 'Choose one of the answers.';
  end if;
  if not v_showed then
    v_meet := null;
    v_matched := null;
  end if;

  insert into public.feedback
    (date_id, user_id, showed_up, meet_again, matched_profile, felt_safe, comment)
  values (v_date.id, v_uid, v_showed, v_meet, v_matched, v_safe, v_comment);
  update public.dates d set
    a_showed = case when v_other = v_intro.a_id then v_showed else d.a_showed end,
    b_showed = case when v_other = v_intro.b_id then v_showed else d.b_showed end
  where d.id = v_date.id;

  select * into v_theirs from public.feedback f
  where f.date_id = v_date.id and f.user_id = v_other;
  v_both := v_meet = 'yes' and v_theirs.meet_again = 'yes';
  if v_both then
    update public.dates d set meet_again_both = true where d.id = v_date.id;
    -- Whoever answered first hears it too; this one sees it now.
    perform public.tell_date(v_date.id, v_other, 'meet_again', v_date.id::text);
  end if;

  if v_safe is false then
    insert into public.blocks (blocker_id, blocked_id) values (v_uid, v_other)
    on conflict do nothing;
    perform public.file_report(v_uid, v_other, 'feedback', v_date.id, 'safety', v_comment, 'p1');
    perform public.end_contact(v_uid, v_other);
  end if;

  -- Two people who met them say the photos are not them.
  if v_matched = 'no' then
    select coalesce(max(m.decided_at), '-infinity') into v_since from public.moderation_queue m
    where m.item_type = 'profile' and m.user_id = v_other and m.reason = 'did_not_match_photos'
      and m.status <> 'pending';
    if (select count(distinct f.user_id) from public.feedback f
        join public.dates d on d.id = f.date_id
        join public.introductions i on i.id = d.intro_id
        where f.matched_profile = 'no' and f.created_at > v_since
          and v_other in (i.a_id, i.b_id) and f.user_id <> v_other) >= 2 then
      perform public.queue_for_review('profile', v_other, v_other, 'did_not_match_photos');
    end if;
  end if;

  -- Two accounts that disagree go to staff at once; a claim nobody has answered
  -- waits (finish_dates), also when their check-in says they were there. Someone contesting a penalty already applied goes to
  -- staff too.
  if not v_showed and exists (select 1 from public.feedback f
                              where f.date_id = v_date.id and f.user_id = v_other) then
    perform public.apply_no_show(v_date.id, v_uid);
  end if;
  if v_theirs.showed_up is false and v_theirs.no_show_outcome is null then
    perform public.apply_no_show(v_date.id, v_other);
  end if;
  if v_theirs.no_show_outcome = 'penalty' then
    perform public.file_report(v_uid, v_other, 'feedback', v_date.id, 'no_show',
      'Says they were there, after a no-show penalty was applied to them.', 'p2', false);
  end if;

  return jsonb_build_object('both_yes', case when v_both then true end);
end $$;

-- As before (0204), likewise.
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
