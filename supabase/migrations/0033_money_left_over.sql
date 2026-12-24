-- Money still held is still returned, money that arrives after a member has moved
-- on to other times goes back, and staff can look a payment up.

---------------------------------------------------------------------------
-- What is left of a payment
---------------------------------------------------------------------------
-- What has not been returned and is not on its way back.
create function public.payment_remaining(p_payment_id uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select greatest(0, p.amount_paise - coalesce((
    select sum(r.amount_paise) from public.refunds r
    where r.payment_id = p.id and r.status <> 'failed'), 0))
  from public.payments p where p.id = p_payment_id;
$$;

-- A part refund does not use up the rest: what is left goes back with the date.
create or replace function public.start_refunds(
  p_date_id uuid, p_canceller uuid, p_reason text, p_canceller_refund text default 'rules'
) returns void
language plpgsql security definer set search_path = '' as $$
declare v_due text;
begin
  if p_canceller is not null and p_canceller_refund = 'rules' then
    v_due := public.refund_due(p_date_id, p_canceller);
  end if;
  -- Held so that a refund staff are making at the same moment is counted.
  perform 1 from public.payments p
  where p.date_id = p_date_id and p.purpose = 'date_pass' order by p.id for update;
  insert into public.refunds (payment_id, amount_paise, reason)
  select p.id, public.payment_remaining(p.id),
    case when p.user_id = p_canceller then 'cancelled_in_time' else p_reason end
  from public.payments p
  where p.date_id = p_date_id and p.purpose = 'date_pass'
    and p.status in ('captured', 'partially_refunded')
    and public.payment_remaining(p.id) > 0
    and (p_canceller is null or p.user_id is distinct from p_canceller or v_due = 'full');
end $$;

create or replace function public.refund_due(p_date_id uuid, p_canceller uuid) returns text
language sql stable security definer set search_path = '' as $$
  select case
    when not exists (select 1 from public.payments p
                     where p.date_id = p_date_id and p.user_id = p_canceller
                       and p.purpose = 'date_pass'
                       and p.status in ('captured', 'partially_refunded')
                       and public.payment_remaining(p.id) > 0)
      then 'not_applicable'
    when coalesce((select s.starts_at - now() > interval '6 hours'
                   from public.dates d join public.venue_slots s on s.id = d.slot_id
                   where d.id = p_date_id), true)
      then 'full'
    else 'none'
  end;
$$;

-- A repeat of a cancellation says what the first answer said, whatever else has
-- been refunded on the payment.
create or replace function public.cancel_date(
  date_id uuid, reason text default null, expected_refund text default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_member();
  v_reason text := nullif(btrim(coalesce(cancel_date.reason, '')), '');
  v_date public.dates;
  v_refund text;
begin
  if char_length(v_reason) > 300 then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = 'Keep it under 300 characters.';
  end if;
  v_date := public.lock_my_date(cancel_date.date_id, v_uid);
  if v_date.status = 'cancelled' and v_date.cancel_kind = 'member'
     and v_date.cancelled_by = v_uid then
    -- A repeat: what they were given the first time.
    v_refund := case
      when exists (select 1 from public.payments p join public.refunds r on r.payment_id = p.id
                   where p.date_id = v_date.id and p.user_id = v_uid
                     and r.reason = 'cancelled_in_time') then 'full'
      when exists (select 1 from public.payments p
                   where p.date_id = v_date.id and p.user_id = v_uid
                     and p.status in ('captured', 'partially_refunded')) then 'none'
      else 'not_applicable' end;
  else
    if v_date.status not in ('pending_slot', 'pending_payment', 'booked') then
      raise exception using errcode = 'P0001', message = 'not_open',
        detail = 'This date has already ended.';
    end if;
    if exists (select 1 from public.venue_slots s
               where s.id = v_date.slot_id and s.starts_at <= now()) then
      raise exception using errcode = 'P0001', message = 'too_late',
        detail = 'This date has already started.';
    end if;
    v_refund := public.refund_due(v_date.id, v_uid);
    if v_refund is distinct from cancel_date.expected_refund then
      raise exception using errcode = 'P0001', message = 'refund_changed',
        detail = 'The refund for cancelling has changed. Check it and try again.';
    end if;
    perform public.cancel_booking(v_date.id, 'member', v_uid, v_reason);
  end if;
  return jsonb_build_object('date', public.date_card(v_date.id, v_uid), 'refund', v_refund);
end $$;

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
                 and c.answer in ('all_good', 'left'));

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

create or replace function public.admin_no_show_decide(report_id uuid, decision text, note text)
returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_decision text := admin_no_show_decide.decision;
  v_note text := nullif(btrim(coalesce(admin_no_show_decide.note, '')), '');
  v_report public.reports;
  v_date public.dates;
  v_intro public.introductions;
  v_claimant uuid;
  v_other uuid;
  v_outcome text;
  v_refund bigint := 0;
  v_penalised_at timestamptz;
  v_status public.report_status;
begin
  if v_decision is null or v_decision not in ('uphold', 'lift') then
    raise exception using errcode = 'P0001', message = 'invalid_decision',
      detail = 'Uphold it or lift it.';
  end if;
  select * into v_report from public.reports r
  where r.id = admin_no_show_decide.report_id;
  if v_report.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such report.';
  end if;
  v_claimant := public.no_show_claimant(v_report);
  if v_claimant is null then
    raise exception using errcode = 'P0001', message = 'no_claim',
      detail = 'There is no no-show claim to decide here. Use the report''s other actions.';
  end if;
  select * into v_date from public.dates d where d.id = v_report.context_id;
  -- The same order everything else locks in: introduction, date.
  select * into v_intro from public.introductions i where i.id = v_date.intro_id for update;
  select * into v_date from public.dates d where d.id = v_date.id for update;
  select * into v_report from public.reports r where r.id = v_report.id for update;
  select f.no_show_outcome into v_outcome from public.feedback f
  where f.date_id = v_date.id and f.user_id = v_claimant for update;
  v_other := case when v_intro.a_id = v_claimant then v_intro.b_id else v_intro.a_id end;

  if v_report.status in ('actioned', 'dismissed') or v_outcome in ('upheld', 'lifted') then
    raise exception using errcode = 'P0001', message = 'already_closed',
      detail = 'Someone has already decided this.';
  elsif v_staff in (v_claimant, v_other) then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Someone else has to decide a claim about your own date.';
  elsif v_note is null or char_length(v_note) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'note_required',
      detail = 'Say why, in 5 to 500 characters.';
  end if;

  if v_decision = 'uphold' then
    if v_outcome is distinct from 'penalty' then
      update public.profiles p set
        cooldown_until = greatest(coalesce(p.cooldown_until, now()), now() + interval '14 days'),
        reliability = greatest(0.5, p.reliability - 0.2)
      where p.id = v_other;
      perform 1 from public.payments y
      where y.date_id = v_date.id and y.purpose = 'date_pass' order by y.id for update;
      with due as (
        insert into public.refunds (payment_id, amount_paise, reason, created_by)
        select y.id, public.payment_remaining(y.id), 'no_show', v_staff from public.payments y
        where y.date_id = v_date.id and y.user_id = v_claimant and y.purpose = 'date_pass'
          and y.status in ('captured', 'partially_refunded')
          and public.payment_remaining(y.id) > 0
        returning amount_paise)
      select coalesce(sum(amount_paise), 0) into v_refund from due;
    end if;
  elsif v_outcome = 'penalty' then
    select max(a.created_at) into v_penalised_at from public.audit_log a
    where a.action = 'no_show_penalty' and a.target_id = v_other::text
      and a.meta ->> 'date_id' = v_date.id::text;
    -- A pause that runs longer than this penalty's was earned elsewhere.
    update public.profiles p set
      reliability = least(1, p.reliability + 0.2),
      cooldown_until = case
        when p.cooldown_until <= v_penalised_at + interval '14 days' then null
        else p.cooldown_until end
    where p.id = v_other;
  end if;

  -- Both sides' claims about this date are settled now, so the clock does not
  -- act on one later.
  update public.feedback f set no_show_outcome =
    case when v_decision = 'uphold' and f.user_id = v_claimant then 'upheld' else 'lifted' end
  where f.date_id = v_date.id and not f.showed_up;
  update public.dates d set
    a_showed = case when v_intro.a_id = v_other then v_decision = 'lift' else true end,
    b_showed = case when v_intro.b_id = v_other then v_decision = 'lift' else true end
  where d.id = v_date.id;

  v_status := case v_decision when 'uphold' then 'actioned' else 'dismissed'
              end::public.report_status;
  update public.reports r set status = v_status,
    resolution = 'no_show ' || v_decision || ': ' || v_note, resolved_at = now(),
    resolved_by = v_staff, assigned_to = coalesce(r.assigned_to, v_staff)
  where r.id = v_report.id
     or (r.category = 'no_show' and r.context_id = v_date.id
         and r.context_type in ('feedback', 'date') and r.status in ('open', 'in_review'));
  perform public.tell_reporter(v_report,
    'We''ve looked into the date you told us about and made a decision.');
  -- The other one hears too, without being told anyone wrote in.
  perform public.enqueue_notification(
    case when v_report.reporter_id = v_claimant then v_other else v_claimant end,
    'staff_message', jsonb_build_object('text', case
      when v_decision = 'lift' then
        'We looked into your recent date. No penalty applies to anyone.'
      when v_report.reporter_id = v_claimant then
        'We looked into your recent date and recorded that you didn''t make it. '
        || 'New introductions pause for two weeks.'
      else 'We looked into your recent date and recorded that the other person didn''t make it.'
      end, 'dedupe', 'no_show:' || v_report.id::text));
  perform public.resolve_alert('report:' || v_report.id);
  perform public.audit('staff', 'no_show_' || v_decision, 'report', v_report.id::text,
    jsonb_build_object('date_id', v_date.id, 'claimant_id', v_claimant, 'other_id', v_other,
                       'refunded_paise', v_refund, 'note', v_note));
  return jsonb_build_object('outcome', case v_decision when 'uphold' then 'upheld'
    else 'lifted' end, 'refunded_paise', v_refund);
end $$;

---------------------------------------------------------------------------
-- Money that arrives after the member has moved on
---------------------------------------------------------------------------
-- Asking for new times gives up the old one, whether the hold had already been
-- cleared by the clock or not.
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
  v_new := public.pick_slots(v_date.intro_id, v_date.offered_slot_ids);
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

-- The same when another time is picked: money for an earlier one goes back.
create function public.dates_release_other_times() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.payments p set released_at = now()
  where p.date_id = new.id and p.slot_id is distinct from new.slot_id
    and p.status in ('created', 'authorized', 'failed') and p.released_at is null;
  return null;
end $$;
create trigger dates_release_other_times after update of slot_id on public.dates
  for each row when (new.slot_id is not null and new.slot_id is distinct from old.slot_id)
  execute function public.dates_release_other_times();

---------------------------------------------------------------------------
-- Looking a payment up
---------------------------------------------------------------------------
drop function public.admin_payments(text);
-- `q`: a receipt number, an order or payment id, a payment or member id, a whole
-- phone number, or the start of a first name.
create function public.admin_payments(status text default null, q text default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_status text := admin_payments.status;
  v_q text := btrim(coalesce(admin_payments.q, ''));
  v_digits text;
  v_phone text;
  v_id uuid;
  v_found jsonb;
begin
  perform public.require_staff(array['owner', 'support']::public.staff_role[]);
  if v_status is not null and v_status <> 'problem' and v_status <> all (
      enum_range(null::public.payment_status)::text[]) then
    raise exception using errcode = 'P0001', message = 'invalid_status',
      detail = 'Choose a payment status, or problem.';
  end if;
  if v_q <> '' and char_length(v_q) < 2 then
    raise exception using errcode = 'P0001', message = 'too_short',
      detail = 'Type at least 2 characters.';
  end if;
  if v_q ~ '^\+?[0-9 ()-]{10,}$' then
    v_digits := regexp_replace(v_q, '\D', '', 'g');
    v_phone := '+' || case when length(v_digits) = 10 then '91' else '' end || v_digits;
  elsif v_q ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    v_id := v_q::uuid;
  end if;

  select coalesce(jsonb_agg(public.admin_payment_json(y.id) order by y.created_at desc, y.id),
                  '[]'::jsonb)
  into v_found
  from (
    select p.* from public.payments p
    where (v_status is null
        or (v_status <> 'problem' and p.status::text = v_status)
        or (v_status = 'problem' and (p.problem is not null or exists (
              select 1 from public.refunds r where r.payment_id = p.id
                and (r.status = 'failed' and r.last_error is distinct from 'superseded'
                     or r.status = 'pending' and r.created_at < now() - interval '1 day')))))
      and (v_q = '' or case
        when v_id is not null then p.id = v_id or p.user_id = v_id or p.date_id = v_id
        when v_phone is not null then exists (
          select 1 from public.private_details d
          where d.user_id = p.user_id and d.phone_e164 = v_phone)
        else lower(p.invoice_number) = lower(v_q) or p.razorpay_order_id = v_q
          or p.razorpay_payment_id = v_q
          or exists (select 1 from public.profiles m
                     where m.id = p.user_id and starts_with(lower(m.first_name), lower(v_q)))
        end)
    order by p.created_at desc, p.id limit 200) as y;

  -- What was typed may be a phone number: it stays out of the log.
  if v_q <> '' then
    perform public.audit('staff', 'payment_search', 'payment', null,
      jsonb_build_object('found', jsonb_array_length(v_found)));
  end if;
  return v_found;
end $$;
grant execute on function public.admin_payments(text, text) to authenticated;
