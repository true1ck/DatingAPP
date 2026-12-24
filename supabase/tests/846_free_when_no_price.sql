-- A date pass priced at ₹0 books free: nobody is sent to pay it.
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
  v_woman uuid := pg_temp.member('+9198100021' || lpad(p_no::text, 2, '0'), 'Wo' || p_no, 'woman');
  v_man uuid := pg_temp.member('+9198100022' || lpad(p_no::text, 2, '0'), 'Ma' || p_no, 'man');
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

select set_config('t.owner', tests.create_staff('own846@example.com', 'owner')::text, true);
select set_config('t.support', tests.create_staff('sup846@example.com', 'support')::text, true);
select set_config('t.safety', tests.create_staff('saf846@example.com', 'safety')::text, true);
select set_config('t.reviewer', tests.create_staff('rev846@example.com', 'reviewer')::text, true);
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
-- A date waiting to be paid for when the price becomes nothing
---------------------------------------------------------------------------
select pg_temp.scene('waiting', 1);
select is((select status::text from public.dates where id = pg_temp.t('waiting_d')),
  'pending_payment', 'with a price he is asked to pay');
select set_config('t.pay',
  pg_temp.order(pg_temp.t('waiting_m'), pg_temp.t('waiting_d'), 'order_846')::text, true);

update public.app_config set value = '0' where key = 'date_pass_price_paise';
select is((select status::text from public.dates where id = pg_temp.t('waiting_d')),
  'booked', 'at ₹0 it is confirmed');
select is((select count(*)::int from public.notifications
  where user_id in (pg_temp.t('waiting_w'), pg_temp.t('waiting_m')) and kind = 'date_booked'), 2,
  'and both are told');
select public.record_payment_event('evt_846',
  pg_temp.event('payment.captured', pg_temp.pay('order_846', 'pay_846')));
select is((select string_agg(r.reason || '/' || r.amount_paise, ',') from public.refunds r
  join public.payments p on p.id = r.payment_id where p.date_id = pg_temp.t('waiting_d')),
  'late_payment/39900', 'money that still arrives for it is returned');

---------------------------------------------------------------------------
-- And every date after that is free
---------------------------------------------------------------------------
select ok(not public.payments_on(), 'nothing is charged at ₹0');
select is(public.get_public_config() #>> '{date_pass,enabled}', 'false',
  'so no screen speaks of a date pass');
select pg_temp.scene('free', 2);
select is((select status::text from public.dates where id = pg_temp.t('free_d')),
  'booked', 'both picked: booked at once');
select is(pg_temp.card(pg_temp.t('free_m'), pg_temp.t('free_d')) ->> 'payment', null,
  'with nothing to pay on the card');
select throws_ok(format('select public.start_date_payment(%L, %L)', pg_temp.t('free_m'),
  pg_temp.t('free_d')), 'P0001', 'payments_unavailable', 'and no order of ₹0');

update public.app_config set value = '39900' where key = 'date_pass_price_paise';
select ok(public.payments_on(), 'a price turns it back on');
select is((select status::text from public.dates where id = pg_temp.t('free_d')),
  'booked', 'what was booked free stays booked');

---------------------------------------------------------------------------
-- Payments switched off while a date waits to be paid for
---------------------------------------------------------------------------
select pg_temp.scene('off', 3);
select set_config('t.pay',
  pg_temp.order(pg_temp.t('off_m'), pg_temp.t('off_d'), 'order_846_off')::text, true);
update public.app_config set value = '49900' where key = 'date_pass_price_paise';
select is((select status::text from public.dates where id = pg_temp.t('off_d')),
  'pending_payment', 'another price leaves it waiting to be paid for');

select pg_temp.call(pg_temp.t('owner'),
  $$ select public.admin_config_set('payments_enabled', 'false') $$);
select is((select status::text from public.dates where id = pg_temp.t('off_d')),
  'booked', 'the owner switches payments off: it is confirmed');
select is((select count(*)::int from public.notifications
  where user_id in (pg_temp.t('off_w'), pg_temp.t('off_m')) and kind = 'date_booked'), 2,
  'and both are told');
select public.record_payment_event('evt_846_off',
  pg_temp.event('payment.captured', pg_temp.pay('order_846_off', 'pay_846_off')));
select is((select string_agg(r.reason || '/' || r.amount_paise, ',') from public.refunds r
  join public.payments p on p.id = r.payment_id where p.date_id = pg_temp.t('off_d')),
  'late_payment/39900', 'money that still arrives for it is returned');

---------------------------------------------------------------------------
-- The keys go while a date waits to be paid for
---------------------------------------------------------------------------
select pg_temp.call(pg_temp.t('owner'),
  $$ select public.admin_config_set('payments_enabled', 'true') $$);
select pg_temp.scene('keys', 4);
select is((select status::text from public.dates where id = pg_temp.t('keys_d')),
  'pending_payment', 'switched on again, the next one is paid for');

select public.report_payment_keys(false);
select is((select status::text from public.dates where id = pg_temp.t('keys_d')),
  'booked', 'the server has no keys, so nobody can pay: it is confirmed');
select is((select count(*)::int from public.notifications
  where user_id in (pg_temp.t('keys_w'), pg_temp.t('keys_m')) and kind = 'date_booked'), 2,
  'and both are told');

select * from finish();
rollback;
