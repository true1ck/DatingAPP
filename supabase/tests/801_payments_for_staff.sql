begin;
select plan(6);

select set_config('t.support', tests.create_staff('support@t801.test', 'support')::text, true);
select set_config('t.safety', tests.create_staff('safety@t801.test', 'safety')::text, true);
select set_config('t.reviewer', tests.create_staff('reviewer@t801.test', 'reviewer')::text, true);
select set_config('t.payer', tests.create_member('919800008010', 'active', 'man')::text, true);

insert into public.payments (user_id, purpose, amount_paise, status, razorpay_order_id,
  razorpay_payment_id, idempotency_key)
values (current_setting('t.payer')::uuid, 'date_pass', 39900, 'captured', 'order_801', 'pay_801',
  'key-801');
insert into public.refunds (payment_id, amount_paise, reason)
select id, 39900, 'support' from public.payments where razorpay_order_id = 'order_801';

select tests.authenticate(current_setting('t.safety')::uuid);
select is(
  public.admin_member_payments(current_setting('t.payer')::uuid) #>> '{0,refunds,0,status}',
  'pending', 'a refund shows on the member''s page as soon as it is made');
select is(
  public.admin_member_payments(current_setting('t.payer')::uuid) #>> '{0,refundable_paise}',
  '0', 'with nothing left to return');

select tests.authenticate(current_setting('t.reviewer')::uuid);
select throws_ok(
  format('select public.admin_member_payments(%L)', current_setting('t.payer')),
  'P0001', 'not_allowed', 'not for a reviewer');

select tests.authenticate(current_setting('t.support')::uuid);
select is(jsonb_array_length(public.admin_payments('refunded')), 1,
  'the Refunded list has it before the provider confirms');
select is(jsonb_array_length(public.admin_payments('captured')), 1,
  'the Paid list keeps it until then');
select is(jsonb_array_length(public.admin_payments('partially_refunded')), 0,
  'it is not a partial refund');

select * from finish();
rollback;
