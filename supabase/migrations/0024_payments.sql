-- WP4, payments: the date pass through Razorpay.
--
-- Rules every function here keeps:
--   * money is booked only by apply_payment_event, from what Razorpay says
--     (the signed webhook, or our own question to them), never from the app;
--   * rows are locked in the usual order: introduction, date, slot, payment;
--   * refund_due alone decides what somebody who cancels gets back;
--   * nothing mentions money unless payments_on(): switched on by the owner
--     and both Razorpay keys present.

---------------------------------------------------------------------------
-- Switches
---------------------------------------------------------------------------
-- SQL can't see the functions' environment, so they report it (see
-- report_payment_keys).
insert into public.app_config (key, value) values ('payments_keys_present', 'false')
on conflict (key) do nothing;

create or replace function public.payments_on() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((public.cfg('payments_enabled') #>> '{}')::boolean, false)
     and coalesce((public.cfg('payments_keys_present') #>> '{}')::boolean, false);
$$;

create or replace function public.get_public_config() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'maintenance', public.cfg('maintenance'),
    'maintenance_message', public.cfg('maintenance_message'),
    'min_app_version', public.cfg('min_app_version'),
    'store_url', public.cfg('store_url'),
    'min_join_age', public.cfg('min_join_age'),
    'consent_notice_version', public.cfg('consent_notice_version'),
    'drop_weekday', public.cfg('drop_weekday'),
    'drop_time', public.cfg('drop_time'),
    'intro_window_hours', public.cfg('intro_window_hours'),
    'note_max_chars', public.cfg('note_max_chars'),
    'date_pass', jsonb_build_object('enabled', public.payments_on(),
                                    'price_paise', public.cfg('date_pass_price_paise')),
    'verification_mode', case
      when public.cfg('verification_mode') = '"sandbox"'::jsonb and public.is_production()
        then '"manual"'::jsonb
      else public.cfg('verification_mode') end,
    'site_url', public.cfg('site_url'),
    'support_email', public.cfg('support_email'),
    'privacy_contact', public.cfg('privacy_contact'),
    'grievance_officer', public.cfg('grievance_officer'),
    'emergency_number', public.cfg('emergency_number'),
    'safety_phone', public.cfg('safety_phone'));
$$;

---------------------------------------------------------------------------
-- Schema
---------------------------------------------------------------------------
alter table public.payments
  -- The time the member was paying for, and until when it was held.
  add column slot_id uuid references public.venue_slots(id) on delete set null,
  add column pay_by timestamptz,
  add column order_created_at timestamptz,
  -- When reconciliation last asked Razorpay about it.
  add column checked_at timestamptz,
  -- Something a person has to sort out, such as 'amount_mismatch'.
  add column problem text check (char_length(problem) <= 60);

create unique index payments_one_open_per_date on public.payments (date_id)
  where status in ('created', 'authorized');
create index payments_date_idx on public.payments (date_id);
create index payments_recent_idx on public.payments (created_at desc);

alter table public.refunds drop constraint refunds_reason_check;
alter table public.refunds add constraint refunds_reason_check check (reason in
  ('no_show', 'cancelled_in_time', 'venue_cancelled', 'support', 'cancelled_by_other', 'safety',
   'late_payment', 'duplicate_payment'));
alter table public.refunds
  -- Why staff did it, and who.
  add column note text check (char_length(note) <= 500),
  add column created_by uuid references auth.users(id) on delete set null,
  add column attempts int not null default 0,
  add column claimed_at timestamptz,
  add column next_attempt_at timestamptz,
  add column checked_at timestamptz,
  add column last_error text check (char_length(last_error) <= 300),
  add column processed_at timestamptz;
create index refunds_payment_idx on public.refunds (payment_id);
create index refunds_pending_idx on public.refunds (created_at) where status = 'pending';

-- One share per payment and one reversal per refund, whatever arrives twice.
create unique index partner_ledger_share on public.partner_ledger (payment_id)
  where refund_id is null;
create unique index partner_ledger_reversal on public.partner_ledger (refund_id)
  where refund_id is not null;

-- Every webhook delivery, kept before it is acted on.
create table public.payment_events (
  provider_event_id text primary key check (char_length(provider_event_id) between 1 and 200),
  type text not null check (char_length(type) <= 80),
  payload jsonb not null,
  received_at timestamptz not null default now(),
  applied_at timestamptz,
  error text check (char_length(error) <= 500)
);
alter table public.payment_events enable row level security;  -- functions only

-- Receipt numbers, gapless within an Indian financial year.
create table public.receipt_counters (
  fy text primary key check (fy ~ '^[0-9]{2}-[0-9]{2}$'),
  last int not null
);
alter table public.receipt_counters enable row level security;  -- functions only

insert into public.notification_templates (kind, channel, title, body, route, category, critical)
values ('payment_receipt', 'email', '{heading} {receipt_number}',
  'Mila date pass: {amount}, paid on {paid_on}. {details} Your payments and refunds are listed in the app.',
  '/you/receipts', 'general', false);

---------------------------------------------------------------------------
-- Refunds: never more than was paid, and the payer hears of each
---------------------------------------------------------------------------
create function public.refunds_within_payment() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_payment public.payments;
  v_sum bigint;
begin
  if new.status = 'failed' then
    return new;
  end if;
  if tg_op = 'UPDATE' then
    if old.status <> 'failed' and new.amount_paise = old.amount_paise
       and new.payment_id = old.payment_id then
      return new;
    end if;
  end if;
  select * into v_payment from public.payments p where p.id = new.payment_id for update;
  if v_payment.status not in ('captured', 'partially_refunded', 'refunded') then
    raise exception using errcode = 'P0001', message = 'not_captured',
      detail = 'Only money that was received can be refunded.';
  end if;
  select coalesce(sum(r.amount_paise), 0) into v_sum from public.refunds r
  where r.payment_id = new.payment_id and r.status <> 'failed' and r.id <> new.id;
  if v_sum + new.amount_paise > v_payment.amount_paise then
    raise exception using errcode = 'P0001', message = 'too_much',
      detail = 'That is more than was paid.';
  end if;
  return new;
end $$;
create trigger refunds_within_payment before insert or update on public.refunds
  for each row execute function public.refunds_within_payment();

create function public.refunds_tell_payer() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_row record;
begin
  select p.user_id, p.date_id into v_row
  from public.payments p
  join public.profiles m on m.id = p.user_id
    and m.onboarding_state not in ('banned', 'deleted')
  where p.id = new.payment_id;
  if found and new.status <> 'failed' then
    perform public.enqueue_notification(v_row.user_id, 'payment_refunded',
      jsonb_build_object('date_id', v_row.date_id, 'dedupe', new.id::text));
  end if;
  return null;
end $$;
create trigger refunds_tell_payer after insert on public.refunds
  for each row execute function public.refunds_tell_payer();

-- A payment that is no longer being waited for stops being "open". Money that
-- still arrives for it is applied all the same.
create function public.dates_close_payments() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.payments p set status = 'failed'
  where p.date_id = new.id and p.status in ('created', 'authorized');
  return null;
end $$;
create trigger dates_close_payments after update of status on public.dates
  for each row when (old.status = 'pending_payment' and new.status <> 'pending_payment')
  execute function public.dates_close_payments();

---------------------------------------------------------------------------
-- What a member sees
---------------------------------------------------------------------------
-- What the canceller's own payment for this date would get back now. A payment
-- already on its way back doesn't count.
create or replace function public.refund_due(p_date_id uuid, p_canceller uuid) returns text
language sql stable security definer set search_path = '' as $$
  select case
    when not exists (select 1 from public.payments p
                     where p.date_id = p_date_id and p.user_id = p_canceller
                       and p.purpose = 'date_pass' and p.status = 'captured'
                       and not exists (select 1 from public.refunds r
                                       where r.payment_id = p.id and r.status <> 'failed'))
      then 'not_applicable'
    when coalesce((select s.starts_at - now() > interval '6 hours'
                   from public.dates d join public.venue_slots s on s.id = d.slot_id
                   where d.id = p_date_id), true)
      then 'full'
    else 'none'
  end;
$$;

-- Both journeys in a slot. The other person's is rounded up to a quarter hour:
-- enough to choose a time by, and no finer than the area already on their card.
drop function public.slot_json(uuid, uuid, boolean);
create function public.slot_json(
  p_slot_id uuid, p_viewer uuid, p_available boolean, p_other uuid default null
) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'slot_id', s.id,
    'venue', public.venue_json(v.id),
    'starts_at', s.starts_at,
    'duration_min', s.duration_min,
    'my_travel_minutes',
      (select public.travel_minutes(p.area_id, v.area_id) from public.profiles p
       where p.id = p_viewer),
    'their_travel_minutes',
      (select (ceil(public.travel_minutes(p.area_id, v.area_id) / 15.0) * 15)::int
       from public.profiles p where p.id = p_other),
    'available', p_available)
  from public.venue_slots s join public.venues v on v.id = s.venue_id
  where s.id = p_slot_id;
$$;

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
      else 'mila' end end,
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
      from public.date_checkins c where c.date_id = v_date.id and c.user_id = p_viewer),
    'feedback_given', v_given,
    'created_at', v_date.created_at);
end $$;

create or replace function public.date_options(p_date_id uuid, p_viewer uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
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
    'options', coalesce((
      select jsonb_agg(public.slot_json(s.id, p_viewer, case
          when v_live then s.id = v_date.slot_id
          else v_date.book_by > now() and public.slot_bookable(s.id, v_date.intro_id) end,
          v_other)
        order by s.starts_at, s.id)
      from public.venue_slots s
      where s.id = any (v_date.offered_slot_ids)), '[]'::jsonb));
end $$;

---------------------------------------------------------------------------
-- Receipts and partner shares
---------------------------------------------------------------------------
-- MILA/26-27/000123. The counter row is locked until the payment that took the
-- number commits, so there are no gaps.
create function public.next_receipt_number(p_now timestamptz default now()) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_local timestamp := p_now at time zone 'Asia/Kolkata';
  v_year int := extract(year from v_local)::int
    - case when extract(month from v_local) < 4 then 1 else 0 end;
  v_fy text := lpad((v_year % 100)::text, 2, '0') || '-' || lpad(((v_year + 1) % 100)::text, 2, '0');
  v_next int;
begin
  insert into public.receipt_counters as c (fy, last) values (v_fy, 1)
  on conflict (fy) do update set last = c.last + 1
  returning c.last into v_next;
  return 'MILA/' || v_fy || '/' || lpad(v_next::text, 6, '0');
end $$;

create function public.format_rupees(p_paise bigint) returns text
language sql immutable set search_path = '' as $$
  select '₹' || (p_paise / 100)::text || '.' || lpad((p_paise % 100)::text, 2, '0');
$$;

-- By email only: members' receipts are always listed in the app too. Headed
-- "Tax invoice" with the tax split once a GSTIN is configured.
create function public.send_receipt(p_payment_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_row public.payments;
  v_gstin text := coalesce(public.cfg('gstin') #>> '{}', '');
  v_rate int := coalesce((public.cfg('gst_rate_bps') #>> '{}')::int, 0);
  v_taxable bigint;
  v_details text := '';
begin
  select * into v_row from public.payments p where p.id = p_payment_id;
  if v_row.user_id is null then
    return;
  end if;
  if v_gstin <> '' then
    v_taxable := round(v_row.amount_paise * 10000.0 / (10000 + v_rate));
    v_details := 'Taxable value ' || public.format_rupees(v_taxable) || ', GST at '
      || rtrim(rtrim(to_char(v_rate / 100.0, 'FM990.99'), '0'), '.') || '%: '
      || public.format_rupees(v_row.amount_paise - v_taxable) || '. GSTIN ' || v_gstin || '.';
  end if;
  perform public.enqueue_notification(v_row.user_id, 'payment_receipt',
    jsonb_build_object(
      'heading', case when v_gstin <> '' then 'Tax invoice' else 'Receipt' end,
      'receipt_number', v_row.invoice_number,
      'amount', public.format_rupees(v_row.amount_paise),
      'paid_on', to_char(now() at time zone 'Asia/Kolkata', 'FMDD Mon YYYY'),
      'details', v_details,
      'dedupe', v_row.id::text),
    'email', now(), true);
end $$;

-- The share of the partner who brought this member, rounded down to the paisa.
create function public.add_share(p_payment_id uuid) returns void
language sql security definer set search_path = '' as $$
  insert into public.partner_ledger (partner_id, payment_id, amount_paise)
  select pm.partner_id, y.id, (y.amount_paise::bigint * p.share_bps / 10000)::int
  from public.payments y
  join public.partner_members pm on pm.user_id = y.user_id and pm.share_until > now()
  join public.partners p on p.id = pm.partner_id and p.is_active
  where y.id = p_payment_id and y.amount_paise::bigint * p.share_bps / 10000 > 0
  on conflict (payment_id) where refund_id is null do nothing;
$$;

-- Takes back the part of a share that a processed refund undoes. Worked from
-- the total refunded so far, so partial refunds add up without rounding drift.
create function public.reverse_share(p_refund_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_payment public.payments;
  v_share record;
  v_refunded bigint;
  v_taken bigint;
  v_line bigint;
begin
  select y.* into v_payment from public.payments y
  join public.refunds r on r.payment_id = y.id where r.id = p_refund_id;
  select l.partner_id, l.amount_paise into v_share from public.partner_ledger l
  where l.payment_id = v_payment.id and l.refund_id is null;
  if not found or v_payment.amount_paise = 0 then
    return;
  end if;
  select coalesce(sum(r.amount_paise), 0) into v_refunded from public.refunds r
  where r.payment_id = v_payment.id and r.status = 'processed';
  select coalesce(-sum(l.amount_paise), 0) into v_taken from public.partner_ledger l
  where l.payment_id = v_payment.id and l.refund_id is not null;
  v_line := v_share.amount_paise::bigint * least(v_refunded, v_payment.amount_paise)
    / v_payment.amount_paise - v_taken;
  if v_line > 0 then
    insert into public.partner_ledger (partner_id, payment_id, refund_id, amount_paise)
    values (v_share.partner_id, v_payment.id, p_refund_id, -v_line)
    on conflict (refund_id) where refund_id is not null do nothing;
  end if;
end $$;

---------------------------------------------------------------------------
-- Applying what Razorpay says
---------------------------------------------------------------------------
-- Locks, in order, everything a payment can change.
create function public.lock_payment(p_payment_id uuid) returns public.payments
language plpgsql security definer set search_path = '' as $$
declare
  v_row public.payments;
  v_intro uuid;
begin
  select * into v_row from public.payments p where p.id = p_payment_id;
  if v_row.date_id is not null then
    select d.intro_id into v_intro from public.dates d where d.id = v_row.date_id;
    perform 1 from public.introductions i where i.id = v_intro for update;
    perform 1 from public.dates d where d.id = v_row.date_id for update;
    perform 1 from public.venue_slots s where s.id = v_row.slot_id for update;
  end if;
  select * into v_row from public.payments p where p.id = p_payment_id for update;
  return v_row;
end $$;

-- Puts newly received money on its date. 'booked', or why it goes back.
create function public.book_paid_date(p_payment_id uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_row public.payments;
  v_date public.dates;
  v_intro public.introductions;
  v_slot public.venue_slots;
begin
  select * into v_row from public.payments p where p.id = p_payment_id;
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

create function public.apply_capture(p_pay jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_pid text := p_pay ->> 'id';
  v_order text := p_pay ->> 'order_id';
  v_amount bigint := (p_pay ->> 'amount')::bigint;
  v_id uuid;
  v_row public.payments;
  v_outcome text;
begin
  if v_pid is null then
    return 'ignored';
  end if;
  select p.id into v_id from public.payments p where p.razorpay_payment_id = v_pid;
  if v_id is null then
    select p.id into v_id from public.payments p where p.razorpay_order_id = v_order;
  end if;
  if v_id is null then
    perform public.raise_alert('payment_unknown', 'warn', 'payment_unknown:' || v_pid,
      'Razorpay reports a payment that matches no order here.',
      jsonb_build_object('razorpay_payment_id', v_pid));
    return 'unknown_order';
  end if;
  v_row := public.lock_payment(v_id);

  if v_row.status in ('captured', 'refunded', 'partially_refunded') then
    if v_row.razorpay_payment_id = v_pid then
      return 'already';
    end if;
    -- A second payment on the same order: a row of its own, sent straight back.
    insert into public.payments (user_id, date_id, event_id, purpose, amount_paise,
      razorpay_payment_id, status, idempotency_key, slot_id, invoice_number, raw)
    values (v_row.user_id, v_row.date_id, v_row.event_id, v_row.purpose, v_amount,
      v_pid, 'captured', 'duplicate:' || v_pid, v_row.slot_id, public.next_receipt_number(), p_pay)
    on conflict (razorpay_payment_id) do nothing
    returning id into v_id;
    if v_id is null then
      return 'already';
    end if;
    insert into public.refunds (payment_id, amount_paise, reason)
    values (v_id, v_amount, 'duplicate_payment');
    perform public.send_receipt(v_id);
    return 'duplicate_payment';
  end if;

  if v_amount is distinct from v_row.amount_paise or p_pay ->> 'currency' is distinct from 'INR'
  then
    update public.payments p set problem = 'amount_mismatch', razorpay_payment_id = v_pid,
      raw = p_pay
    where p.id = v_row.id;
    perform public.raise_alert('payment_amount_mismatch', 'p0', 'payment:' || v_row.id,
      'A payment does not match its order and was not booked. Check it in Razorpay.',
      jsonb_build_object('payment_id', v_row.id, 'razorpay_payment_id', v_pid));
    return 'amount_mismatch';
  end if;

  update public.payments p set status = 'captured', razorpay_payment_id = v_pid,
    razorpay_order_id = coalesce(p.razorpay_order_id, v_order), problem = null,
    invoice_number = public.next_receipt_number(), raw = p_pay
  where p.id = v_row.id;
  v_outcome := public.book_paid_date(v_row.id);
  if v_outcome = 'booked' then
    perform public.add_share(v_row.id);
  else
    insert into public.refunds (payment_id, amount_paise, reason)
    values (v_row.id, v_row.amount_paise, v_outcome);
  end if;
  perform public.send_receipt(v_row.id);
  return v_outcome;
end $$;

create function public.apply_refund(p_refund jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_rid text := p_refund ->> 'id';
  v_amount bigint := (p_refund ->> 'amount')::bigint;
  v_status text := case p_refund ->> 'status'
    when 'processed' then 'processed' when 'failed' then 'failed' else 'pending' end;
  v_ref text := coalesce(p_refund #>> '{notes,refund_id}', p_refund ->> 'receipt');
  v_mine uuid;
  v_payment_id uuid;
  v_payment public.payments;
  v_refund public.refunds;
  v_adopted boolean := false;
  v_held bigint;
begin
  if v_rid is null then
    return 'ignored';
  end if;
  if v_ref ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    v_mine := v_ref::uuid;
  end if;
  select r.payment_id into v_payment_id from public.refunds r where r.razorpay_refund_id = v_rid;
  if v_payment_id is null then
    select p.id into v_payment_id from public.payments p
    where p.razorpay_payment_id = p_refund ->> 'payment_id';
  end if;
  if v_payment_id is null then
    return 'unknown_payment';
  end if;
  v_payment := public.lock_payment(v_payment_id);
  if v_payment.status not in ('captured', 'partially_refunded', 'refunded') then
    return 'unknown_payment';
  end if;

  select * into v_refund from public.refunds r where r.razorpay_refund_id = v_rid;
  if v_refund.id is null then
    -- Ours, sent but not yet recorded; or the same amount made by hand in
    -- Razorpay while ours was still waiting.
    select * into v_refund from public.refunds r
    where r.payment_id = v_payment.id and r.razorpay_refund_id is null
      and (r.id = v_mine
           or (v_mine is null and r.status = 'pending' and r.amount_paise = v_amount))
    order by r.created_at, r.id limit 1;
    if v_refund.id is not null then
      v_adopted := true;
      update public.refunds r set razorpay_refund_id = v_rid, claimed_at = null
      where r.id = v_refund.id;
    else
      -- Made outside the app. What of ours is unsent and no longer fits gives way.
      if v_status = 'failed' then
        return 'ignored';
      end if;
      select coalesce(sum(r.amount_paise), 0) into v_held from public.refunds r
      where r.payment_id = v_payment.id and r.status <> 'failed';
      if v_held + v_amount > v_payment.amount_paise then
        update public.refunds r set status = 'failed', last_error = 'superseded'
        where r.payment_id = v_payment.id and r.razorpay_refund_id is null
          and r.status = 'pending';
        select coalesce(sum(r.amount_paise), 0) into v_held from public.refunds r
        where r.payment_id = v_payment.id and r.status <> 'failed';
      end if;
      if v_amount <= 0 or v_held + v_amount > v_payment.amount_paise then
        perform public.raise_alert('refund_mismatch', 'p0', 'refund_mismatch:' || v_rid,
          'Razorpay reports refunds adding up to more than was paid.',
          jsonb_build_object('payment_id', v_payment.id, 'razorpay_refund_id', v_rid));
        return 'refund_mismatch';
      end if;
      insert into public.refunds (payment_id, amount_paise, reason, razorpay_refund_id)
      values (v_payment.id, v_amount, 'support', v_rid)
      returning * into v_refund;
    end if;
  end if;

  -- One we had given up on turns out to exist.
  if v_adopted and v_refund.status = 'failed' and v_status <> 'failed' then
    update public.refunds r set status = 'pending', last_error = null where r.id = v_refund.id;
    v_refund.status := 'pending';
  end if;

  -- A refund only moves forward, however the news is ordered.
  if v_status = 'processed' and v_refund.status <> 'processed' then
    update public.refunds r set status = 'processed', processed_at = now(), last_error = null
    where r.id = v_refund.id;
    update public.payments p set status = case
      when (select coalesce(sum(r.amount_paise), 0) from public.refunds r
            where r.payment_id = p.id and r.status = 'processed') >= p.amount_paise
        then 'refunded' else 'partially_refunded' end::public.payment_status
    where p.id = v_payment.id;
    perform public.reverse_share(v_refund.id);
  elsif v_status = 'failed' and v_refund.status = 'pending' then
    update public.refunds r set status = 'failed', last_error = 'refused' where r.id = v_refund.id;
    perform public.raise_alert('refund_failed', 'p0', 'refund:' || v_refund.id,
      'A refund failed. Refund it by hand in Razorpay.',
      jsonb_build_object('refund_id', v_refund.id, 'payment_id', v_payment.id));
  end if;
  return 'applied';
end $$;

-- The one way money is recorded. p_event is {"payment": entity?, "refund":
-- entity?}, as Razorpay sends them. A refund that comes with its payment has
-- the payment applied first, so the order of deliveries doesn't matter.
create function public.apply_payment_event(p_event jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_pay jsonb := p_event -> 'payment';
  v_refund jsonb := p_event -> 'refund';
  v_result text := 'ignored';
begin
  if jsonb_typeof(v_pay) = 'object' then
    if v_pay ->> 'status' in ('captured', 'refunded') then
      v_result := public.apply_capture(v_pay);
    elsif v_pay ->> 'status' = 'authorized' then
      update public.payments p set status = 'authorized'
      where p.razorpay_order_id = v_pay ->> 'order_id' and p.status = 'created';
    end if;
  end if;
  if jsonb_typeof(v_refund) = 'object' then
    v_result := public.apply_refund(v_refund);
  end if;
  return v_result;
end $$;
grant execute on function public.apply_payment_event(jsonb) to service_role;

-- A webhook delivery: stored first, then applied. A repeat of one already
-- applied does nothing; one that failed to apply is tried again.
create function public.record_payment_event(p_event_id text, p_event jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_applied timestamptz;
  v_result text;
begin
  insert into public.payment_events (provider_event_id, type, payload)
  values (p_event_id, left(coalesce(p_event ->> 'event', 'unknown'), 80), p_event)
  on conflict (provider_event_id) do nothing;
  select e.applied_at into v_applied from public.payment_events e
  where e.provider_event_id = p_event_id for update;
  if v_applied is not null then
    return 'duplicate';
  end if;
  begin
    v_result := public.apply_payment_event(jsonb_build_object(
      'payment', p_event #> '{payload,payment,entity}',
      'refund', p_event #> '{payload,refund,entity}'));
    update public.payment_events e set applied_at = now(), error = case
      when v_result in ('unknown_order', 'unknown_payment', 'amount_mismatch', 'refund_mismatch')
        then v_result end
    where e.provider_event_id = p_event_id;
  exception when others then
    update public.payment_events e set error = left(sqlstate || ' ' || sqlerrm, 500)
    where e.provider_event_id = p_event_id;
    perform public.raise_alert('payment_event_failed', 'p0', 'payment_event:' || p_event_id,
      'A payment notice from Razorpay could not be applied.',
      jsonb_build_object('event_id', p_event_id));
    v_result := 'error';
  end;
  return v_result;
end $$;
grant execute on function public.record_payment_event(text, jsonb) to service_role;

---------------------------------------------------------------------------
-- What the functions ask for (service role only)
---------------------------------------------------------------------------
create function public.report_payment_keys(p_present boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  update public.app_config set value = to_jsonb(coalesce(p_present, false))
  where key = 'payments_keys_present' and value <> to_jsonb(coalesce(p_present, false));
  if coalesce(p_present, false)
     or not coalesce((public.cfg('payments_enabled') #>> '{}')::boolean, false) then
    perform public.resolve_alert('payments-keys');
  else
    perform public.raise_alert('payments_keys_missing', 'warn', 'payments-keys',
      'Payments are switched on but the Razorpay keys are not set, so nobody is charged.');
  end if;
end $$;
grant execute on function public.report_payment_keys(boolean) to service_role;

-- The member's open payment for this date, made if there is none. The caller
-- creates the Razorpay order when order_id is null.
create function public.start_date_payment(p_user_id uuid, p_date_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_date public.dates;
  v_payment public.payments;
  v_other uuid;
  v_start timestamptz;
begin
  v_date := public.lock_my_date(p_date_id, p_user_id);
  if not public.payments_on() then
    raise exception using errcode = 'P0001', message = 'payments_unavailable',
      detail = 'Payments are not available right now.';
  end if;
  if exists (select 1 from public.payments p
             where p.date_id = v_date.id and p.user_id = p_user_id and p.status = 'captured'
               and not exists (select 1 from public.refunds r
                               where r.payment_id = p.id and r.status <> 'failed')) then
    raise exception using errcode = 'P0001', message = 'already_paid',
      detail = 'You''ve already paid for this date.';
  end if;
  if v_date.status <> 'pending_payment' then
    if v_date.status = 'pending_slot' and exists (
        select 1 from public.payments p
        where p.date_id = v_date.id and p.user_id = p_user_id and p.pay_by <= now()
          and (p.status = 'failed' or exists (select 1 from public.refunds r
                 where r.payment_id = p.id and r.reason = 'late_payment'))) then
      raise exception using errcode = 'P0001', message = 'hold_expired',
        detail = 'The time to pay ran out. Pick a time again.';
    end if;
    raise exception using errcode = 'P0001', message = 'nothing_to_pay',
      detail = 'There is nothing to pay for this date.';
  end if;
  if v_date.payer_id is distinct from p_user_id then
    raise exception using errcode = 'P0001', message = 'not_payer',
      detail = 'The other person pays for this date.';
  end if;
  if v_date.pay_by <= clock_timestamp() then
    raise exception using errcode = 'P0001', message = 'hold_expired',
      detail = 'The time to pay ran out. Pick a time again.';
  end if;
  v_other := public.other_of_date(v_date.id, p_user_id);
  if not public.member_can_meet(p_user_id) or not public.member_can_meet(v_other)
     or public.pair_is_blocked(p_user_id, v_other) then
    raise exception using errcode = 'P0001', message = 'nothing_to_pay',
      detail = 'This date can''t be booked.';
  end if;

  select * into v_payment from public.payments p
  where p.date_id = v_date.id and p.status in ('created', 'authorized') for update;
  if v_payment.id is null then
    insert into public.payments (user_id, date_id, purpose, amount_paise, status,
      idempotency_key, slot_id, pay_by)
    values (p_user_id, v_date.id, 'date_pass',
      (public.cfg('date_pass_price_paise') #>> '{}')::int, 'created',
      gen_random_uuid()::text, v_date.slot_id, v_date.pay_by)
    returning * into v_payment;
  end if;
  select s.starts_at into v_start from public.venue_slots s where s.id = v_date.slot_id;
  return jsonb_build_object(
    'payment_id', v_payment.id,
    'order_id', v_payment.razorpay_order_id,
    'amount_paise', v_payment.amount_paise,
    'pay_by', v_date.pay_by,
    'date_id', v_date.id,
    'description', 'Date pass, ' || public.format_when(v_start),
    'contact', (select d.phone_e164 from public.private_details d where d.user_id = p_user_id),
    'email', coalesce(
      (select d.email::text from public.private_details d where d.user_id = p_user_id),
      (select u.email::text from auth.users u where u.id = p_user_id)));
end $$;
grant execute on function public.start_date_payment(uuid, uuid) to service_role;

-- Keeps the first order made for a payment and says which that is.
create function public.record_payment_order(p_payment_id uuid, p_order_id text) returns text
language sql security definer set search_path = '' as $$
  update public.payments p set razorpay_order_id = p_order_id, order_created_at = now()
  where p.id = p_payment_id and p.razorpay_order_id is null;
  select p.razorpay_order_id from public.payments p where p.id = p_payment_id;
$$;
grant execute on function public.record_payment_order(uuid, text) to service_role;

-- Orders to ask Razorpay about, in case a webhook never came: from three
-- minutes old, every five minutes, for a day.
create function public.claim_payment_checks(p_limit int default 50, p_now timestamptz default now())
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_claimed jsonb;
begin
  with due as (
    select p.id from public.payments p
    where p.purpose = 'date_pass' and p.status in ('created', 'authorized', 'failed')
      and p.problem is null
      and p.created_at > p_now - interval '24 hours'
      and coalesce(p.order_created_at, p.created_at) <= p_now - interval '3 minutes'
      and (p.checked_at is null or p.checked_at <= p_now - interval '4 minutes')
    order by p.checked_at nulls first, p.created_at
    limit least(greatest(coalesce(p_limit, 50), 1), 200)
    for update skip locked
  ), claimed as (
    update public.payments p set checked_at = p_now from due where p.id = due.id returning p.*
  )
  select jsonb_agg(jsonb_build_object('payment_id', c.id, 'order_id', c.razorpay_order_id)
                   order by c.created_at, c.id)
  into v_claimed from claimed c;
  return coalesce(v_claimed, '[]'::jsonb);
end $$;
grant execute on function public.claim_payment_checks(int, timestamptz) to service_role;

-- Refunds Razorpay has but hasn't finished.
create function public.claim_refund_checks(p_limit int default 50, p_now timestamptz default now())
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_claimed jsonb;
  v_row record;
begin
  for v_row in
    select r.id from public.refunds r
    where r.status = 'pending' and r.created_at < p_now - interval '48 hours'
  loop
    perform public.raise_alert('refund_stuck', 'warn', 'refund_stuck:' || v_row.id,
      'A refund has not completed after two days. Check it in Razorpay.',
      jsonb_build_object('refund_id', v_row.id));
  end loop;
  with due as (
    select r.id from public.refunds r
    where r.status = 'pending' and r.razorpay_refund_id is not null
      and (r.checked_at is null or r.checked_at <= p_now - interval '4 minutes')
    order by r.checked_at nulls first, r.created_at
    limit least(greatest(coalesce(p_limit, 50), 1), 200)
    for update skip locked
  ), claimed as (
    update public.refunds r set checked_at = p_now from due where r.id = due.id returning r.*
  )
  select jsonb_agg(jsonb_build_object('refund_id', c.id,
                                      'razorpay_refund_id', c.razorpay_refund_id)
                   order by c.created_at, c.id)
  into v_claimed from claimed c;
  return coalesce(v_claimed, '[]'::jsonb);
end $$;
grant execute on function public.claim_refund_checks(int, timestamptz) to service_role;

-- Refunds still to be sent. A claim is a two-minute lease.
create function public.claim_refunds(p_limit int default 20) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_claimed jsonb;
begin
  with due as (
    select r.id from public.refunds r
    join public.payments p on p.id = r.payment_id and p.razorpay_payment_id is not null
    where r.status = 'pending' and r.razorpay_refund_id is null
      and (r.next_attempt_at is null or r.next_attempt_at <= now())
      and (r.claimed_at is null or r.claimed_at < now() - interval '2 minutes')
    order by r.created_at, r.id
    limit least(greatest(coalesce(p_limit, 20), 1), 100)
    for update of r skip locked
  ), claimed as (
    update public.refunds r set claimed_at = now(), attempts = r.attempts + 1
    from due where r.id = due.id returning r.*
  )
  select jsonb_agg(jsonb_build_object(
    'refund_id', c.id, 'amount_paise', c.amount_paise, 'payment_id', p.id,
    'razorpay_payment_id', p.razorpay_payment_id, 'attempts', c.attempts)
    order by c.created_at, c.id)
  into v_claimed
  from claimed c join public.payments p on p.id = c.payment_id;
  return coalesce(v_claimed, '[]'::jsonb);
end $$;
grant execute on function public.claim_refunds(int) to service_role;

-- A send that did not work. p_final: Razorpay refused it for good.
create function public.record_refund_failure(
  p_refund_id uuid, p_error text, p_final boolean default false
) returns void
language plpgsql security definer set search_path = '' as $$
declare v_refund public.refunds;
begin
  update public.refunds r set
    status = case when p_final then 'failed' else r.status end,
    last_error = left(p_error, 300), claimed_at = null,
    next_attempt_at = now() + (array[1, 5, 15, 60])[least(greatest(r.attempts, 1), 4)]
      * interval '1 minute'
  where r.id = p_refund_id and r.status = 'pending' and r.razorpay_refund_id is null
  returning * into v_refund;
  if v_refund.id is null then
    return;
  end if;
  if p_final then
    perform public.raise_alert('refund_failed', 'p0', 'refund:' || v_refund.id,
      'Razorpay refused a refund. Refund it by hand.',
      jsonb_build_object('refund_id', v_refund.id, 'payment_id', v_refund.payment_id));
  elsif v_refund.attempts >= 6 then
    perform public.raise_alert('refund_retrying', 'warn', 'refund_retrying:' || v_refund.id,
      'A refund keeps failing to send.', jsonb_build_object('refund_id', v_refund.id));
  end if;
end $$;
grant execute on function public.record_refund_failure(uuid, text, boolean) to service_role;

---------------------------------------------------------------------------
-- Staff
---------------------------------------------------------------------------
create function public.admin_refund(payment_id uuid, amount_paise int, note text)
returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'support']::public.staff_role[]);
  v_id uuid := admin_refund.payment_id;
  v_amount int := admin_refund.amount_paise;
  v_note text := nullif(btrim(coalesce(admin_refund.note, '')), '');
  v_payment public.payments;
  v_held bigint;
  v_refund uuid;
begin
  if v_note is null or char_length(v_note) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'note_required',
      detail = 'Say why, in 5 to 500 characters.';
  end if;
  if not exists (select 1 from public.payments p where p.id = v_id) then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such payment.';
  end if;
  v_payment := public.lock_payment(v_id);
  if v_payment.status not in ('captured', 'partially_refunded')
     or v_payment.razorpay_payment_id is null then
    raise exception using errcode = 'P0001', message = 'not_captured',
      detail = 'There is no money to return on this payment.';
  end if;
  select coalesce(sum(r.amount_paise), 0) into v_held from public.refunds r
  where r.payment_id = v_id and r.status <> 'failed';
  if v_amount is null or v_amount <= 0 or v_held + v_amount > v_payment.amount_paise then
    raise exception using errcode = 'P0001', message = 'too_much',
      detail = 'Refund between 1 paisa and what has not been refunded yet.';
  end if;
  insert into public.refunds (payment_id, amount_paise, reason, note, created_by)
  values (v_id, v_amount,
    case when exists (select 1 from public.feedback f
                      where f.date_id = v_payment.date_id and f.user_id = v_payment.user_id
                        and f.no_show_outcome = 'disputed') then 'no_show' else 'support' end,
    v_note, v_staff)
  returning id into v_refund;
  perform public.audit('staff', 'payment_refund', 'payment', v_id::text,
    jsonb_build_object('refund_id', v_refund, 'amount_paise', v_amount, 'note', v_note));
  return jsonb_build_object('refund_id', v_refund, 'status', 'pending');
end $$;
grant execute on function public.admin_refund(uuid, int, text) to authenticated;

create function public.admin_payment_json(p_payment public.payments) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'payment_id', p_payment.id,
    'user', (select jsonb_build_object('id', p.id, 'first_name', p.first_name)
             from public.profiles p where p.id = p_payment.user_id),
    'date_id', p_payment.date_id,
    'purpose', p_payment.purpose,
    'amount_paise', p_payment.amount_paise,
    'currency', 'INR',
    'status', p_payment.status,
    'receipt_number', p_payment.invoice_number,
    'problem', p_payment.problem,
    'razorpay_order_id', p_payment.razorpay_order_id,
    'razorpay_payment_id', p_payment.razorpay_payment_id,
    'created_at', p_payment.created_at,
    'refundable_paise', case
      when p_payment.status in ('captured', 'partially_refunded')
        and p_payment.razorpay_payment_id is not null then
        p_payment.amount_paise - coalesce((select sum(r.amount_paise) from public.refunds r
          where r.payment_id = p_payment.id and r.status <> 'failed'), 0)
      else 0 end,
    'refunds', coalesce((
      select jsonb_agg(jsonb_build_object('refund_id', r.id, 'amount_paise', r.amount_paise,
               'reason', r.reason, 'status', r.status, 'note', r.note,
               'created_at', r.created_at) order by r.created_at, r.id)
      from public.refunds r where r.payment_id = p_payment.id), '[]'::jsonb));
$$;

-- The last 200. status: a payment status, or 'problem' for what needs a person.
create function public.admin_payments(status text default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare v_status text := admin_payments.status;
begin
  perform public.require_staff(array['owner', 'support']::public.staff_role[]);
  if v_status is not null and v_status <> 'problem' and v_status <> all (
      enum_range(null::public.payment_status)::text[]) then
    raise exception using errcode = 'P0001', message = 'invalid_status',
      detail = 'Choose a payment status, or problem.';
  end if;
  return coalesce((
    select jsonb_agg(public.admin_payment_json(y) order by y.created_at desc, y.id)
    from (
      select p.* from public.payments p
      where v_status is null
        or (v_status <> 'problem' and p.status::text = v_status)
        or (v_status = 'problem' and (p.problem is not null or exists (
              select 1 from public.refunds r where r.payment_id = p.id
                and (r.status = 'failed' and r.last_error is distinct from 'superseded'
                     or r.status = 'pending' and r.created_at < now() - interval '1 day'))))
      order by p.created_at desc, p.id limit 200) as y), '[]'::jsonb);
end $$;
grant execute on function public.admin_payments(text) to authenticated;

-- A disputed no-show is settled with money too, so the report shows what the
-- person who made the claim paid.
create or replace function public.admin_report(report_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_report public.reports;
begin
  perform public.require_staff(array['owner', 'safety']::public.staff_role[]);
  select * into v_report from public.reports r where r.id = admin_report.report_id;
  if v_report.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such report.';
  end if;
  perform public.audit('staff', 'report_viewed', 'report', v_report.id::text);
  return public.safety_report_item(v_report) || jsonb_build_object(
    'resolution', v_report.resolution,
    'claimant_payment', case when v_report.category = 'no_show' then (
      select jsonb_build_object('payment_id', p.id, 'amount_paise', p.amount_paise,
        'status', p.status, 'refundable_paise',
        public.admin_payment_json(p) -> 'refundable_paise')
      from public.payments p
      where p.date_id = v_report.context_id and p.user_id = v_report.reporter_id
        and p.status in ('captured', 'partially_refunded', 'refunded')
      order by p.created_at desc limit 1) end,
    'evidence', coalesce((
      select jsonb_build_object('messages', e.messages, 'profile', e.profile)
      from public.report_evidence e where e.report_id = v_report.id),
      jsonb_build_object('messages', '[]'::jsonb, 'profile', '{}'::jsonb)),
    'history', coalesce((
      select jsonb_agg(jsonb_build_object('id', r.id, 'category', r.category,
               'priority', r.priority, 'status', r.status, 'created_at', r.created_at,
               'resolution', r.resolution) order by r.created_at desc)
      from public.reports r
      where r.reported_id = v_report.reported_id and r.id <> v_report.id), '[]'::jsonb),
    'other_dates', coalesce((
      select jsonb_agg(jsonb_build_object('date_id', d.id, 'starts_at', s.starts_at,
               'venue_name', v.name, 'status', d.status,
               'with', jsonb_build_object('id', o.id, 'first_name', o.first_name))
               order by s.starts_at)
      from public.introductions i
      join public.dates d on d.intro_id = i.id and d.status in ('pending_payment', 'booked')
      join public.venue_slots s on s.id = d.slot_id and s.starts_at > now()
      join public.venues v on v.id = s.venue_id
      join public.profiles o
        on o.id = case when i.a_id = v_report.reported_id then i.b_id else i.a_id end
      where v_report.reported_id in (i.a_id, i.b_id)), '[]'::jsonb));
end $$;

---------------------------------------------------------------------------
-- Scheduled calls
---------------------------------------------------------------------------
-- Also how the database learns whether the keys are there, so it runs while
-- payments are switched on even with nothing to check.
select cron.schedule('payments-reconcile', '*/5 * * * *', $$
  select public.invoke_edge_function('payments-reconcile')
  where coalesce((public.cfg('payments_enabled') #>> '{}')::boolean, false)
     or coalesce((public.cfg('payments_keys_present') #>> '{}')::boolean, false)
     or exists (select 1 from public.payments where status in ('created', 'authorized'))
     or exists (select 1 from public.refunds where status = 'pending')
$$);
select cron.schedule('refunds-send', '* * * * *', $$
  select public.invoke_edge_function('refunds-send')
  where exists (select 1 from public.refunds
                where status = 'pending' and razorpay_refund_id is null
                  and (next_attempt_at is null or next_attempt_at <= now()))
$$);
