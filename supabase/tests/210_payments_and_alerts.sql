-- A released time is not booked by late money, and a report that refunds a date
-- inside the no-refund window reaches safety staff.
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

create function pg_temp.call(p_user uuid, p_sql text) returns jsonb language plpgsql as $$
declare v_result jsonb;
begin
  perform tests.authenticate(p_user);
  execute p_sql into v_result;
  perform tests.as_postgres();
  return v_result;
end $$;

-- A woman and a man who both took the same time; the man is asked to pay and has
-- an order open. t.<name>_w, _m, _d, _s and _p.
create function pg_temp.scene(p_name text, p_no int) returns void language plpgsql as $$
declare
  v_woman uuid := pg_temp.member('+9197200001' || lpad(p_no::text, 2, '0'), 'woman');
  v_man uuid := pg_temp.member('+9197200002' || lpad(p_no::text, 2, '0'), 'man');
  v_intro uuid;
  v_date uuid;
  v_slot uuid;
  v_payment uuid;
begin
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

-- The money arrives.
create function pg_temp.capture(p_name text) returns text language sql as $$
  select public.apply_capture(jsonb_build_object('id', 'pay_' || p_name, 'entity', 'payment',
    'order_id', 'order_' || p_name, 'amount', 39900, 'currency', 'INR', 'status', 'captured',
    'captured', true));
$$;

create function pg_temp.after(p_name text) returns text language sql as $$
  select concat_ws(' ', d.status, (select string_agg(r.reason, ',') from public.refunds r
    where r.payment_id = pg_temp.t(p_name || '_p')))
  from public.dates d where d.id = pg_temp.t(p_name || '_d');
$$;

grant execute on function pg_temp.t(text) to authenticated;

update public.cities set is_open = true where code = 'blr';
update public.app_config set value = 'true'
where key in ('payments_enabled', 'payments_keys_present');
insert into public.venues (name, city_code, area_id, address)
values ('Ledger Cafe', 'blr', pg_temp.area('Indiranagar'), '2 Church Street');
select set_config('t.venue',
  (select id::text from public.venues where name = 'Ledger Cafe'), true);
select set_config('t.safety', tests.create_staff('saf210@test.invalid', 'safety')::text, true);

---------------------------------------------------------------------------
-- Let go, then paid
---------------------------------------------------------------------------
select pg_temp.scene('payer', 1);
select pg_temp.scene('other', 2);
select pg_temp.scene('lapse', 3);

select pg_temp.call(pg_temp.t('payer_m'),
  format('select public.release_slot(%L)', pg_temp.t('payer_d')));
select pg_temp.capture('payer');
select is(pg_temp.after('payer'), 'pending_slot late_payment',
  'the payer let the time go: the money goes back and nothing is booked');

select pg_temp.call(pg_temp.t('other_w'),
  format('select public.release_slot(%L)', pg_temp.t('other_d')));
select pg_temp.capture('other');
select is(pg_temp.after('other'), 'pending_slot late_payment',
  'the same when the other one let it go');

-- Booking another time after a release is a new order.
with next as (
  insert into public.venue_slots (venue_id, starts_at, capacity)
  values (pg_temp.t('venue'), now() + interval '12 days', 1) returning id
)
update public.dates d set offered_slot_ids = array[next.id] from next
where d.id = pg_temp.t('payer_d');
select pg_temp.call(pg_temp.t(who), format('select public.book_date(%L, %L)',
  pg_temp.t('payer_d'), (select offered_slot_ids[1] from public.dates
                         where id = pg_temp.t('payer_d'))))
from unnest(array['payer_w', 'payer_m']) as who;
select isnt((public.start_date_payment(pg_temp.t('payer_m'), pg_temp.t('payer_d'))
  ->> 'payment_id')::uuid, pg_temp.t('payer_p'), 'booking again asks for payment again');
select is((select count(*)::int from public.payments
  where date_id = pg_temp.t('payer_d') and released_at is null), 1,
  'and the new one is not marked');

-- A hold that only ran out can still be paid for, as before.
select public.date_clock(now() + interval '121 minutes');
select is((select status::text from public.dates where id = pg_temp.t('lapse_d')),
  'pending_slot', 'the hold ran out');
select pg_temp.capture('lapse');
select is(pg_temp.after('lapse'), 'booked', 'late money for a lapsed hold books it');

---------------------------------------------------------------------------
-- A report inside the no-refund window
---------------------------------------------------------------------------
-- A booked date p_hours from now, paid by the man. t.<name>_w, _m, _d, _p.
create function pg_temp.booked(p_name text, p_no int, p_hours int) returns void
language plpgsql as $$
begin
  perform pg_temp.scene(p_name, p_no);
  perform pg_temp.capture(p_name);
  update public.venue_slots set starts_at = now() + make_interval(hours => p_hours)
  where id = pg_temp.t(p_name || '_s');
end $$;

create function pg_temp.report(p_by text, p_about text, p_category text) returns uuid
language plpgsql as $$
begin
  perform pg_temp.call(pg_temp.t(p_by), format(
    'select public.report_user(%L, ''profile'', null, %L, ''what happened'', true)',
    pg_temp.t(p_about), p_category));
  return (select id from public.reports where reporter_id = pg_temp.t(p_by)
          order by created_at desc, id limit 1);
end $$;

create function pg_temp.alerted(p_report uuid) returns int language sql as $$
  select count(*)::int from public.ops_alerts
  where kind = 'late_refund' and resolved_at is null
    and context ->> 'report_id' = p_report::text;
$$;

select pg_temp.booked('soon', 4, 2);
select pg_temp.booked('far', 5, 48);
select pg_temp.booked('unpaid', 6, 3);
select pg_temp.booked('minor', 7, 4);

select set_config('t.soon_r', pg_temp.report('soon_m', 'soon_w', 'fake')::text, true);
select is(pg_temp.after('soon'), 'cancelled safety', 'the report still cancels and refunds');
select is(pg_temp.alerted(pg_temp.t('soon_r')), 1, 'and safety staff are told to look');
select is((select severity || ' ' || (text like '%R-' || upper(left(replace(
    pg_temp.t('soon_r')::text, '-', ''), 8)) || '%')
  from public.ops_alerts where dedupe_key = 'late_refund:' || pg_temp.t('soon_r')),
  'warn true', 'naming the report by its reference');

select is(pg_temp.alerted(pg_temp.report('far_m', 'far_w', 'fake')), 0,
  'not when cancelling would have refunded too');
select is(pg_temp.alerted(pg_temp.report('unpaid_w', 'unpaid_m', 'fake')), 0,
  'not when the reporter had paid nothing');
select is(pg_temp.alerted(pg_temp.report('minor_m', 'minor_w', 'other')), 0,
  'not for a report that keeps the usual rule');
select is(pg_temp.after('minor'), 'cancelled', 'which refunds nothing');

select pg_temp.call(pg_temp.t('safety'), format(
  'select public.admin_report_action(%L, ''claim'')', pg_temp.t('soon_r')));
select is(pg_temp.alerted(pg_temp.t('soon_r')), 1, 'claiming leaves it up');
select pg_temp.call(pg_temp.t('safety'), format(
  'select public.admin_report_action(%L, ''dismiss'', ''Looked at both accounts.'')',
  pg_temp.t('soon_r')));
select is(pg_temp.alerted(pg_temp.t('soon_r')), 0, 'closing the report clears it');

select * from finish();
rollback;
