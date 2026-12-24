-- WP4: the date pass through Razorpay, its refunds, receipts and partner shares.
begin;
select no_plan();

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
create function pg_temp.area(p_name text) returns uuid language sql as $$
  select id from public.areas where city_code = 'blr' and name = p_name;
$$;

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

create function pg_temp.member(p_phone text, p_name text, p_gender public.gender)
returns uuid language plpgsql as $$
declare v_id uuid := tests.create_member(p_phone, 'active', p_gender);
begin
  update public.profiles set first_name = p_name, area_id = pg_temp.area('Indiranagar'),
    interested_in = array[case p_gender when 'woman' then 'man' else 'woman' end]::public.gender[]
  where id = v_id;
  return v_id;
end $$;

create function pg_temp.call(p_user uuid, p_sql text) returns jsonb language plpgsql as $$
declare v_result jsonb;
begin
  perform tests.authenticate(p_user);
  execute p_sql into v_result;
  perform tests.as_postgres();
  return v_result;
end $$;

create function pg_temp.card(p_user uuid, p_date uuid) returns jsonb language sql as $$
  select pg_temp.call(p_user, format('select public.get_date(%L)', p_date));
$$;

create function pg_temp.book(p_user uuid, p_date uuid, p_slot uuid) returns jsonb
language sql as $$
  select pg_temp.call(p_user, format('select public.book_date(%L, %L)', p_date, p_slot));
$$;

create function pg_temp.refused(p_user uuid, p_sql text, p_code text, p_what text)
returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(p_user);
  v_out := throws_ok(p_sql, 'P0001', p_code, p_what);
  perform tests.as_postgres();
  return v_out;
end $$;

-- A woman and a man who both said yes, both on the same free time, the man
-- asked to pay. Each scene has its own people and its own day and hour.
create function pg_temp.scene(p_name text, p_no int, p_capacity int default 1)
returns void language plpgsql as $$
declare
  v_woman uuid := pg_temp.member('+9198000021' || lpad(p_no::text, 2, '0'), 'Wo' || p_no, 'woman');
  v_man uuid := pg_temp.member('+9198000022' || lpad(p_no::text, 2, '0'), 'Ma' || p_no, 'man');
  v_intro uuid;
  v_date uuid;
  v_slot uuid;
begin
  insert into public.venue_slots (venue_id, starts_at, capacity)
  values (pg_temp.t('venue'),
    ((now() at time zone 'Asia/Kolkata')::date + 2 + (p_no % 5) + time '10:00'
      + (p_no / 5) * interval '1 hour') at time zone 'Asia/Kolkata', p_capacity)
  returning id into v_slot;
  v_intro := tests.create_intro(v_woman, v_man, 'mutual');
  update public.introductions set mutual_at = now() where id = v_intro;
  v_date := public.create_date(v_intro);
  update public.dates set offered_slot_ids = array[v_slot] where id = v_date;
  perform pg_temp.book(v_woman, v_date, v_slot);
  perform pg_temp.book(v_man, v_date, v_slot);
  perform set_config('t.' || p_name || '_w', v_woman::text, true);
  perform set_config('t.' || p_name || '_m', v_man::text, true);
  perform set_config('t.' || p_name || '_d', v_date::text, true);
  perform set_config('t.' || p_name || '_s', v_slot::text, true);
end $$;

-- What payments-create-order does.
create function pg_temp.order(p_user uuid, p_date uuid, p_order text) returns uuid
language plpgsql as $$
declare v_payment uuid := (public.start_date_payment(p_user, p_date) ->> 'payment_id')::uuid;
begin
  perform public.record_payment_order(v_payment, p_order);
  return v_payment;
end $$;

create function pg_temp.pay(p_order text, p_pay text, p_amount int default 39900,
  p_status text default 'captured') returns jsonb language sql as $$
  select jsonb_build_object('id', p_pay, 'entity', 'payment', 'order_id', p_order,
    'amount', p_amount, 'currency', 'INR', 'status', p_status,
    'captured', p_status in ('captured', 'refunded'));
$$;

create function pg_temp.rfnd(p_id text, p_pay text, p_amount int, p_status text,
  p_ref uuid default null) returns jsonb language sql as $$
  select jsonb_build_object('id', p_id, 'entity', 'refund', 'payment_id', p_pay,
    'amount', p_amount, 'currency', 'INR', 'status', p_status, 'receipt', p_ref,
    'notes', case when p_ref is null then '[]'::jsonb
                  else jsonb_build_object('refund_id', p_ref) end);
$$;

-- A webhook body.
create function pg_temp.event(p_type text, p_payment jsonb, p_refund jsonb default null)
returns jsonb language sql as $$
  select jsonb_build_object('entity', 'event', 'event', p_type, 'payload',
    jsonb_strip_nulls(jsonb_build_object(
      'payment', case when p_payment is not null then jsonb_build_object('entity', p_payment) end,
      'refund', case when p_refund is not null then jsonb_build_object('entity', p_refund) end)));
$$;

create function pg_temp.state(p_date uuid) returns text language sql as $$
  select concat_ws('|', d.status::text,
    (select string_agg(concat_ws(':', p.status::text, p.amount_paise::text,
       coalesce((select string_agg(r.reason || '/' || r.status || '/' || r.amount_paise, ','
                                   order by r.reason, r.amount_paise)
                 from public.refunds r where r.payment_id = p.id), '-'),
       coalesce((select sum(l.amount_paise)::text from public.partner_ledger l
                 where l.payment_id = p.id), '0')), ';' order by p.amount_paise, p.status)
     from public.payments p where p.date_id = d.id))
  from public.dates d where d.id = p_date;
$$;

-- Asked for while acting as a client.
grant execute on function pg_temp.t(text) to authenticated;

update public.cities set is_open = true where code = 'blr';
update public.app_config set value = 'true'
where key in ('payments_enabled', 'payments_keys_present');
delete from public.ops_alerts where true;

select set_config('t.owner', tests.create_staff('own140@example.com', 'owner')::text, true);
select set_config('t.support', tests.create_staff('sup140@example.com', 'support')::text, true);
select set_config('t.safety', tests.create_staff('saf140@example.com', 'safety')::text, true);
select set_config('t.reviewer', tests.create_staff('rev140@example.com', 'reviewer')::text, true);
with v as (
  insert into public.venues (name, city_code, area_id, address, is_test)
  values ('Pay Cafe', 'blr', pg_temp.area('Jayanagar'), '1 Pay Road', false)
  returning id
) select set_config('t.venue', id::text, true) from v;
with p as (
  insert into public.partners (name, kind, city_code, contact_email, vetted_at)
  values ('Run Club', 'run_club', 'blr', 'club@example.com', now()) returning id
) select set_config('t.partner', id::text, true) from p;

---------------------------------------------------------------------------
-- The switches: enabled by the owner and keys present, or nobody pays
---------------------------------------------------------------------------
update public.app_config set value = 'false' where key = 'payments_keys_present';
select is(public.get_public_config() #>> '{date_pass,enabled}', 'false',
  'no keys: the public config says there is no date pass');
select ok(not public.payments_on(), 'and nobody pays');
select public.report_payment_keys(false);
select is((select severity from public.ops_alerts where dedupe_key = 'payments-keys'
             and resolved_at is null), 'warn', 'switched on without keys is reported');
select public.report_payment_keys(true);
select ok(public.payments_on(), 'the functions report the keys');
select is(public.get_public_config() #>> '{date_pass,enabled}', 'true', 'and the pass is on');
select is((select count(*)::int from public.ops_alerts where dedupe_key = 'payments-keys'
             and resolved_at is null), 0, 'the alert clears');

---------------------------------------------------------------------------
-- Starting a payment
---------------------------------------------------------------------------
-- On a date of its own: switching off confirms whatever is waiting to be paid for.
select pg_temp.scene('off', 15);
update public.app_config set value = 'false' where key = 'payments_enabled';
select throws_ok(format('select public.start_date_payment(%L, %L)', pg_temp.t('off_m'),
  pg_temp.t('off_d')), 'P0001', 'payments_unavailable', 'switched off');
update public.app_config set value = 'true' where key = 'payments_enabled';

select pg_temp.scene('a', 1);
select is((select status::text from public.dates where id = pg_temp.t('a_d')),
  'pending_payment', 'both picked: he is asked to pay');
select throws_ok(format('select public.start_date_payment(%L, %L)', gen_random_uuid(),
  pg_temp.t('a_d')), 'P0001', 'not_found', 'only for somebody on the date');
select throws_ok(format('select public.start_date_payment(%L, %L)', pg_temp.t('a_w'),
  pg_temp.t('a_d')), 'P0001', 'not_payer', 'she does not pay');
select set_config('t.start', public.start_date_payment(pg_temp.t('a_m'), pg_temp.t('a_d'))::text,
  true);
select is(array[current_setting('t.start')::jsonb ->> 'amount_paise',
  coalesce(current_setting('t.start')::jsonb ->> 'order_id', 'none'),
  current_setting('t.start')::jsonb ->> 'contact'],
  array['39900', 'none', '+919800002201'], 'a payment to make an order for');
select matches(current_setting('t.start')::jsonb ->> 'description',
  '^Date pass, [A-Za-z]+ [0-9:]+ (AM|PM)$', 'says which date');
select is(public.start_date_payment(pg_temp.t('a_m'), pg_temp.t('a_d')) ->> 'payment_id',
  current_setting('t.start')::jsonb ->> 'payment_id', 'a repeat is the same payment');
select is(public.record_payment_order((current_setting('t.start')::jsonb ->> 'payment_id')::uuid,
  'order_a'), 'order_a', 'the order is kept');
select is(public.record_payment_order((current_setting('t.start')::jsonb ->> 'payment_id')::uuid,
  'order_other'), 'order_a', 'only the first one');
select is(pg_temp.card(pg_temp.t('a_m'), pg_temp.t('a_d')) #>> '{payment,status}', 'created',
  'the card shows the open payment');
select throws_ok(format($$insert into public.payments (user_id, date_id, purpose, amount_paise,
  status, idempotency_key) values (%L, %L, 'date_pass', 39900, 'created', 'x')$$,
  pg_temp.t('a_m'), pg_temp.t('a_d')), '23505', null, 'never two open payments for a date');

---------------------------------------------------------------------------
-- The money arrives
---------------------------------------------------------------------------
insert into public.partner_codes (code, partner_id) values ('RUNCLUB1', pg_temp.t('partner'));
insert into public.partner_members (user_id, partner_id, code, share_until)
values (pg_temp.t('a_m'), pg_temp.t('partner'), 'RUNCLUB1', now() + interval '6 months');
select is(public.record_payment_event('ev_a1',
  pg_temp.event('payment.captured', pg_temp.pay('order_a', 'pay_a'))), 'booked', 'booked');
select is((select status::text from public.dates where id = pg_temp.t('a_d')), 'booked',
  'the date is on');
select matches((select invoice_number from public.payments where razorpay_payment_id = 'pay_a'),
  '^MILA/[0-9]{2}-[0-9]{2}/[0-9]{6}$', 'a numbered receipt');
select is((select amount_paise from public.partner_ledger where partner_id = pg_temp.t('partner')),
  9975, 'the partner''s quarter, to the paisa');
select is((select array[title, channel::text] from public.notifications
  where user_id = pg_temp.t('a_m') and kind = 'payment_receipt'),
  array['Receipt ' || (select invoice_number from public.payments
                       where razorpay_payment_id = 'pay_a'), 'email'], 'a receipt by email');
select matches((select body from public.notifications
  where user_id = pg_temp.t('a_m') and kind = 'payment_receipt'), '₹399\.00', 'with the amount');
select is((select count(*)::int from public.notifications
  where kind = 'date_booked' and user_id in (pg_temp.t('a_w'), pg_temp.t('a_m'))), 2,
  'both told');
select set_config('t.before', pg_temp.state(pg_temp.t('a_d')), true);
select is(public.record_payment_event('ev_a1',
  pg_temp.event('payment.captured', pg_temp.pay('order_a', 'pay_a'))), 'duplicate', 'replayed');
select is(public.record_payment_event('ev_a1',
  pg_temp.event('payment.captured', pg_temp.pay('order_a', 'pay_a'))), 'duplicate', 'again');
select is(public.record_payment_event('ev_a2',
  pg_temp.event('order.paid', pg_temp.pay('order_a', 'pay_a'))), 'already', 'another event');
select is(public.apply_payment_event(jsonb_build_object('payment',
  pg_temp.pay('order_a', 'pay_a'))), 'already', 'and reconciliation');
select is(pg_temp.state(pg_temp.t('a_d')), current_setting('t.before'), 'nothing changed');
select throws_ok(format('select public.start_date_payment(%L, %L)', pg_temp.t('a_m'),
  pg_temp.t('a_d')), 'P0001', 'already_paid', 'no second payment');
select is(pg_temp.card(pg_temp.t('a_m'), pg_temp.t('a_d')) #>> '{payment,receipt_number}',
  (select invoice_number from public.payments where razorpay_payment_id = 'pay_a'),
  'the card has the receipt number');

---------------------------------------------------------------------------
-- Receipt numbers: April to March, no gaps
---------------------------------------------------------------------------
select is(public.next_receipt_number('2031-03-31 23:59:00+05:30'), 'MILA/30-31/000001',
  'the end of a financial year');
select is(public.next_receipt_number('2031-03-31 23:59:30+05:30'), 'MILA/30-31/000002',
  'the next number');
select is(public.next_receipt_number('2031-04-01 00:00:00+05:30'), 'MILA/31-32/000001',
  'a new year from April');
select is(public.next_receipt_number('2030-04-01 00:00:00+05:30'), 'MILA/30-31/000003',
  'the old year goes on where it was');

-- With a GSTIN it is a tax invoice with the split.
update public.app_config set value = '"29ABCDE1234F1Z5"' where key = 'gstin';
update public.app_config set value = '1800' where key = 'gst_rate_bps';
select pg_temp.scene('g', 2);
select pg_temp.order(pg_temp.t('g_m'), pg_temp.t('g_d'), 'order_g');
select is(public.apply_payment_event(jsonb_build_object('payment',
  pg_temp.pay('order_g', 'pay_g'))), 'booked', 'paid');
select matches((select title || ' ' || body from public.notifications
  where user_id = pg_temp.t('g_m') and kind = 'payment_receipt'),
  '^Tax invoice MILA/.*₹399\.00.*Taxable value ₹338\.14, GST at 18%: ₹60\.86\. GSTIN 29ABCDE1234F1Z5\.',
  'headed as a tax invoice');
update public.app_config set value = '""' where key = 'gstin';
update public.app_config set value = '0' where key = 'gst_rate_bps';

---------------------------------------------------------------------------
-- Money that does not fit
---------------------------------------------------------------------------
select pg_temp.scene('m', 3);
select pg_temp.order(pg_temp.t('m_m'), pg_temp.t('m_d'), 'order_m');
select is(public.record_payment_event('ev_m',
  pg_temp.event('payment.captured', pg_temp.pay('order_m', 'pay_m', 100))), 'amount_mismatch',
  'the wrong amount');
select is((select array[d.status::text, p.status::text, p.problem] from public.dates d
  join public.payments p on p.date_id = d.id where d.id = pg_temp.t('m_d')),
  array['pending_payment', 'created', 'amount_mismatch'], 'is never booked');
select is((select severity from public.ops_alerts where kind = 'payment_amount_mismatch'), 'p0',
  'and somebody is told');
select is((select error from public.payment_events where provider_event_id = 'ev_m'),
  'amount_mismatch', 'the event says why');
select is(public.apply_payment_event(jsonb_build_object('payment', jsonb_set(
  pg_temp.pay('order_m', 'pay_m2'), '{currency}', '"USD"'))), 'amount_mismatch',
  'the wrong currency too');
select is(public.record_payment_event('ev_u',
  pg_temp.event('payment.captured', pg_temp.pay('order_nobody', 'pay_u'))), 'unknown_order',
  'an order we never made');
select is(public.apply_payment_event(jsonb_build_object('refund',
  pg_temp.rfnd('rfnd_u', 'pay_u', 100, 'processed'))), 'unknown_payment',
  'a refund of money we never saw');
select is(public.apply_payment_event('{"payment": null}'), 'ignored', 'nothing to apply');
select is(public.record_payment_event('ev_f', pg_temp.event('payment.failed',
  pg_temp.pay('order_m', 'pay_f', 39900, 'failed'))), 'ignored',
  'a failed attempt leaves the order open');
select is(public.record_payment_event('ev_bad', '{"event": "payment.captured", "payload":
  {"payment": {"entity": {"id": "pay_x", "status": "captured", "amount": "lots"}}}}'), 'error',
  'something unreadable is kept, not lost');
select ok((select applied_at is null and error like '22P02%' from public.payment_events
  where provider_event_id = 'ev_bad'), 'with the reason');
select is((select severity from public.ops_alerts where kind = 'payment_event_failed'), 'p0',
  'and reported');

---------------------------------------------------------------------------
-- A second payment on one order goes straight back
---------------------------------------------------------------------------
select is(public.apply_payment_event(jsonb_build_object('payment',
  pg_temp.pay('order_a', 'pay_a_again'))), 'duplicate_payment', 'paid twice');
select is((select array[p.status::text, r.reason, r.amount_paise::text, r.status]
  from public.payments p join public.refunds r on r.payment_id = p.id
  where p.razorpay_payment_id = 'pay_a_again'),
  array['captured', 'duplicate_payment', '39900', 'pending'], 'kept and returned');
select is((select status::text from public.dates where id = pg_temp.t('a_d')), 'booked',
  'the date stands');
select is(pg_temp.card(pg_temp.t('a_m'), pg_temp.t('a_d'))
  #>> '{cancel_policy,refund_if_i_cancel_now}', 'full', 'and the first payment still counts');
select is(public.apply_payment_event(jsonb_build_object('payment',
  pg_temp.pay('order_a', 'pay_a_again'))), 'already', 'once');

---------------------------------------------------------------------------
-- Money that arrives after the hold ran out
---------------------------------------------------------------------------
select pg_temp.scene('l', 4);
select pg_temp.order(pg_temp.t('l_m'), pg_temp.t('l_d'), 'order_l');
update public.dates set pay_by = now() - interval '1 minute' where id = pg_temp.t('l_d');
select throws_ok(format('select public.start_date_payment(%L, %L)', pg_temp.t('l_m'),
  pg_temp.t('l_d')), 'P0001', 'hold_expired', 'too late to start');
select public.date_clock();
select is((select array[d.status::text, p.status::text] from public.dates d
  join public.payments p on p.date_id = d.id where d.id = pg_temp.t('l_d')),
  array['pending_slot', 'failed'], 'the hold lapsed and the order is closed');
update public.payments set pay_by = now() - interval '1 minute' where date_id = pg_temp.t('l_d');
select throws_ok(format('select public.start_date_payment(%L, %L)', pg_temp.t('l_m'),
  pg_temp.t('l_d')), 'P0001', 'hold_expired', 'still says why');
select is(public.apply_payment_event(jsonb_build_object('payment',
  pg_temp.pay('order_l', 'pay_l'))), 'booked', 'the time still has room: booked after all');
select is((select array[d.status::text, (d.slot_id = pg_temp.t('l_s'))::text, s.booked::text]
  from public.dates d join public.venue_slots s on s.id = pg_temp.t('l_s')
  where d.id = pg_temp.t('l_d')), array['booked', 'true', '1'], 'on the same time');

select pg_temp.scene('f', 5);
select pg_temp.order(pg_temp.t('f_m'), pg_temp.t('f_d'), 'order_fl');
update public.dates set pay_by = now() - interval '1 minute' where id = pg_temp.t('f_d');
update public.payments set pay_by = now() - interval '1 minute' where date_id = pg_temp.t('f_d');
select public.date_clock();
update public.venue_slots set booked = capacity where id = pg_temp.t('f_s');
select is(public.apply_payment_event(jsonb_build_object('payment',
  pg_temp.pay('order_fl', 'pay_fl'))), 'late_payment', 'the time went: money back');
select is((select array[r.reason, r.status] from public.refunds r
  join public.payments p on p.id = r.payment_id where p.razorpay_payment_id = 'pay_fl'),
  array['late_payment', 'pending'], 'all of it');
select is((select status::text from public.dates where id = pg_temp.t('f_d')), 'pending_slot',
  'and the date is still choosing');
select is((select count(*)::int from public.notifications
  where user_id = pg_temp.t('f_m') and kind = 'payment_refunded'), 1, 'he is told');
select throws_ok(format('select public.start_date_payment(%L, %L)', pg_temp.t('f_m'),
  pg_temp.t('f_d')), 'P0001', 'hold_expired', 'nothing to pay until a new time');

select pg_temp.scene('c', 6);
select pg_temp.order(pg_temp.t('c_m'), pg_temp.t('c_d'), 'order_c');
select pg_temp.call(pg_temp.t('c_w'),
  format('select public.cancel_date(%L, null, ''not_applicable'')', pg_temp.t('c_d')));
select is((select status::text from public.payments where razorpay_order_id = 'order_c'),
  'failed', 'a cancelled date closes its order');
select throws_ok(format('select public.start_date_payment(%L, %L)', pg_temp.t('c_m'),
  pg_temp.t('c_d')), 'P0001', 'nothing_to_pay', 'cancelled: nothing to pay');
select is(public.apply_payment_event(jsonb_build_object('payment',
  pg_temp.pay('order_c', 'pay_c'))), 'late_payment', 'paid anyway: money back');

---------------------------------------------------------------------------
-- Cancelling, and the refund
---------------------------------------------------------------------------
select is(pg_temp.call(pg_temp.t('a_w'),
  format('select public.cancel_date(%L, null, ''not_applicable'')', pg_temp.t('a_d')))
  ->> 'refund', 'not_applicable', 'she cancels');
select is((select array[r.reason, r.status, r.amount_paise::text] from public.refunds r
  join public.payments p on p.id = r.payment_id where p.razorpay_payment_id = 'pay_a'),
  array['cancelled_by_other', 'pending', '39900'], 'he gets all of it back');
select set_config('t.claim', public.claim_refunds(100)::text, true);
select ok((select count(*) = 1 from jsonb_array_elements(current_setting('t.claim')::jsonb) x
  where x ->> 'razorpay_payment_id' = 'pay_a' and x ->> 'amount_paise' = '39900'
    and x ->> 'attempts' = '1'), 'to be sent');
select is(public.claim_refunds(100), '[]'::jsonb, 'claimed once');
select set_config('t.r_a', (select x ->> 'refund_id'
  from jsonb_array_elements(current_setting('t.claim')::jsonb) x
  where x ->> 'razorpay_payment_id' = 'pay_a'), true);
select is(public.apply_payment_event(jsonb_build_object('refund',
  pg_temp.rfnd('rfnd_a', 'pay_a', 39900, 'pending', pg_temp.t('r_a')))), 'applied',
  'Razorpay has it');
select is((select array[razorpay_refund_id, status] from public.refunds
  where id = pg_temp.t('r_a')), array['rfnd_a', 'pending'], 'recorded as ours');
select ok(jsonb_array_length(public.claim_refund_checks(100, now())) >= 1
  and not (public.claim_refund_checks(100, now())::text like '%rfnd_a%'),
  'asked about later, not twice');
select is(public.record_payment_event('ev_ra', pg_temp.event('refund.processed',
  pg_temp.pay('order_a', 'pay_a', 39900, 'refunded'),
  pg_temp.rfnd('rfnd_a', 'pay_a', 39900, 'processed', pg_temp.t('r_a')))), 'applied',
  'processed');
select is((select array[p.status::text, r.status] from public.payments p
  join public.refunds r on r.payment_id = p.id where p.razorpay_payment_id = 'pay_a'),
  array['refunded', 'processed'], 'the payment is refunded');
select is((select sum(amount_paise)::int from public.partner_ledger
  where partner_id = pg_temp.t('partner')), 0, 'and the share taken back to the paisa');
select is(public.apply_payment_event(jsonb_build_object('refund',
  pg_temp.rfnd('rfnd_a', 'pay_a', 39900, 'pending', pg_temp.t('r_a')))), 'applied',
  'an older message arrives late');
select is((select status from public.refunds where id = pg_temp.t('r_a')), 'processed',
  'a refund never goes backwards');
select is((select count(*)::int from public.partner_ledger
  where partner_id = pg_temp.t('partner')), 2, 'one share, one reversal');

---------------------------------------------------------------------------
-- Out of order: the refund news first, then the capture
---------------------------------------------------------------------------
select pg_temp.scene('o1', 7);
select pg_temp.scene('o2', 8);
select pg_temp.order(pg_temp.t('o1_m'), pg_temp.t('o1_d'), 'order_o1');
select pg_temp.order(pg_temp.t('o2_m'), pg_temp.t('o2_d'), 'order_o2');
insert into public.partner_members (user_id, partner_id, share_until)
values (pg_temp.t('o1_m'), pg_temp.t('partner'), now() + interval '6 months'),
       (pg_temp.t('o2_m'), pg_temp.t('partner'), now() + interval '6 months');
select public.record_payment_event('o1_1', pg_temp.event('payment.captured',
  pg_temp.pay('order_o1', 'pay_o1')));
select public.record_payment_event('o1_2', pg_temp.event('refund.processed',
  pg_temp.pay('order_o1', 'pay_o1', 39900, 'refunded'),
  pg_temp.rfnd('rfnd_o1', 'pay_o1', 39900, 'processed')));
select public.record_payment_event('o2_2', pg_temp.event('refund.processed',
  pg_temp.pay('order_o2', 'pay_o2', 39900, 'refunded'),
  pg_temp.rfnd('rfnd_o2', 'pay_o2', 39900, 'processed')));
select public.record_payment_event('o2_1', pg_temp.event('payment.captured',
  pg_temp.pay('order_o2', 'pay_o2')));
select public.record_payment_event('o2_1', pg_temp.event('payment.captured',
  pg_temp.pay('order_o2', 'pay_o2')));
select is(pg_temp.state(pg_temp.t('o2_d')), pg_temp.state(pg_temp.t('o1_d')),
  'either order ends the same');
select is(pg_temp.state(pg_temp.t('o1_d')), 'booked|refunded:39900:support/processed/39900:0',
  'booked, refunded from the dashboard, share returned');

---------------------------------------------------------------------------
-- Partial refunds, by staff and from the dashboard
---------------------------------------------------------------------------
select pg_temp.scene('p', 9);
select pg_temp.order(pg_temp.t('p_m'), pg_temp.t('p_d'), 'order_p');
insert into public.partner_members (user_id, partner_id, share_until)
values (pg_temp.t('p_m'), pg_temp.t('partner'), now() + interval '6 months');
select public.apply_payment_event(jsonb_build_object('payment',
  pg_temp.pay('order_p', 'pay_p')));
select set_config('t.p', (select id::text from public.payments
  where razorpay_payment_id = 'pay_p'), true);
select pg_temp.refused(pg_temp.t('p_m'), format(
  'select public.admin_refund(%L, 100, ''because'')', pg_temp.t('p')), 'not_allowed',
  'members cannot refund themselves');
select pg_temp.refused(pg_temp.t('reviewer'), format(
  'select public.admin_refund(%L, 100, ''because'')', pg_temp.t('p')), 'not_allowed',
  'nor can a reviewer');
select pg_temp.refused(pg_temp.t('support'), format(
  'select public.admin_refund(%L, 100, ''no'')', pg_temp.t('p')), 'note_required', 'say why');
select pg_temp.refused(pg_temp.t('support'), format(
  'select public.admin_refund(%L, 100, ''Café was shut'')', gen_random_uuid()), 'not_found',
  'no such payment');
select pg_temp.refused(pg_temp.t('support'), format(
  'select public.admin_refund(%L, 39901, ''Café was shut'')', pg_temp.t('p')), 'too_much',
  'more than was paid');
select pg_temp.refused(pg_temp.t('support'), format(
  'select public.admin_refund(%L, 0, ''Café was shut'')', pg_temp.t('p')), 'too_much',
  'or nothing at all');
select pg_temp.refused(pg_temp.t('support'), format(
  'select public.admin_refund(%L, 100, ''Café was shut'')', (select id from public.payments
  where razorpay_order_id = 'order_m')), 'not_captured', 'nothing was received');
select set_config('t.r1', pg_temp.call(pg_temp.t('support'), format(
  'select public.admin_refund(%L, 13333, ''Part of it, café was shut'')',
  pg_temp.t('p')))::text, true);
select is(current_setting('t.r1')::jsonb ->> 'status', 'pending', 'queued');
select is((select array[reason, note] from public.refunds
  where id = (current_setting('t.r1')::jsonb ->> 'refund_id')::uuid),
  array['support', 'Part of it, café was shut'], 'with the reason');
select is((select action from public.audit_log where target_id = current_setting('t.p')),
  'payment_refund', 'audited');
select pg_temp.refused(pg_temp.t('owner'), format(
  'select public.admin_refund(%L, 26568, ''The rest and one more'')', pg_temp.t('p')),
  'too_much', 'never more than what is left');
select throws_ok(format($$insert into public.refunds (payment_id, amount_paise, reason)
  values (%L, 26568, 'support')$$, pg_temp.t('p')), 'P0001', 'too_much',
  'the table itself refuses too');
select throws_ok(format($$insert into public.refunds (payment_id, amount_paise, reason)
  select id, 1, 'support' from public.payments where razorpay_order_id = 'order_m'$$),
  'P0001', 'not_captured', 'and refunds of nothing');
select public.apply_payment_event(jsonb_build_object('refund', pg_temp.rfnd('rfnd_p1', 'pay_p',
  13333, 'processed', (current_setting('t.r1')::jsonb ->> 'refund_id')::uuid)));
select is((select status::text from public.payments where id = pg_temp.t('p')),
  'partially_refunded', 'part refunded');
select is((select array_agg(amount_paise order by amount_paise) from public.partner_ledger
  where payment_id = pg_temp.t('p')), array[-3333, 9975],
  'the share shrinks in proportion, rounded down');
select set_config('t.r2', pg_temp.call(pg_temp.t('owner'), format(
  'select public.admin_refund(%L, 13333, ''Another third back'')', pg_temp.t('p')))::text, true);
select public.apply_payment_event(jsonb_build_object('refund', pg_temp.rfnd('rfnd_p2', 'pay_p',
  13333, 'processed', (current_setting('t.r2')::jsonb ->> 'refund_id')::uuid)));
-- Ours waits to be sent; the owner makes the whole rest by hand instead.
select set_config('t.r3', pg_temp.call(pg_temp.t('owner'), format(
  'select public.admin_refund(%L, 100, ''A little more'')', pg_temp.t('p')))::text, true);
select public.apply_payment_event(jsonb_build_object('refund',
  pg_temp.rfnd('rfnd_p3', 'pay_p', 13234, 'processed')));
select is((select array[status, last_error] from public.refunds
  where id = (current_setting('t.r3')::jsonb ->> 'refund_id')::uuid),
  array['failed', 'superseded'], 'ours gives way to what was done by hand');
select is((select array[(select status::text from public.payments where id = pg_temp.t('p')),
  (select sum(amount_paise)::text from public.partner_ledger where payment_id = pg_temp.t('p'))]),
  array['refunded', '0'], 'all back, and the whole share with it');
select is(public.apply_payment_event(jsonb_build_object('refund',
  pg_temp.rfnd('rfnd_p4', 'pay_p', 1, 'processed'))), 'refund_mismatch',
  'more than was paid cannot be recorded');
select is((select severity from public.ops_alerts where kind = 'refund_mismatch'), 'p0',
  'somebody is told');

---------------------------------------------------------------------------
-- A refund that fails
---------------------------------------------------------------------------
select pg_temp.scene('x', 10);
select pg_temp.order(pg_temp.t('x_m'), pg_temp.t('x_d'), 'order_x');
select public.apply_payment_event(jsonb_build_object('payment',
  pg_temp.pay('order_x', 'pay_x')));
select set_config('t.rx', pg_temp.call(pg_temp.t('owner'), format(
  'select public.admin_refund(%L, 39900, ''Testing a refusal'')', (select id from public.payments
  where razorpay_payment_id = 'pay_x'))) ->> 'refund_id', true);
select public.claim_refunds(100);
select public.record_refund_failure(pg_temp.t('rx'), 'timeout');
select is((select array[status, last_error, (next_attempt_at > now())::text, attempts::text]
  from public.refunds where id = pg_temp.t('rx')),
  array['pending', 'timeout', 'true', '1'], 'a timeout waits and tries again');
select is((select count(*)::int from jsonb_array_elements(public.claim_refunds(100)) x
  where x ->> 'refund_id' = current_setting('t.rx')), 0, 'not yet');
update public.refunds set next_attempt_at = now() - interval '1 second'
where id = pg_temp.t('rx');
select is((select x ->> 'attempts' from jsonb_array_elements(public.claim_refunds(100)) x
  where x ->> 'refund_id' = current_setting('t.rx')), '2', 'a second attempt');
select public.record_refund_failure(pg_temp.t('rx'), 'refused', true);
select is((select status from public.refunds where id = pg_temp.t('rx')), 'failed', 'gives up');
select is((select severity from public.ops_alerts where dedupe_key = 'refund:' || pg_temp.t('rx')),
  'p0', 'and says so');
select public.apply_payment_event(jsonb_build_object('refund',
  pg_temp.rfnd('rfnd_x', 'pay_x', 39900, 'processed', pg_temp.t('rx'))));
select is((select status from public.refunds where id = pg_temp.t('rx')), 'processed',
  'unless it turns out to exist');
select public.apply_payment_event(jsonb_build_object('refund',
  pg_temp.rfnd('rfnd_x', 'pay_x', 39900, 'failed', pg_temp.t('rx'))));
select is((select status from public.refunds where id = pg_temp.t('rx')), 'processed',
  'processed is final');

select pg_temp.scene('y', 11);
select pg_temp.order(pg_temp.t('y_m'), pg_temp.t('y_d'), 'order_y');
select public.apply_payment_event(jsonb_build_object('payment',
  pg_temp.pay('order_y', 'pay_y')));
select public.apply_payment_event(jsonb_build_object('refund',
  pg_temp.rfnd('rfnd_y', 'pay_y', 39900, 'pending')));
select public.apply_payment_event(jsonb_build_object('refund',
  pg_temp.rfnd('rfnd_y', 'pay_y', 39900, 'failed')));
select is((select array[r.status, p.status::text] from public.refunds r
  join public.payments p on p.id = r.payment_id where r.razorpay_refund_id = 'rfnd_y'),
  array['failed', 'captured'], 'Razorpay says it failed');
select is((select count(*)::int from public.ops_alerts where kind = 'refund_failed'
  and context ->> 'payment_id' = (select id::text from public.payments
    where razorpay_payment_id = 'pay_y')), 1, 'reported');
update public.refunds set created_at = now() - interval '3 days', status = 'pending'
where razorpay_refund_id = 'rfnd_y';
select public.claim_refund_checks(100);
select is((select count(*)::int from public.ops_alerts where kind = 'refund_stuck'), 1,
  'a refund pending for two days is raised');

---------------------------------------------------------------------------
-- Looking for money the webhook never told us about
---------------------------------------------------------------------------
select pg_temp.scene('k', 12);
select pg_temp.order(pg_temp.t('k_m'), pg_temp.t('k_d'), 'order_k');
select ok(public.claim_payment_checks(100)::text not like '%order_k%', 'not in the first minutes');
select set_config('t.checks', public.claim_payment_checks(100, now() + interval '4 minutes')::text,
  true);
select ok(current_setting('t.checks') like '%order_k%', 'after three minutes');
select ok(public.claim_payment_checks(100, now() + interval '6 minutes')::text not like '%order_k%',
  'then not again for a while');
select ok(public.claim_payment_checks(100, now() + interval '10 minutes')::text like '%order_k%',
  'and again');
select ok(public.claim_payment_checks(100, now() + interval '25 hours')::text not like '%order_k%',
  'for a day');
select ok(current_setting('t.checks') not like '%order_m"%', 'problems are left to people');

---------------------------------------------------------------------------
-- Staff screens
---------------------------------------------------------------------------
select pg_temp.refused(pg_temp.t('reviewer'), 'select public.admin_payments()', 'not_allowed',
  'owner and support only');
select pg_temp.refused(pg_temp.t('a_m'), 'select public.admin_payments()', 'not_allowed',
  'not members');
select pg_temp.refused(pg_temp.t('support'), 'select public.admin_payments(''lost'')',
  'invalid_status', 'a known status');
select set_config('t.list', pg_temp.call(pg_temp.t('support'),
  'select public.admin_payments()')::text, true);
select ok((select count(*) >= 10 from jsonb_array_elements(current_setting('t.list')::jsonb)),
  'the recent payments');
select is((select array[x ->> 'receipt_number' is not null, x ->> 'refundable_paise' = '0',
  jsonb_array_length(x -> 'refunds') = 4] from jsonb_array_elements(
  current_setting('t.list')::jsonb) x where x ->> 'razorpay_payment_id' = 'pay_p'),
  array[true, true, true], 'with their refunds');
select ok((select bool_and(x ->> 'problem' is not null or exists (
    select 1 from jsonb_array_elements(x -> 'refunds') r where r ->> 'status' <> 'processed'))
  and count(*) >= 1 from jsonb_array_elements(pg_temp.call(pg_temp.t('support'),
  'select public.admin_payments(''problem'')')) x), 'the problem filter');
select is((select count(*)::int from jsonb_array_elements(pg_temp.call(pg_temp.t('owner'),
  'select public.admin_payments(''refunded'')')) x
  -- Refunded, or all of it on its way back.
  where x ->> 'status' <> 'refunded' and x ->> 'refundable_paise' <> '0'), 0,
  'by status');

-- A disputed no-show: staff see what was paid and give it back.
select pg_temp.scene('n', 13);
select pg_temp.order(pg_temp.t('n_m'), pg_temp.t('n_d'), 'order_n');
select public.apply_payment_event(jsonb_build_object('payment',
  pg_temp.pay('order_n', 'pay_n')));
insert into public.feedback (date_id, user_id, showed_up, no_show_outcome)
values (pg_temp.t('n_d'), pg_temp.t('n_m'), false, 'disputed');
with r as (
  insert into public.reports (reporter_id, reported_id, context_type, context_id, category,
    priority)
  values (pg_temp.t('n_m'), pg_temp.t('n_w'), 'feedback', pg_temp.t('n_d'), 'no_show', 'p2')
  returning id
) select set_config('t.report', id::text, true) from r;
select is(pg_temp.call(pg_temp.t('safety'), format('select public.admin_report(%L)',
  pg_temp.t('report'))) -> 'claimant_payment' ->> 'refundable_paise', '39900',
  'the report shows the claimant''s payment');
select pg_temp.call(pg_temp.t('owner'), format(
  'select public.admin_refund(%L, 39900, ''She did not come; checked with the café'')',
  (select id from public.payments where razorpay_payment_id = 'pay_n')));
select is((select reason from public.refunds r join public.payments p on p.id = r.payment_id
  where p.razorpay_payment_id = 'pay_n'), 'no_show', 'refunded as a no-show');

---------------------------------------------------------------------------
-- Members see their own money and nothing else; only the functions write
---------------------------------------------------------------------------
select tests.authenticate(pg_temp.t('a_w'));
select is((select count(*)::int from public.payments), 0, 'she sees none of his payments');
select is((select count(*)::int from public.refunds), 0, 'nor his refunds');
select tests.authenticate(pg_temp.t('a_m'));
select is((select count(*)::int from public.payments), 2, 'he sees his two');
select is((select count(*)::int from public.refunds), 2, 'and their refunds');
select throws_ok($$ update public.payments set status = 'captured' $$, '42501', null,
  'no member writes payments');
select throws_ok($$ insert into public.refunds (payment_id, amount_paise, reason)
  values (gen_random_uuid(), 1, 'support') $$, '42501', null, 'or refunds');
select throws_ok($$ select problem, raw from public.payments $$, '42501', null,
  'staff columns stay hidden');
select throws_ok($$ select note from public.refunds $$, '42501', null, 'and staff notes');
select throws_ok($$ select * from public.payment_events $$, '42501', null,
  'the event log is not readable');
select throws_ok($$ select * from public.receipt_counters $$, '42501', null,
  'nor the receipt counter');
select throws_ok($$ select * from public.partner_ledger where false $$, '42501', null,
  'members have no ledger');
select tests.anonymous();
select throws_ok($$ select public.admin_payments() $$, '42501', null, 'nothing for anonymous');
select tests.as_postgres();
select is(
  (select coalesce(string_agg(f, ', '), '') from unnest(array[
    'public.apply_payment_event(jsonb)', 'public.record_payment_event(text,jsonb)',
    'public.apply_capture(jsonb)', 'public.apply_refund(jsonb)',
    'public.book_paid_date(uuid)', 'public.lock_payment(uuid)', 'public.add_share(uuid)',
    'public.reverse_share(uuid)', 'public.send_receipt(uuid)',
    'public.next_receipt_number(timestamptz)', 'public.report_payment_keys(boolean)',
    'public.start_date_payment(uuid,uuid)', 'public.record_payment_order(uuid,text)',
    'public.claim_payment_checks(int,timestamptz)',
    'public.claim_refund_checks(int,timestamptz)', 'public.claim_refunds(int)',
    'public.record_refund_failure(uuid,text,boolean)',
    'public.admin_payment_json(uuid)',
    'public.slot_json(uuid,uuid,boolean,uuid)']) as f
   where has_function_privilege('authenticated', f, 'execute')
      or has_function_privilege('anon', f, 'execute')),
  '', 'no client calls the machinery');

---------------------------------------------------------------------------
-- Both journeys in an offered time
---------------------------------------------------------------------------
select pg_temp.scene('t', 14);
select pg_temp.call(pg_temp.t('t_m'), format('select public.release_slot(%L)', pg_temp.t('t_d')));
update public.profiles set area_id = pg_temp.area('Whitefield') where id = pg_temp.t('t_w');
update public.dates set offered_slot_ids = array[pg_temp.t('t_s')] where id = pg_temp.t('t_d');
select set_config('t.options', pg_temp.call(pg_temp.t('t_m'),
  format('select public.get_date_options(%L)', pg_temp.t('t_d')))::text, true);
select is(array[current_setting('t.options')::jsonb #>> '{options,0,my_travel_minutes}',
  current_setting('t.options')::jsonb #>> '{options,0,their_travel_minutes}'],
  array['38', '75'], 'mine exactly, and theirs');
select is(pg_temp.call(pg_temp.t('t_w'), format('select public.get_date_options(%L)',
  pg_temp.t('t_d'))) #>> '{options,0,their_travel_minutes}', '45', 'his 38 minutes is rounded up to the quarter hour');
update public.profiles set suspended_at = now() where id = pg_temp.t('t_w');
select is(pg_temp.call(pg_temp.t('t_m'), format('select public.get_date_options(%L)',
  pg_temp.t('t_d'))) #> '{options,0,their_travel_minutes}', 'null'::jsonb,
  'nothing about somebody on hold');

---------------------------------------------------------------------------
-- A property: a thousand payments refunded in random pieces. The ledger holds
-- the share of what was kept, to the paisa.
---------------------------------------------------------------------------
create function pg_temp.property(p_payments int) returns text language plpgsql as $$
declare
  v_partner uuid := pg_temp.t('partner');
  v_user uuid := pg_temp.t('a_m');
  v_payment uuid;
  v_amount int;
  v_left int;
  v_piece int;
  v_bps int;
  v_bad text;
  v_full int := 0;
  v_partial int := 0;
  i int;
  k int;
begin
  perform setseed(0.42);
  for i in 1..p_payments loop
    v_bps := floor(random() * 5001)::int;
    update public.partners set share_bps = v_bps where id = v_partner;
    v_amount := 100 + floor(random() * 200000)::int;
    insert into public.payments (user_id, purpose, amount_paise, status, idempotency_key,
      razorpay_payment_id)
    values (v_user, 'date_pass', v_amount, 'captured', 'prop' || i, 'pay_prop' || i)
    returning id into v_payment;
    perform public.add_share(v_payment);
    perform public.add_share(v_payment);
    v_left := v_amount;
    k := 0;
    while v_left > 0 and random() < 0.7 loop
      k := k + 1;
      v_piece := case when random() < 0.3 then v_left else 1 + floor(random() * v_left)::int end;
      -- Said pending, processed and processed again.
      perform public.apply_payment_event(jsonb_build_object('refund',
        pg_temp.rfnd('rf' || i || '_' || k, 'pay_prop' || i, v_piece, 'pending')));
      perform public.apply_payment_event(jsonb_build_object('refund',
        pg_temp.rfnd('rf' || i || '_' || k, 'pay_prop' || i, v_piece, 'processed')));
      perform public.apply_payment_event(jsonb_build_object('refund',
        pg_temp.rfnd('rf' || i || '_' || k, 'pay_prop' || i, v_piece, 'processed')));
      v_left := v_left - v_piece;
    end loop;
    if v_left = 0 then v_full := v_full + 1; elsif k > 0 then v_partial := v_partial + 1; end if;
  end loop;

  select string_agg(format('%s: ledger %s, expected %s', x.ref, x.got, x.want), '; ') into v_bad
  from (
    select p.idempotency_key as ref,
      coalesce((select sum(l.amount_paise) from public.partner_ledger l
                where l.payment_id = p.id), 0) as got,
      s.share - s.share::bigint * coalesce((select sum(r.amount_paise) from public.refunds r
        where r.payment_id = p.id and r.status = 'processed'), 0) / p.amount_paise as want
    from public.payments p
    cross join lateral (select coalesce((select l.amount_paise from public.partner_ledger l
      where l.payment_id = p.id and l.refund_id is null), 0) as share) s
    where p.idempotency_key like 'prop%') x
  where x.got <> x.want;
  if v_bad is not null then
    return left(v_bad, 500);
  end if;
  if v_full < p_payments / 10 or v_partial < p_payments / 10 then
    return format('too few refunds: %s full, %s partial', v_full, v_partial);
  end if;
  return 'ok';
end $$;

select is(pg_temp.property(1000), 'ok',
  '1,000 random payments: the ledger is the shares minus the reversals, to the paisa');

select * from finish();
rollback;
