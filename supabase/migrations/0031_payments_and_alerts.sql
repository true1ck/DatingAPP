-- Money in flight when a booking time is let go, a report that refunds a date
-- late, and who may quiet an urgent alert.

---------------------------------------------------------------------------
-- A released time is not booked by a late payment
---------------------------------------------------------------------------
-- A lapsed hold can still be paid for (book_paid_date). A release cannot.
alter table public.payments add column released_at timestamptz;
comment on column public.payments.released_at is
  'The member let the booking time go before this was paid: money that arrives goes back.';

create or replace function public.release_slot(date_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_consented_member();
  v_date public.dates := public.lock_my_date(release_slot.date_id, v_uid);
  v_other uuid := public.other_of_date(v_date.id, v_uid);
begin
  if v_date.status in ('pending_slot', 'pending_payment') and v_date.slot_id is not null then
    update public.payments p set released_at = now()
    where p.date_id = v_date.id and p.status in ('created', 'authorized', 'failed')
      and p.released_at is null;
    if public.reopen_booking(v_date.id) = 'reopened' then
      perform public.tell_date(v_date.id, v_other, 'slot_released',
        v_date.id::text || ':' || (v_date.offers_round + 1));
    end if;
  elsif v_date.status <> 'pending_slot' then
    raise exception using errcode = 'P0001', message = 'not_open',
      detail = 'There is no held time to release.';
  end if;
  return public.date_card(v_date.id, v_uid);
end $$;

create or replace function public.book_paid_date(p_payment_id uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_row public.payments;
  v_date public.dates;
  v_intro public.introductions;
  v_slot public.venue_slots;
begin
  select * into v_row from public.payments p where p.id = p_payment_id;
  if v_row.released_at is not null then
    return 'late_payment';
  end if;
  select * into v_date from public.dates d where d.id = v_row.date_id;
  if v_date.id is null then
    return 'late_payment';
  end if;
  if exists (select 1 from public.payments p
             where p.date_id = v_date.id and p.id <> v_row.id and p.status = 'captured'
               and not exists (select 1 from public.refunds r
                               where r.payment_id = p.id and r.status <> 'failed')) then
    return 'duplicate_payment';
  end if;
  select * into v_intro from public.introductions i where i.id = v_date.intro_id;
  if v_date.status not in ('pending_slot', 'pending_payment')
     or not public.member_can_meet(v_intro.a_id) or not public.member_can_meet(v_intro.b_id)
     or public.pair_is_blocked(v_intro.a_id, v_intro.b_id) then
    return 'late_payment';
  end if;

  if v_date.status = 'pending_payment' then
    select * into v_slot from public.venue_slots s where s.id = v_date.slot_id;
    if v_date.payer_id is distinct from v_row.user_id or v_slot.cancelled_at is not null
       or v_slot.starts_at <= now() then
      return 'late_payment';
    end if;
    perform public.confirm_booking(v_date.id);
    return 'booked';
  end if;

  -- The hold lapsed. The time is theirs again if it still has room and nobody
  -- has moved on to another one.
  select * into v_slot from public.venue_slots s where s.id = v_row.slot_id;
  if v_slot.id is null or v_slot.cancelled_at is not null or v_slot.starts_at <= now()
     or v_date.slot_id <> v_slot.id
     or not exists (select 1 from public.venues v where v.id = v_slot.venue_id and v.is_active)
     or public.has_date_near(v_intro.a_id, v_slot.starts_at, v_intro.id)
     or public.has_date_near(v_intro.b_id, v_slot.starts_at, v_intro.id) then
    return 'late_payment';
  end if;
  if v_date.slot_id is null and not public.slot_take(v_slot.id) then
    return 'late_payment';
  end if;
  update public.dates d set slot_id = v_slot.id, payer_id = v_row.user_id,
    picked_by = coalesce(d.picked_by, v_row.user_id)
  where d.id = v_date.id;
  perform public.confirm_booking(v_date.id);
  return 'booked';
end $$;

---------------------------------------------------------------------------
-- A report that refunds a date late goes to safety staff
---------------------------------------------------------------------------
-- A P0 or P1 report cancels the pair's dates and refunds both (end_contact,
-- which every caller runs after this). When the reporter would not have been
-- refunded for cancelling, someone on call is told to look at it.
create or replace function public.file_report(
  p_reporter uuid, p_reported uuid, p_context_type text, p_context_id uuid, p_category text,
  p_details text, p_priority public.report_priority, p_holds boolean default true
) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid;
  v_next timestamptz;
begin
  insert into public.reports
    (reporter_id, reported_id, context_type, context_id, category, details, priority, holds)
  values (p_reporter, p_reported, p_context_type, p_context_id, p_category, p_details,
    p_priority, p_holds and not coalesce(public.reporter_is_unreliable(p_reporter), false))
  returning id into v_id;

  if p_priority = 'p0' then
    perform public.raise_alert('report_p0', 'p0', 'report:' || v_id,
      'A P0 report is waiting: answer within 15 minutes. Open the safety queue.',
      jsonb_build_object('report_id', v_id));
  elsif p_priority = 'p1' then
    perform public.raise_alert('report_p1', 'warn', 'report:' || v_id,
      'A P1 report is waiting in the safety queue.', jsonb_build_object('report_id', v_id));
  end if;

  -- Dates with other people stay, but a person on call decides.
  if p_priority in ('p0', 'p1') then
    select min(s.starts_at) into v_next
    from public.introductions i
    join public.dates d on d.intro_id = i.id and d.status in ('pending_payment', 'booked')
    join public.venue_slots s on s.id = d.slot_id and s.starts_at > now()
    where p_reported in (i.a_id, i.b_id)
      and (p_reporter is null or p_reporter not in (i.a_id, i.b_id));
    if v_next is not null then
      perform public.raise_alert('reported_has_dates',
        case when v_next < now() + interval '48 hours' then 'p0' else 'warn' end,
        'report_dates:' || v_id,
        'A reported member has another date booked. Decide in the safety queue whether it '
        || 'goes ahead.', jsonb_build_object('report_id', v_id));
    end if;
  end if;

  if p_priority in ('p0', 'p1') and exists (
      select 1
      from public.introductions i
      join public.dates d on d.intro_id = i.id and d.status in ('pending_payment', 'booked')
      join public.venue_slots s on s.id = d.slot_id and s.starts_at > now()
      where i.a_id = least(p_reporter, p_reported) and i.b_id = greatest(p_reporter, p_reported)
        and public.refund_due(d.id, p_reporter) = 'none') then
    perform public.raise_alert('late_refund', 'warn', 'late_refund:' || v_id,
      'Report R-' || upper(left(replace(v_id::text, '-', ''), 8)) || ' refunds a date inside '
      || 'the 6 hours when cancelling would not have. Check it in the safety queue.',
      jsonb_build_object('report_id', v_id));
  end if;
  return v_id;
end $$;

-- Answered with the report.
create function public.resolve_late_refund() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform public.resolve_alert('late_refund:' || new.id);
  return null;
end $$;
create trigger reports_resolve_late_refund after update of status on public.reports
  for each row when (new.status in ('actioned', 'dismissed'))
  execute function public.resolve_late_refund();

---------------------------------------------------------------------------
-- Urgent alerts
---------------------------------------------------------------------------
-- Acknowledging stops the pages, so for a P0 it takes someone who can act.
create or replace function public.admin_ack_alert(alert_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v_staff uuid := public.require_staff(null);
begin
  if exists (select 1 from public.ops_alerts a
             where a.id = admin_ack_alert.alert_id and a.severity = 'p0') then
    perform public.require_staff(array['owner', 'safety']::public.staff_role[]);
  end if;
  update public.ops_alerts a
  set acked_by = v_staff, acked_at = now(), next_send_at = null
  where a.id = admin_ack_alert.alert_id and a.acked_at is null;
  if found then
    perform public.audit('staff', 'alert_acked', 'ops_alert', alert_id::text);
  elsif not exists (select 1 from public.ops_alerts a where a.id = admin_ack_alert.alert_id) then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such alert.';
  end if;
end $$;
