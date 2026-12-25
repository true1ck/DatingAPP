-- Support is not told when a report was made, and "safety" as the reason of a
-- refund is read only by those who work safety.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
create function pg_temp.call(p_who text, p_sql text) returns jsonb language plpgsql as $$
declare v_out jsonb;
begin
  perform tests.authenticate(current_setting('t.' || p_who)::uuid);
  execute p_sql into v_out;
  perform tests.as_postgres();
  return v_out;
end $$;
create function pg_temp.page(p_who text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.admin_member(%L)', pg_temp.t('xavier')));
$$;
create function pg_temp.date_with(p_page jsonb, p_name text) returns jsonb language sql as $$
  select d from jsonb_array_elements(p_page -> 'dates') d
  where d #>> '{with,first_name}' = p_name;
$$;
create function pg_temp.alerts(p_who text) returns text language sql as $$
  select pg_temp.call(p_who, $q$
    select to_jsonb(coalesce(string_agg(kind, ' ' order by kind), 'none'))
    from public.ops_alerts
    where kind in ('report_p0', 'report_p1', 'reported_has_dates', 'late_refund',
                   'partner_held', 'support_safety')$q$) #>> '{}';
$$;

delete from public.ops_alerts;
select set_config('t.safety', tests.create_staff('safety@t917.test', 'safety')::text, true);
select set_config('t.support', tests.create_staff('support@t917.test', 'support')::text, true);
select set_config('t.owner', tests.create_staff('owner@t917.test', 'owner')::text, true);
select set_config('t.xavier', tests.create_member('919800091701', 'active', 'man')::text, true);
select set_config('t.yamini', tests.create_member('919800091702', 'active', 'woman')::text, true);
update public.profiles set first_name = 'Xavier' where id = pg_temp.t('xavier');
update public.profiles set first_name = 'Yamini' where id = pg_temp.t('yamini');
select set_config('t.intro', tests.create_intro(pg_temp.t('xavier'), pg_temp.t('yamini'),
  'mutual')::text, true);
select set_config('t.date', tests.create_date(pg_temp.t('intro'))::text, true);
insert into public.payments (user_id, date_id, purpose, amount_paise, status,
  razorpay_order_id, razorpay_payment_id, idempotency_key)
values (pg_temp.t('xavier'), pg_temp.t('date'), 'date_pass', 39900, 'captured', 'order_t917',
  'pay_t917', gen_random_uuid()::text);

select pg_temp.call('yamini', format(
  'select public.report_user(%L, ''date'', %L, ''harassment'', ''private words'')',
  pg_temp.t('xavier'), pg_temp.t('date')));
select public.raise_alert(k, 'warn', k || ':t917', 'x')
from unnest(array['report_p0', 'reported_has_dates', 'late_refund', 'partner_held',
                  'support_safety']) k
where not exists (select 1 from public.ops_alerts a where a.kind = k);

---------------------------------------------------------------------------
-- The member page
---------------------------------------------------------------------------
select set_config('t.page', pg_temp.page('support')::text, true);
create temp view page as select current_setting('t.page')::jsonb as p;
select is((select p #>> '{reports_about,0,category}' from page), 'harassment',
  'support sees there is a report');
select ok((select not (p -> 'reports_about' -> 0) ? 'created_at' from page),
  'but not when it was made');
select is((select pg_temp.date_with(p, 'Yamini') ->> 'status' from page), 'cancelled',
  'and that the date is off');
select is((select pg_temp.date_with(p, 'Yamini') ->> 'cancelled_at' from page), null,
  'not when');
select set_config('t.seen', pg_temp.page('safety')::text, true);
create temp view seen as select current_setting('t.seen')::jsonb as p;
select isnt((select p #>> '{reports_about,0,created_at}' from seen), null,
  'safety sees when the report was made');
select isnt((select pg_temp.date_with(p, 'Yamini') ->> 'cancelled_at' from seen), null,
  'and when the date went');

---------------------------------------------------------------------------
-- Alerts
---------------------------------------------------------------------------
select is(pg_temp.alerts('support'), 'support_safety', 'no alert of a report for support');
select is(pg_temp.alerts('safety'),
  'late_refund partner_held report_p0 report_p1 reported_has_dates support_safety',
  'safety reads them all');
select is(pg_temp.alerts('owner'), pg_temp.alerts('safety'), 'and so does the owner');

---------------------------------------------------------------------------
-- Why money went back
---------------------------------------------------------------------------
select is((select reason from public.refunds r join public.payments p on p.id = r.payment_id
  where p.date_id = pg_temp.t('date')), 'safety', 'the refund is for safety');
select tests.authenticate(pg_temp.t('xavier'));
select throws_ok('select reason from public.refunds', '42501', null,
  'the reported member cannot read why');
select is((select count(*)::int from (select id, payment_id, amount_paise, status, created_at
  from public.refunds) x), 1, 'their refund itself is still theirs to read');
select tests.as_postgres();
select tests.authenticate(pg_temp.t('support'));
select throws_ok('select reason from public.refunds', '42501', null, 'nor can support');
select tests.as_postgres();

insert into public.refunds (payment_id, amount_paise, reason, status)
select id, 1, 'support', 'failed' from public.payments where razorpay_order_id = 'order_t917';
select is((select string_agg(f ->> 'reason', ' ' order by f ->> 'reason')
    from jsonb_array_elements(public.export_data(pg_temp.t('xavier'))
      #> '{payments,0,refunds}') f),
  'cancelled support', 'their copy says no more than that, and keeps other reasons');

select * from finish();
rollback;
