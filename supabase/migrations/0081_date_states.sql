-- What a member is told about a date that did not go to plan.
--
-- * New times are never ones already shown.
-- * A café that can't host a time: the date says which time is off.
-- * A date the other person missed, or that the member is marked as missing,
--   is not shown as met.
-- * A date closed by deleting an account, or by a block before any time was
--   agreed, is not blamed on Mila.
-- * "Add what happened" adds to the report feedback already made.
-- * Help asked for by mistake can be taken back, and a friend following the
--   date hears what the team found.

---------------------------------------------------------------------------
-- Columns. None is granted to members: functions read them.
---------------------------------------------------------------------------
alter table public.dates
  -- Every time ever offered for this date.
  add column seen_slot_ids uuid[] not null default '{}',
  -- The time a café took back, until another is picked.
  add column withdrawn_slot_id uuid references public.venue_slots(id) on delete set null,
  -- Who closed their account, for a date that went with it.
  add column account_closed_by uuid references public.profiles(id) on delete set null;

create function public.dates_remember_offers() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.offered_slot_ids is distinct from old.offered_slot_ids then
    new.seen_slot_ids := array(
      select distinct u.x from unnest(old.seen_slot_ids || old.offered_slot_ids) as u(x));
  end if;
  if new.slot_id is not null and new.slot_id is distinct from old.slot_id then
    new.withdrawn_slot_id := null;
  end if;
  return new;
end $$;
create trigger dates_remember_offers before update of offered_slot_ids, slot_id
  on public.dates for each row execute function public.dates_remember_offers();

-- As before (0033), leaving out every time already shown, not only the last pair.
create or replace function public.request_new_times(date_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_consented_member();
  v_date public.dates := public.lock_my_date(request_new_times.date_id, v_uid);
  v_other uuid := public.other_of_date(v_date.id, v_uid);
  v_new uuid[];
begin
  if v_date.status <> 'pending_slot' or v_date.book_by <= clock_timestamp() then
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
  if v_date.slot_id is not null then
    if v_date.held_until > clock_timestamp() then
      raise exception using errcode = 'P0001', message = 'other_slot_held',
        detail = 'A time is being held. Release it first.';
    end if;
    perform public.reopen_booking(v_date.id);
    select * into v_date from public.dates d where d.id = v_date.id;
  end if;
  if v_date.times_requested >= 2 then
    raise exception using errcode = 'P0001', message = 'no_more_offers',
      detail = 'You''ve seen all the times we can offer. Pick one of these.';
  end if;
  v_new := public.pick_slots(v_date.intro_id,
    v_date.seen_slot_ids || v_date.offered_slot_ids);
  if cardinality(v_new) = 0 then
    raise exception using errcode = 'P0001', message = 'no_more_offers',
      detail = 'There are no other times right now.';
  end if;
  update public.payments p set released_at = now()
  where p.date_id = v_date.id and p.status in ('created', 'authorized', 'failed')
    and p.released_at is null;
  update public.dates d set offered_slot_ids = v_new, offers_round = d.offers_round + 1,
    -- Drawing the first times a date ever had does not count against them.
    times_requested = d.times_requested
      + case when cardinality(d.offered_slot_ids) > 0 then 1 else 0 end,
    no_slots_since = null
  where d.id = v_date.id;
  return public.date_options(v_date.id, v_uid);
end $$;

-- A café that can't host a time takes a booked date off it (0049): say which.
update public.notification_templates
set body = 'Mila: your date on {time} is off. Open Mila to pick a new time.'
where kind = 'date_changed' and channel = 'sms';
update public.notification_templates
set title = 'Your date on {time} is off',
  body = 'That time can''t go ahead. Open Mila to pick another.'
where kind = 'date_changed' and channel = 'push';

-- As before (0049); the members are told which time is off, and the date keeps
-- it until another is picked.
create or replace function public.withdraw_slot(p_slot_id uuid) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_slot public.venue_slots;
  v_row record;
  v_date public.dates;
  v_offers uuid[];
  v_member uuid;
  v_moved int := 0;
begin
  select * into v_slot from public.venue_slots s where s.id = p_slot_id;
  -- Introductions and dates before the slot, the order everything else uses.
  perform 1 from public.introductions i
  where i.id in (select d.intro_id from public.dates d where d.slot_id = v_slot.id)
  order by i.id for update;
  perform 1 from public.dates d where d.slot_id = v_slot.id order by d.id for update;
  update public.venue_slots s set cancelled_at = coalesce(s.cancelled_at, now())
  where s.id = v_slot.id;

  for v_row in
    select d.id from public.dates d
    where d.slot_id = v_slot.id and d.status in ('pending_slot', 'pending_payment', 'booked')
    order by d.id
  loop
    select * into v_date from public.dates d where d.id = v_row.id for update;
    perform public.start_refunds(v_date.id, null, 'venue_cancelled');
    perform public.slot_return(v_slot.id);
    -- While the date still has the time, so the notice can name it.
    for v_member in select public.date_members(v_date.id) loop
      perform public.tell_date(v_date.id, v_member, 'date_changed',
        v_date.id::text || ':' || v_slot.id::text,
        v_slot.starts_at < now() + interval '24 hours');
    end loop;
    update public.dates d set status = 'pending_slot', slot_id = null, held_by = null,
      held_until = null, pay_by = null, payer_id = null, picked_by = null, confirmed_at = null,
      withdrawn_slot_id = v_slot.id,
      book_by = now() + make_interval(hours =>
        (public.cfg('booking_window_hours') #>> '{}')::int)
    where d.id = v_date.id;
    v_offers := public.pick_slots(v_date.intro_id, array[v_slot.id]);
    update public.dates d set offered_slot_ids = v_offers, offers_round = d.offers_round + 1,
      no_slots_since = case when cardinality(v_offers) = 0 then now() end
    where d.id = v_date.id;
    v_moved := v_moved + 1;
  end loop;

  return v_moved;
end $$;

---------------------------------------------------------------------------
-- Cancelling
---------------------------------------------------------------------------
insert into public.notification_templates (kind, channel, title, body, route, category)
values ('plans_closed', 'push', 'An introduction has closed',
  'Open Mila to see your other introductions.', '/intros', 'general');

-- As before (0022). An account closing is remembered as that; a block or a
-- report before any time was agreed closes an introduction, not a date.
create or replace function public.cancel_booking(
  p_date_id uuid, p_kind text, p_canceller uuid default null, p_reason text default null,
  p_canceller_refund text default 'rules', p_discreet boolean default false
) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_date public.dates;
  v_urgent boolean;
  v_member uuid;
begin
  select * into v_date from public.dates d where d.id = p_date_id for update;
  if v_date.status is null
     or v_date.status not in ('pending_slot', 'pending_payment', 'booked') then
    return;
  end if;
  v_urgent := coalesce((select s.starts_at < now() + interval '24 hours'
                        from public.venue_slots s where s.id = v_date.slot_id), false);
  perform public.start_refunds(p_date_id, p_canceller, case p_kind
    when 'venue' then 'venue_cancelled'
    when 'safety' then 'safety'
    when 'member' then 'cancelled_by_other'
    when 'account' then 'cancelled_by_other'
    else 'support' end, p_canceller_refund);
  if v_date.slot_id is not null then
    perform public.slot_return(v_date.slot_id);
  end if;
  update public.dates d set
    status = 'cancelled', cancel_kind = p_kind,
    cancelled_by = case when p_discreet then null else p_canceller end,
    account_closed_by = case when p_kind = 'account' then p_canceller end,
    cancel_reason = p_reason, cancelled_at = now(),
    -- Only a confirmed time is worth remembering.
    slot_id = case when d.status = 'booked' then d.slot_id end,
    held_by = null, held_until = null, pay_by = null, no_slots_since = null
  where d.id = p_date_id;

  for v_member in select public.date_members(p_date_id) loop
    if v_member is distinct from p_canceller then
      perform public.tell_date(p_date_id, v_member,
        case
          when p_kind = 'lapsed' then 'booking_expired'
          when p_kind = 'safety' and p_reason is null and v_date.status <> 'booked'
            then 'plans_closed'
          else 'date_cancelled' end,
        p_date_id::text, v_urgent);
    end if;
  end loop;
end $$;

---------------------------------------------------------------------------
-- What a member sees
---------------------------------------------------------------------------
-- As before (0036), with:
--   withdrawn  the time a café took back, while another is being chosen;
--   missed     {by: 'them'|'me', state: 'checking'|'confirmed'|'closed',
--              can_contest}: the date did not happen as planned. A claim about
--              the viewer is only told once it has been decided;
--   cancelled_by 'my_account' and 'closed'.
create or replace function public.date_card(p_date_id uuid, p_viewer uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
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
      v_missed := jsonb_build_object('by', 'me', 'state', 'confirmed',
        'can_contest', not v_given and now() <= v_slot.starts_at + interval '14 days');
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
  if v_missed is not null then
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
      -- A block or report before any time was agreed (staff give a reason).
      when v_date.cancel_kind = 'safety' and v_date.slot_id is null
        and v_date.cancel_reason is null then 'closed'
      else 'mila' end end,
    'withdrawn', (
      select jsonb_build_object('starts_at', w.starts_at, 'venue', vv.name)
      from public.venue_slots w join public.venues vv on vv.id = w.venue_id
      where w.id = v_date.withdrawn_slot_id and v_date.status = 'pending_slot'
        and not v_live),
    'missed', v_missed,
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

---------------------------------------------------------------------------
-- Adding to a report
---------------------------------------------------------------------------
-- Room for what feedback said and what is added afterwards.
alter table public.reports drop constraint reports_details_check;
alter table public.reports add constraint reports_details_check
  check (char_length(details) <= 4000);

-- As before (0022). Reporting about feedback that already made a report adds to
-- that report: the same reference, and no second one to work.
create or replace function public.report_user(
  reported_id uuid, context_type text, context_id uuid, category text,
  details text default null, also_block boolean default true
) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_member();
  v_other uuid := report_user.reported_id;
  v_type text := report_user.context_type;
  v_category text := report_user.category;
  v_details text := nullif(btrim(coalesce(report_user.details, '')), '');
  v_priority public.report_priority;
  v_earlier public.reports;
  v_text text;
  v_id uuid;
begin
  if v_other is null or v_other = v_uid or v_type is null
     or v_type not in ('profile', 'intro', 'chat', 'date', 'event', 'feedback')
     or not public.members_have_met(v_uid, v_other)
     or not public.report_context_ok(v_uid, v_other, v_type, report_user.context_id) then
    raise exception using errcode = 'P0001', message = 'not_visible',
      detail = 'This profile isn''t available.';
  end if;
  if v_category is null or v_category not in ('fake', 'harassment', 'scam', 'safety',
       'underage', 'inappropriate', 'no_show', 'other') then
    raise exception using errcode = 'P0001', message = 'invalid_category',
      detail = 'Choose what happened.';
  end if;
  if char_length(v_details) > 1000 then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = 'Keep it under 1000 characters.';
  end if;
  if not public.consume_rate_limit(v_uid, 'report', 10, 86400) then
    raise exception using errcode = 'P0001', message = 'rate_limited',
      detail = 'You''ve reached today''s limit. If you''re in danger, call 112.';
  end if;

  v_priority := case
    when v_category = 'underage' then 'p0'
    when v_category = 'safety' and v_type <> 'feedback'
         and public.has_live_date(v_uid, v_other) then 'p0'
    when v_category in ('safety', 'harassment', 'scam', 'fake') then 'p1'
    else 'p2' end::public.report_priority;

  if v_type = 'feedback' then
    select * into v_earlier from public.reports r
    where r.reporter_id = v_uid and r.reported_id = v_other
      and r.context_type = 'feedback' and r.context_id = report_user.context_id
      and r.category <> 'no_show' and r.status in ('open', 'in_review')
    order by r.created_at desc limit 1
    for update;
  end if;

  if v_earlier.id is null then
    v_id := public.file_report(v_uid, v_other, v_type, report_user.context_id, v_category,
      v_details, v_priority);
  else
    v_id := v_earlier.id;
    v_text := nullif(concat_ws(E'\n\n', v_earlier.details, v_details), '');
    if char_length(v_text) > 4000 then
      raise exception using errcode = 'P0001', message = 'too_long',
        detail = 'This report is full. Tell us the rest under Help.';
    end if;
    -- The member's own choice says more than the 'safety' feedback gave it, and
    -- the priority only ever goes up.
    update public.reports r set details = v_text,
      category = case when r.category = 'safety' then v_category else r.category end,
      priority = least(r.priority, v_priority),
      respond_by = case when v_priority < r.priority
        then least(r.respond_by, public.report_deadline(v_priority, now()))
        else r.respond_by end
    where r.id = v_id;
    if v_priority = 'p0' and v_earlier.priority <> 'p0' then
      perform public.raise_alert('report_p0', 'p0', 'report:' || v_id,
        'A P0 report is waiting: answer within 15 minutes. Open the safety queue.',
        jsonb_build_object('report_id', v_id));
    end if;
  end if;

  if coalesce(report_user.also_block, true) then
    insert into public.blocks (blocker_id, blocked_id) values (v_uid, v_other)
    on conflict do nothing;
  end if;
  if v_priority in ('p0', 'p1') then
    perform public.end_contact(v_uid, v_other);
  elsif coalesce(report_user.also_block, true) then
    perform public.end_contact(v_uid, v_other, v_uid);
  end if;
  return jsonb_build_object('report_id', v_id,
    'reference', 'R-' || upper(left(replace(v_id::text, '-', ''), 8)),
    'added', v_earlier.id is not null);
end $$;

---------------------------------------------------------------------------
-- Check-in and the friend's link
---------------------------------------------------------------------------
-- As before (0036). "I'm okay" is taken at any time while help asked for is
-- still open: it stays open for a person to close, and they see the answer.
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
  v_in_window := coalesce(now() between v_date.starts_at - interval '1 hour'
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
      detail = 'Check-in opens an hour before your date. If you''re in danger, call 112.';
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

-- As before (0033); an answer given outside the date's hours (taking back a
-- call for help) says nothing about having been there.
create or replace function public.apply_no_show(p_date_id uuid, p_claimant uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_other uuid := public.other_of_date(p_date_id, p_claimant);
  v_disputed boolean;
begin
  perform 1 from public.feedback f
  where f.date_id = p_date_id and f.user_id = p_claimant
    and not f.showed_up and f.no_show_outcome is null
  for update;
  if not found or v_other is null then
    return;
  end if;
  -- Saying anything about the date, or checking in on it, is saying you went.
  v_disputed := exists (select 1 from public.feedback f
                        where f.date_id = p_date_id and f.user_id = v_other)
    or exists (select 1 from public.date_checkins c
               where c.date_id = p_date_id and c.user_id = v_other
                 and c.answer in ('all_good', 'left') and not c.outside_window);

  if v_disputed then
    update public.feedback f set no_show_outcome = 'disputed'
    where f.date_id = p_date_id and f.user_id = p_claimant;
    if not exists (select 1 from public.reports r
                   where r.context_type = 'feedback' and r.context_id = p_date_id
                     and r.category = 'no_show' and r.status in ('open', 'in_review')) then
      perform public.file_report(p_claimant, v_other, 'feedback', p_date_id, 'no_show',
        'They disagree about who turned up. No penalty or refund has been applied.',
        'p2', false);
    end if;
    return;
  end if;

  update public.profiles p set
    cooldown_until = greatest(coalesce(p.cooldown_until, now()), now() + interval '14 days'),
    reliability = greatest(0.5, p.reliability - 0.2)
  where p.id = v_other;
  perform 1 from public.payments y
  where y.date_id = p_date_id and y.purpose = 'date_pass' order by y.id for update;
  insert into public.refunds (payment_id, amount_paise, reason)
  select y.id, public.payment_remaining(y.id), 'no_show' from public.payments y
  where y.date_id = p_date_id and y.user_id = p_claimant and y.purpose = 'date_pass'
    and y.status in ('captured', 'partially_refunded') and public.payment_remaining(y.id) > 0;
  update public.feedback f set no_show_outcome = 'penalty'
  where f.date_id = p_date_id and f.user_id = p_claimant;
  perform public.audit('system', 'no_show_penalty', 'profile', v_other::text,
    jsonb_build_object('date_id', p_date_id));
end $$;

-- As before (0036). Once a person on the team has closed an incident, the
-- friend hears what they found: 'reached' or 'not_reached'.
create or replace function public.get_shared_date(token text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'first_name', p.first_name,
    'venue_name', v.name,
    'venue_address', v.address,
    'starts_at', s.starts_at,
    'duration_min', s.duration_min,
    'checkin', case
      when c.escalated_at is not null and c.resolved_at is null then 'following_up'
      when c.outcome = 'safe' then 'reached'
      when c.outcome in ('unreachable', 'police') then 'not_reached'
      when c.reason = 'need_help' then 'following_up'
      when c.answer = 'left' then 'left'
      when c.answer = 'all_good' then 'all_good'
      when now() < coalesce(c.due_at, s.starts_at + interval '45 minutes') then 'not_due'
      else 'waiting' end,
    'expires_at', l.expires_at)
  from public.share_links l
  join public.dates d on d.id = l.date_id and d.status in ('booked', 'completed')
  join public.venue_slots s on s.id = d.slot_id
  join public.venues v on v.id = s.venue_id
  join public.profiles p on p.id = l.user_id
    and p.onboarding_state not in ('banned', 'deleted')
  left join lateral (
    select x.* from public.date_checkins x where x.date_id = d.id and x.user_id = l.user_id
    order by (x.escalated_at is not null and x.resolved_at is null) desc,
             coalesce(x.outcome in ('unreachable', 'police'), false) desc,
             coalesce(x.reason = 'need_help', false) desc,
             x.outside_window
    limit 1) c on true
  where l.token = get_shared_date.token and l.revoked_at is null and l.expires_at > now();
$$;

---------------------------------------------------------------------------
-- The export
---------------------------------------------------------------------------
-- As before (0034); a date cancelled by closing the account was theirs too.
CREATE OR REPLACE FUNCTION public.export_data(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_p public.profiles;
  v_d public.private_details;
  v_out jsonb;
begin
  select * into v_p from public.profiles p where p.id = p_user_id;
  if v_p.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  end if;
  select * into v_d from public.private_details d where d.user_id = p_user_id;

  v_out := jsonb_build_object(
    'generated_at', now(),
    'about_this_file', 'What Mila holds about you: what you gave us and what we worked out '
      || 'from it. Other people appear only by the date you were introduced.',
    'account', jsonb_build_object(
      'id', v_p.id, 'phone', v_d.phone_e164, 'email', v_d.email,
      'legal_name', v_d.legal_name, 'identity_document_last_4', v_d.doc_last4,
      'marketing_messages', v_d.marketing_opt_in, 'joined_at', v_p.created_at,
      'state', v_p.onboarding_state, 'last_active_at', v_p.last_active_at,
      'paused_at', v_p.paused_at),
    'profile', jsonb_build_object(
      'first_name', v_p.first_name, 'gender', v_p.gender, 'interested_in', v_p.interested_in,
      'birth_date', v_p.birth_date,
      'city', (select c.name from public.cities c where c.code = v_p.city_code),
      'area', (select a.name from public.areas a where a.id = v_p.area_id),
      'intent', v_p.intent, 'job_title', v_p.job_title, 'company', v_p.company,
      'education', v_p.education, 'height_cm', v_p.height_cm, 'languages', v_p.languages,
      'religion', v_p.religion, 'diet', v_p.diet, 'smoking', v_p.smoking,
      'drinking', v_p.drinking, 'has_children', v_p.has_children,
      'wants_children', v_p.wants_children, 'photos_hidden_until_mutual', v_p.private_photos,
      'submitted_at', v_p.profile_submitted_at, 'note_from_our_reviewers', v_p.review_note),
    'worked_out_about_you', jsonb_build_object(
      'reliability_score', v_p.reliability, 'unanswered_weeks', v_p.ignored_weeks,
      'paused_after_no_show_until', v_p.cooldown_until, 'invites_left', v_p.invites_left,
      'profile_checked_by_us', v_p.is_reviewed, 'on_hold_since', v_p.suspended_at,
      'matching', 'Your written answers are also stored as a list of numbers used to '
        || 'compare people. It holds nothing you did not write.'),
    'photos', coalesce((
      select jsonb_agg(jsonb_build_object('storage_path', ph.storage_path,
               'position', ph.position, 'added_at', ph.created_at, 'review', ph.moderation,
               'rejection_reason', ph.rejection_reason, 'face_found', ph.has_face,
               'matches_selfie', ph.matches_selfie) order by ph.position)
      from public.photos ph where ph.user_id = p_user_id), '[]'::jsonb),
    'prompt_answers', coalesce((
      select jsonb_agg(jsonb_build_object('question', q.question, 'answer', pp.answer,
               'written_at', pp.created_at, 'review', pp.moderation,
               'rejection_reason', pp.rejection_reason) order by pp.position)
      from public.profile_prompts pp join public.prompts q on q.id = pp.prompt_id
      where pp.user_id = p_user_id), '[]'::jsonb));

  v_out := v_out || jsonb_build_object(
    'interview_answers', coalesce((
      select jsonb_agg(jsonb_build_object('question', q.question,
               'answer', case
                 when a.written is not null then to_jsonb(a.written)
                 when a.scale_value is not null then to_jsonb(a.scale_value)
                 else (select coalesce(jsonb_agg(o ->> 'label'), '[]'::jsonb)
                       from jsonb_array_elements(q.options) o
                       where o ->> 'id' = any (a.choice_ids))
               end,
               'answered_at', a.updated_at) order by q.sort, q.id)
      from public.interview_answers a
      join public.interview_questions q on q.id = a.question_id
      where a.user_id = p_user_id), '[]'::jsonb),
    'preferences', coalesce((
      select jsonb_agg(jsonb_build_object('about', x.attribute, 'importance', x.importance,
               'value', x.value) order by x.attribute)
      from public.preferences x where x.user_id = p_user_id), '[]'::jsonb),
    'consents', coalesce((
      select jsonb_agg(jsonb_build_object('purpose', c.purpose, 'granted', c.granted,
               'notice_version', c.notice_version, 'at', c.created_at) order by c.created_at)
      from public.consents c where c.user_id = p_user_id), '[]'::jsonb),
    'identity_checks', coalesce((
      select jsonb_agg(jsonb_build_object('provider', v.provider, 'result', v.status,
               'document', v.doc_kind, 'gender_on_document', v.doc_gender,
               'started_at', v.created_at,
               'completed_at', v.completed_at, 'liveness_passed', v.liveness_passed,
               'face_match_score', v.face_match_score, 'name_matched', v.name_match,
               'date_of_birth', v.dob, 'failure_reason', v.failure_reason,
               'selfie_deleted_at', v.selfie_deleted_at) order by v.created_at)
      from public.verifications v where v.user_id = p_user_id), '[]'::jsonb),
    'devices', coalesce((
      select jsonb_agg(jsonb_build_object('platform', x.platform, 'app_version', x.app_version,
               'last_seen_at', x.last_seen_at) order by x.last_seen_at)
      from public.devices x where x.user_id = p_user_id), '[]'::jsonb),
    'notification_settings', (
      select jsonb_build_object('reminders', s.reminders, 'events', s.events)
      from public.notification_settings s where s.user_id = p_user_id),
    -- Titles can name the other person, so only what was sent and when.
    'notifications', coalesce((
      select jsonb_agg(jsonb_build_object('kind', n.kind, 'channel', n.channel,
               'at', n.scheduled_for, 'read_at', n.read_at) order by n.scheduled_for)
      from public.notifications n where n.user_id = p_user_id), '[]'::jsonb));

  v_out := v_out || jsonb_build_object(
    'introductions', coalesce((
      select jsonb_agg(jsonb_build_object(
               'introduced_on', (i.sent_at at time zone 'Asia/Kolkata')::date,
               'both_said_yes_at', i.mutual_at,
               'your_answer', (
                 select jsonb_build_object('answer', r.kind, 'your_note', r.note,
                          'reason_for_passing', r.pass_reason, 'at', r.responded_at)
                 from public.intro_responses r
                 where r.intro_id = i.id and r.user_id = p_user_id)) order by i.sent_at)
      from public.introductions i
      where p_user_id in (i.a_id, i.b_id) and i.sent_at is not null), '[]'::jsonb),
    'dates', coalesce((
      select jsonb_agg(jsonb_build_object(
               'introduced_on', (i.sent_at at time zone 'Asia/Kolkata')::date,
               'at', s.starts_at, 'venue', w.name, 'status', d.status,
               'you_cancelled', coalesce(d.cancelled_by = p_user_id, false)
                 or coalesce(d.account_closed_by = p_user_id, false),
               'check_ins', (
                 select coalesce(jsonb_agg(jsonb_build_object('due_at', c.due_at,
                          'answered_at', c.answered_at, 'answer', c.answer)
                          order by c.due_at), '[]'::jsonb)
                 from public.date_checkins c
                 where c.date_id = d.id and c.user_id = p_user_id),
               'your_feedback', (
                 select jsonb_build_object('showed_up', f.showed_up,
                          'meet_again', f.meet_again, 'matched_profile', f.matched_profile,
                          'felt_safe', f.felt_safe, 'comment', f.comment,
                          'no_show', f.no_show_outcome, 'at', f.created_at)
                 from public.feedback f
                 where f.date_id = d.id and f.user_id = p_user_id),
               'shared_with_a_friend', (
                 select coalesce(jsonb_agg(jsonb_build_object('at', l.created_at,
                          'expires_at', l.expires_at) order by l.created_at), '[]'::jsonb)
                 from public.share_links l
                 where l.date_id = d.id and l.user_id = p_user_id)) order by d.created_at)
      from public.dates d
      join public.introductions i on i.id = d.intro_id
      left join public.venue_slots s on s.id = d.slot_id
      left join public.venues w on w.id = s.venue_id
      where p_user_id in (i.a_id, i.b_id)), '[]'::jsonb),
    'messages_you_sent', coalesce((
      select jsonb_agg(jsonb_build_object('at', m.created_at, 'text', m.body,
               'held_for_review', m.held) order by m.created_at)
      from public.messages m where m.sender_id = p_user_id), '[]'::jsonb),
    'people_you_blocked', coalesce((
      select jsonb_agg(jsonb_build_object('at', b.created_at) order by b.created_at)
      from public.blocks b where b.blocker_id = p_user_id), '[]'::jsonb),
    -- Yours only. Reports about you are never listed: they would show who made them.
    'reports_you_made', coalesce((
      select jsonb_agg(jsonb_build_object('at', r.created_at, 'about', r.context_type,
               'category', r.category, 'what_you_wrote', r.details, 'status', r.status)
               order by r.created_at)
      from public.reports r where r.reporter_id = p_user_id), '[]'::jsonb));

  v_out := v_out || jsonb_build_object(
    'events', coalesce((
      select jsonb_agg(jsonb_build_object('title', e.title, 'starts_at', e.starts_at,
               'status', r.status, 'ticket_code', r.ticket_code,
               'reserved_at', r.created_at, 'checked_in_at', r.checked_in_at,
               'people_you_picked', (select count(*) from public.event_picks k
                 where k.event_id = e.id and k.picker_id = p_user_id)) order by e.starts_at)
      from public.event_rsvps r join public.events e on e.id = r.event_id
      where r.user_id = p_user_id), '[]'::jsonb),
    'communities', coalesce((
      select jsonb_agg(jsonb_build_object('name', n.name, 'code', m.code,
               'joined_at', m.attributed_at) order by m.attributed_at)
      from public.partner_members m join public.partners n on n.id = m.partner_id
      where m.user_id = p_user_id), '[]'::jsonb),
    'invites_you_made', coalesce((
      select jsonb_agg(jsonb_build_object('code', v.code, 'made_at', v.created_at,
               'expires_at', v.expires_at, 'used', v.redeemed_at is not null)
               order by v.created_at)
      from public.invites v where v.inviter_id = p_user_id), '[]'::jsonb),
    'waiting_list', (
      select jsonb_build_object('city', w.city_code, 'joined_at', w.created_at,
               'admitted_at', w.admitted_at, 'source', w.source)
      from public.waitlist w where w.phone_e164 = v_d.phone_e164),
    'payments', coalesce((
      select jsonb_agg(jsonb_build_object('for', y.purpose, 'amount_paise', y.amount_paise,
               'status', y.status, 'receipt_number', y.invoice_number, 'at', y.created_at,
               'refunds', (
                 select coalesce(jsonb_agg(jsonb_build_object('amount_paise', f.amount_paise,
                          'reason', f.reason, 'status', f.status, 'at', f.created_at)
                          order by f.created_at), '[]'::jsonb)
                 from public.refunds f where f.payment_id = y.id)) order by y.created_at)
      from public.payments y where y.user_id = p_user_id), '[]'::jsonb),
    'messages_to_support', coalesce((
      select jsonb_agg(jsonb_build_object('reference', q.reference, 'topic', q.topic,
               'message', q.message, 'sent_at', q.created_at, 'status', q.status,
               'replies', (
                 select coalesce(jsonb_agg(jsonb_build_object('text', a.text,
                          'at', a.created_at) order by a.created_at), '[]'::jsonb)
                 from public.support_replies a where a.request_id = q.id),
               'your_later_messages', (
                 select coalesce(jsonb_agg(jsonb_build_object('text', f.text,
                          'at', f.created_at) order by f.created_at), '[]'::jsonb)
                 from public.support_followups f where f.request_id = q.id))
               order by q.created_at)
      from public.support_requests q where q.user_id = p_user_id), '[]'::jsonb),
    'data_requests', coalesce((
      select jsonb_agg(jsonb_build_object('kind', x.kind, 'status', x.status,
               'requested_at', x.requested_at) order by x.requested_at)
      from public.data_requests x where x.user_id = p_user_id), '[]'::jsonb));
  return v_out;
end $function$;
