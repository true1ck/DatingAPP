-- Support's copy of a member page says nothing about who reported whom. Views
-- of a member don't fill the history, and a date with an account since erased is
-- still there for the one who stays.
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
create function pg_temp.page(p_who text, p_member text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.admin_member(%L)', pg_temp.t(p_member)));
$$;
create function pg_temp.entry(p_page jsonb, p_action text) returns jsonb language sql as $$
  select e from jsonb_array_elements(p_page -> 'audit') as e where e ->> 'action' = p_action
  limit 1;
$$;

select set_config('t.safety', tests.create_staff('safety@t870.test', 'safety')::text, true);
select set_config('t.support', tests.create_staff('support@t870.test', 'support')::text, true);
select set_config('t.asha', tests.create_member('919800008701', 'active', 'woman')::text, true);
select set_config('t.ravi', tests.create_member('919800008702', 'active', 'man')::text, true);
update public.profiles set first_name = 'Asha' where id = pg_temp.t('asha');
update public.profiles set first_name = 'Ravi' where id = pg_temp.t('ravi');
select set_config('t.intro', tests.create_intro(pg_temp.t('asha'), pg_temp.t('ravi'),
  'mutual')::text, true);
select set_config('t.date', tests.create_date(pg_temp.t('intro'))::text, true);

-- Asha asks for help on the date, reports Ravi, and safety suspends him.
insert into public.date_checkins (date_id, user_id, due_at, answered_at, answer, priority,
  reason, escalated_at)
values (pg_temp.t('date'), pg_temp.t('asha'), now(), now(), 'need_help', 'p0', 'need_help',
  now())
on conflict (date_id, user_id, outside_window) do update
  set answered_at = excluded.answered_at, answer = excluded.answer,
      priority = excluded.priority, reason = excluded.reason,
      escalated_at = excluded.escalated_at;
select set_config('t.report', public.file_report(pg_temp.t('asha'), pg_temp.t('ravi'), 'chat',
  null, 'harassment', 'He followed me.', 'p1')::text, true);
select public.cancel_booking(pg_temp.t('date'), 'safety', pg_temp.t('asha'), null, 'rules',
  true);
select pg_temp.call('safety', format(
  'select public.admin_report_action(%L, ''suspend'', ''Asha says he followed her home'')',
  pg_temp.t('report')));

select set_config('t.page', pg_temp.page('support', 'ravi')::text, true);
create temp view page as select current_setting('t.page')::jsonb as p;

select ok((select p::text !~* 'followed' from page), 'nothing safety wrote');
select ok((select not (p -> 'reports_about' -> 0) ? 'reporter_id' from page),
  'not who reported');
select is((select p #>> '{reports_about,0,resolution}' from page), 'suspend',
  'the decision without its note');
select is((select p #>> '{reports_about,0,category}' from page), 'harassment',
  'and what kind of report');
select is((select p #>> '{account,suspend_reason}' from page), null, 'no reason for suspension');
select ok((select p #> '{account,suspended_at}' <> 'null'::jsonb from page),
  'though that they are suspended');
select is((select pg_temp.entry(p, 'member_suspended') #>> '{meta,reason}' from page), null,
  'nor in the history');
select is((select p #>> '{dates,0,cancel_kind}' from page), null,
  'the date does not say safety');
select is((select jsonb_array_length(p -> 'incidents') from page), 0,
  'the other person''s call for help is not shown');
select is(jsonb_array_length(pg_temp.page('support', 'asha') -> 'reports_by'), 0,
  'nor, on her page, what she reported');
select is(jsonb_array_length(pg_temp.page('support', 'asha') -> 'incidents'), 1,
  'her own call for help is');

select set_config('t.seen', pg_temp.page('safety', 'ravi')::text, true);
create temp view seen as select current_setting('t.seen')::jsonb as p;
select is((select p #>> '{reports_about,0,reporter_id}' from seen), pg_temp.t('asha')::text,
  'safety still sees who');
select is((select p #>> '{account,suspend_reason}' from seen), 'Asha says he followed her home',
  'and why');
select is((select p #>> '{dates,0,cancel_kind}' from seen), 'safety', 'and why the date went');
select is((select jsonb_array_length(p -> 'incidents') from seen), 1, 'and the call for help');
select is(jsonb_array_length(pg_temp.page('safety', 'asha') -> 'reports_by'), 1,
  'and what a member reported');

-- A refund made for safety reads as a cancellation to support.
insert into public.payments (user_id, date_id, purpose, amount_paise, status,
  razorpay_order_id, razorpay_payment_id, idempotency_key)
values (pg_temp.t('ravi'), pg_temp.t('date'), 'date_pass', 39900, 'refunded', 'order_t870',
  'pay_t870', gen_random_uuid()::text);
insert into public.refunds (payment_id, amount_paise, reason)
select id, 39900, 'safety' from public.payments where razorpay_order_id = 'order_t870';
select is(pg_temp.call('support', format('select public.admin_member_payments(%L)',
  pg_temp.t('ravi'))) #>> '{0,refunds,0,reason}', 'cancelled', 'refund reason for support');
select is(pg_temp.call('safety', format('select public.admin_member_payments(%L)',
  pg_temp.t('ravi'))) #>> '{0,refunds,0,reason}', 'safety', 'and for safety');

-- Looking at a member is recorded, not listed.
select public.audit('staff', 'selfie_viewed', 'profile', pg_temp.t('ravi')::text);
select public.audit('staff', 'match_member_viewed', 'profile', pg_temp.t('ravi')::text);
select public.audit('staff', 'match_suggestions_viewed', 'profile', pg_temp.t('ravi')::text);
select is((select count(*)::int from jsonb_array_elements(
    pg_temp.page('safety', 'ravi') -> 'audit') e
  where e ->> 'action' in ('selfie_viewed', 'match_member_viewed', 'match_suggestions_viewed')),
  0, 'views are not history');

---------------------------------------------------------------------------
-- The other account is erased
---------------------------------------------------------------------------
select set_config('t.meena', tests.create_member('919800008703', 'active', 'woman')::text, true);
select set_config('t.vivek', tests.create_member('919800008704', 'active', 'man')::text, true);
select set_config('t.intro2', tests.create_intro(pg_temp.t('meena'), pg_temp.t('vivek'),
  'mutual')::text, true);
select set_config('t.date2', tests.create_date(pg_temp.t('intro2'))::text, true);
select public.close_member(pg_temp.t('vivek'), 'delete');
select is(pg_temp.page('support', 'meena') #>> '{dates,0,closed_account}', 'other',
  'before it is erased the date says whose account closed');
update public.profiles set onboarding_state = 'deleted', deleted_at = now(), erase_after = now()
where id = pg_temp.t('vivek');
select ok(public.erase_member(pg_temp.t('vivek')), 'erased');

select set_config('t.left', pg_temp.page('support', 'meena')::text, true);
create temp view meena as select current_setting('t.left')::jsonb as p;
select is((select jsonb_array_length(p -> 'dates') from meena), 0, 'the date went with them');
select is((select pg_temp.entry(p, 'date_with_closed_account') #>> '{date,venue_name}'
  from meena), 'Test Cafe', 'but her history says there was one, and where');
select is((select pg_temp.entry(p, 'date_with_closed_account') #>> '{meta,cancel_kind}'
  from meena), 'account', 'and why it was called off');
select ok((select pg_temp.entry(p, 'date_with_closed_account') #>> '{date,starts_at}'
  is not null from meena), 'and when it was to be');
select ok((select (p -> 'audit')::text !~ pg_temp.t('vivek')::text from meena),
  'with nothing about the one who went');

select * from finish();
rollback;
