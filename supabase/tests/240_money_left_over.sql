-- What is left of a part-refunded payment still goes back, money for a time the
-- member gave up is returned, and staff can look a payment up.
begin;
select no_plan();

create function pg_temp.area(p_name text) returns uuid language sql as $$
  select id from public.areas where city_code = 'blr' and name = p_name;
$$;

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

create function pg_temp.member(p_phone text, p_gender public.gender) returns uuid
language plpgsql as $$
declare v_id uuid := tests.create_member(p_phone, 'active', p_gender);
begin
  update public.profiles set area_id = pg_temp.area('Indiranagar'),
    interested_in = array[case p_gender when 'woman' then 'man' else 'woman' end]::public.gender[]
  where id = v_id;
  return v_id;
end $$;

create function pg_temp.call(p_who uuid, p_sql text) returns jsonb language plpgsql as $$
declare v_result jsonb;
begin
  perform tests.authenticate(p_who);
  execute p_sql into v_result;
  perform tests.as_postgres();
  return v_result;
end $$;

create function pg_temp.refused(p_who uuid, p_sql text, p_code text, p_what text)
returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(p_who);
  v_out := throws_ok(p_sql, 'P0001', p_code, p_what);
  perform tests.as_postgres();
  return v_out;
end $$;

-- A woman and a man who took the same time; the man has an order open.
-- t.<name>_w, _m, _d, _s and _p.
create function pg_temp.scene(p_name text, p_no int) returns void language plpgsql as $$
declare
  v_woman uuid := pg_temp.member('+9197240001' || lpad(p_no::text, 2, '0'), 'woman');
  v_man uuid := pg_temp.member('+9197240002' || lpad(p_no::text, 2, '0'), 'man');
  v_intro uuid;
  v_date uuid;
  v_slot uuid;
  v_payment uuid;
begin
  update public.profiles set first_name = 'Payer' || p_name where id = v_man;
  insert into public.venue_slots (venue_id, starts_at, capacity)
  values (pg_temp.t('venue'),
    ((now() at time zone 'Asia/Kolkata')::date + 2 + p_no + time '10:00')
      at time zone 'Asia/Kolkata', 1)
  returning id into v_slot;
  v_intro := tests.create_intro(v_woman, v_man, 'mutual');
  update public.introductions set mutual_at = now() where id = v_intro;
  v_date := public.create_date(v_intro);
  update public.dates set offered_slot_ids = array[v_slot] where id = v_date;
  perform pg_temp.call(v_woman, format('select public.book_date(%L, %L)', v_date, v_slot));
  perform pg_temp.call(v_man, format('select public.book_date(%L, %L)', v_date, v_slot));
  v_payment := (public.start_date_payment(v_man, v_date) ->> 'payment_id')::uuid;
  perform public.record_payment_order(v_payment, 'order_' || p_name);
  perform set_config('t.' || p_name || '_w', v_woman::text, true);
  perform set_config('t.' || p_name || '_m', v_man::text, true);
  perform set_config('t.' || p_name || '_d', v_date::text, true);
  perform set_config('t.' || p_name || '_s', v_slot::text, true);
  perform set_config('t.' || p_name || '_p', v_payment::text, true);
end $$;

create function pg_temp.capture(p_name text) returns text language sql as $$
  select public.apply_capture(jsonb_build_object('id', 'pay_' || p_name, 'entity', 'payment',
    'order_id', 'order_' || p_name, 'amount', 39900, 'currency', 'INR', 'status', 'captured',
    'captured', true));
$$;

-- Everything refunded on the scene's payment, oldest first.
create function pg_temp.refunds(p_name text) returns text language sql as $$
  select string_agg(r.reason || ':' || r.amount_paise, ' ' order by r.amount_paise, r.reason)
  from public.refunds r where r.payment_id = pg_temp.t(p_name || '_p');
$$;

-- Support returns part of it.
create function pg_temp.part_refund(p_name text) returns jsonb language sql as $$
  select pg_temp.call(pg_temp.t('support'), format(
    'select public.admin_refund(%L, 10000, ''Goodwill for a long wait.'')',
    pg_temp.t(p_name || '_p')));
$$;

create function pg_temp.cancel(p_name text, p_expected text) returns text language sql as $$
  select pg_temp.call(pg_temp.t(p_name || '_m'), format(
    'select public.cancel_date(%L, null, %L)', pg_temp.t(p_name || '_d'), p_expected))
    ->> 'refund';
$$;

grant execute on function pg_temp.t(text) to authenticated;

update public.cities set is_open = true where code = 'blr';
update public.app_config set value = 'true'
where key in ('payments_enabled', 'payments_keys_present');
insert into public.venues (name, city_code, area_id, address)
values ('Remainder Cafe', 'blr', pg_temp.area('Indiranagar'), '3 Church Street');
select set_config('t.venue',
  (select id::text from public.venues where name = 'Remainder Cafe'), true);
select set_config('t.support', tests.create_staff('sup240@test.invalid', 'support')::text, true);
select set_config('t.safety', tests.create_staff('saf240@test.invalid', 'safety')::text, true);
select set_config('t.reviewer',
  tests.create_staff('rev240@test.invalid', 'reviewer')::text, true);

---------------------------------------------------------------------------
-- The rest of a part-refunded payment
---------------------------------------------------------------------------
select pg_temp.scene('early', 1);
select pg_temp.capture('early');
select pg_temp.part_refund('early');
select is(pg_temp.cancel('early', 'full'), 'full', 'cancelling in time still says full');
select is(pg_temp.refunds('early'), 'support:10000 cancelled_in_time:29900',
  'and returns what is left');
select is(pg_temp.cancel('early', 'full'), 'full', 'a repeat says the same');
select is(pg_temp.refunds('early'), 'support:10000 cancelled_in_time:29900', 'once');

select pg_temp.scene('late', 2);
select pg_temp.capture('late');
select pg_temp.part_refund('late');
update public.venue_slots set starts_at = now() + interval '2 hours'
where id = pg_temp.t('late_s');
select is(pg_temp.cancel('late', 'none'), 'none', 'late: nothing more');
select is(pg_temp.cancel('late', 'none'), 'none',
  'and a repeat does not call the part refund a full one');

select pg_temp.scene('venue', 3);
select pg_temp.capture('venue');
select pg_temp.part_refund('venue');
select pg_temp.call(pg_temp.t('safety'), format(
  'select public.admin_cancel_date(%L, ''The cafe has closed.'')', pg_temp.t('venue_d')));
select is(pg_temp.refunds('venue'), 'support:10000 safety:29900',
  'a cancellation by staff returns the rest');

select pg_temp.scene('absent', 4);
select pg_temp.capture('absent');
select pg_temp.part_refund('absent');
update public.venue_slots set starts_at = now() - interval '1 day'
where id = pg_temp.t('absent_s');
insert into public.feedback (date_id, user_id, showed_up)
values (pg_temp.t('absent_d'), pg_temp.t('absent_m'), false);
select public.apply_no_show(pg_temp.t('absent_d'), pg_temp.t('absent_m'));
select is(pg_temp.refunds('absent'), 'support:10000 no_show:29900',
  'so does a no-show by the other person');

---------------------------------------------------------------------------
-- Money for a time they gave up
---------------------------------------------------------------------------
select pg_temp.scene('moved', 5);
insert into public.venue_slots (venue_id, starts_at, capacity)
select pg_temp.t('venue'),
  ((now() at time zone 'Asia/Kolkata')::date + d + time '18:00') at time zone 'Asia/Kolkata', 2
from generate_series(3, 6) as d;
select public.date_clock(now() + interval '121 minutes');
select pg_temp.call(pg_temp.t('moved_w'), format('select public.request_new_times(%L)',
  pg_temp.t('moved_d')));
select pg_temp.capture('moved');
select is((select d.status::text from public.dates d where d.id = pg_temp.t('moved_d')),
  'pending_slot', 'the old time is not booked');
select is(pg_temp.refunds('moved'), 'late_payment:39900', 'and the money goes back');

---------------------------------------------------------------------------
-- Looking a payment up
---------------------------------------------------------------------------
create function pg_temp.found(p_args text) returns int language sql as $$
  select jsonb_array_length(pg_temp.call(pg_temp.t('support'),
    format('select public.admin_payments(%s)', p_args)));
$$;

select is(pg_temp.found(format('q => %L', (select invoice_number from public.payments
  where id = pg_temp.t('early_p')))), 1, 'by receipt number');
select is(pg_temp.found('q => ''9724000201'''), 1, 'by phone number');
select is(pg_temp.found('q => ''payerearly'''), 1, 'by first name');
select is(pg_temp.found('q => ''order_late'''), 1, 'by order id');
select is(pg_temp.found(format('q => %L', pg_temp.t('venue_m'))), 1, 'by member id');
-- A refund still on its way leaves the payment captured, and lists it under
-- what it is becoming as well.
select is(pg_temp.found('status => ''captured'', q => ''payermoved'''), 1, 'with a status');
select is(pg_temp.found('status => ''refunded'', q => ''payermoved'''), 1,
  'and as refunded from the start');
select is(pg_temp.found('status => ''failed'', q => ''payermoved'''), 0, 'that filters');
select pg_temp.refused(pg_temp.t('support'),
  $$ select public.admin_payments(q => 'x') $$, 'too_short', 'one letter is too few');
select pg_temp.refused(pg_temp.t('reviewer'), 'select public.admin_payments()',
  'not_allowed', 'reviewers do not see money');
select ok(not exists (select 1 from public.audit_log
  where action = 'payment_search' and meta::text like '%9724000201%'),
  'what was typed stays out of the log');

select * from finish();
rollback;
