-- A receipt says what was paid for, when, how and to whom, to the payer only.
begin;
select no_plan();

create function pg_temp.receipt(p_user uuid, p_payment uuid) returns jsonb
language plpgsql as $$
declare v_result jsonb;
begin
  perform tests.authenticate(p_user);
  v_result := public.get_receipt(p_payment);
  perform tests.as_postgres();
  return v_result;
end $$;

select set_config('t.m', tests.create_member('+919751000001', 'active')::text, true);
select set_config('t.o', tests.create_member('+919751000002', 'active')::text, true);

insert into public.venues (id, name, city_code, area_id, address)
select '00000000-0000-4000-8000-000000000051', 'Corner Cafe', 'blr', a.id, '1 Test Road'
from public.areas a where a.city_code = 'blr' and a.name = 'Indiranagar';
insert into public.venue_slots (id, venue_id, starts_at)
values ('00000000-0000-4000-8000-000000000052', '00000000-0000-4000-8000-000000000051',
  '2027-01-10T11:30:00Z');

update public.app_config set value = '"Test Legal Entity"' where key = 'legal_entity_name';
-- An installed server has its own address and number already; all is rolled back.
update public.app_config set value = '""' where key in ('legal_entity_address', 'gstin');

insert into public.payments (id, user_id, slot_id, purpose, amount_paise, status,
  idempotency_key, razorpay_payment_id, invoice_number, raw)
values ('00000000-0000-4000-8000-000000000053', current_setting('t.m')::uuid,
  '00000000-0000-4000-8000-000000000052', 'date_pass', 39900, 'captured', 'r-1', 'pay_r1',
  'MILA/26-27/900001', '{"method": "upi", "created_at": 1798000000}');

select set_config('t.r', pg_temp.receipt(current_setting('t.m')::uuid,
  '00000000-0000-4000-8000-000000000053')::text, true);
select is(current_setting('t.r')::jsonb ->> 'receipt_number', 'MILA/26-27/900001', 'its number');
select is(current_setting('t.r')::jsonb ->> 'method', 'upi', 'how it was paid');
select is((current_setting('t.r')::jsonb ->> 'paid_at')::timestamptz,
  to_timestamp(1798000000), 'when the money was taken');
select is(current_setting('t.r')::jsonb -> 'venue' ->> 'name', 'Corner Cafe', 'where it was for');
select is((current_setting('t.r')::jsonb ->> 'starts_at')::timestamptz,
  '2027-01-10T11:30:00Z'::timestamptz, 'and when');
select is(current_setting('t.r')::jsonb -> 'seller' ->> 'name', 'Test Legal Entity', 'who sold it');
select is(current_setting('t.r')::jsonb ->> 'tax_invoice', 'false', 'not registered for tax');

-- Registered afterwards: the old receipt stays what it was.
update public.app_config set value = '"29ABCDE1234F1Z5"' where key = 'gstin';
update public.app_config set value = '1800' where key = 'gst_rate_bps';
update public.app_config set value = '"1 Registered Road"' where key = 'legal_entity_address';
select set_config('t.r', pg_temp.receipt(current_setting('t.m')::uuid,
  '00000000-0000-4000-8000-000000000053')::text, true);
select is(current_setting('t.r')::jsonb ->> 'tax_invoice', 'false', 'still no tax on it');
select is(current_setting('t.r')::jsonb -> 'seller' ->> 'address', '1 Registered Road',
  'an address filled in later is shown');

insert into public.payments (id, user_id, purpose, amount_paise, status, idempotency_key)
values ('00000000-0000-4000-8000-000000000054', current_setting('t.m')::uuid,
  'date_pass', 39900, 'created', 'r-2');
update public.payments set status = 'captured', invoice_number = 'MILA/26-27/900002'
where id = '00000000-0000-4000-8000-000000000054';
select set_config('t.r', pg_temp.receipt(current_setting('t.m')::uuid,
  '00000000-0000-4000-8000-000000000054')::text, true);
select is(current_setting('t.r')::jsonb ->> 'tax_invoice', 'true', 'registered when taken');
select is((current_setting('t.r')::jsonb ->> 'taxable_paise')::int
  + (current_setting('t.r')::jsonb ->> 'gst_paise')::int, 39900, 'the two parts add up');
select is((current_setting('t.r')::jsonb ->> 'gst_paise')::int, 6086, '18 percent of the rest');

select tests.authenticate(current_setting('t.o')::uuid);
select throws_ok($$ select public.get_receipt('00000000-0000-4000-8000-000000000053') $$,
  'P0001', 'not_found', 'someone else''s receipt is not there');
select tests.anonymous();
select throws_ok($$ select public.get_receipt('00000000-0000-4000-8000-000000000053') $$,
  '42501', null, 'nobody signed out can ask');
select tests.as_postgres();

select is(public.config_problem('legal_entity_name', '"Mila"'), null, 'a name can be saved');
select isnt(public.config_problem('legal_entity_address', '42'), null, 'an address is words');

select * from finish();
rollback;
