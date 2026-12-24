-- A verified member found to be under age is closed as the identity call closes
-- one: dates off, everyone refunded, the number to be refused, the account to be
-- erased and the person told. Only safety and the owner can do it.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
create function pg_temp.call(p_who text, p_sql text) returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(current_setting('t.' || p_who)::uuid);
  begin
    execute p_sql into v_out;
  exception when sqlstate 'P0001' then
    get stacked diagnostics v_out = message_text;
  end;
  perform tests.as_postgres();
  return v_out;
end $$;
create function pg_temp.shut(p_who text, p_member text, p_more text default '') returns text
language sql as $$
  select pg_temp.call(p_who, format(
    'select public.admin_close_underage(%L, ''Said on a call that she is 19''%s)',
    pg_temp.t(p_member), p_more));
$$;

select set_config('t.safety', tests.create_staff('safety@t830.test', 'safety')::text, true);
select set_config('t.support', tests.create_staff('support@t830.test', 'support')::text, true);
select set_config('t.reviewer', tests.create_staff('reviewer@t830.test', 'reviewer')::text, true);
select set_config('t.asha', tests.create_member('919800008301', 'active', 'woman')::text, true);
select set_config('t.ravi', tests.create_member('919800008302', 'active', 'man')::text, true);
select set_config('t.new', tests.create_member('919800008303', 'phone_verified')::text, true);
select set_config('t.banned', tests.create_member('919800008304', 'active')::text, true);
update public.profiles set banned_from = 'active', onboarding_state = 'banned'
where id = pg_temp.t('banned');

insert into public.verifications (user_id, provider, provider_ref, status, dob, completed_at, step)
select x.id, 'manual', 't830-' || x.id, 'passed', date '1997-05-01', now(), 'done'
from unnest(array[pg_temp.t('asha'), pg_temp.t('banned')]) as x(id);

select set_config('t.intro', tests.create_intro(pg_temp.t('asha'), pg_temp.t('ravi'),
  'mutual')::text, true);
select set_config('t.date', tests.create_date(pg_temp.t('intro'))::text, true);
-- A date four hours off: cancelling it herself would have forfeited her pass.
update public.venue_slots set starts_at = now() + interval '4 hours', booked = 1
where id = (select slot_id from public.dates where id = pg_temp.t('date'));
insert into public.payments (user_id, date_id, purpose, amount_paise, status, idempotency_key,
  razorpay_payment_id)
values (pg_temp.t('asha'), pg_temp.t('date'), 'date_pass', 39900, 'captured', 't830-a', 'pay_830a');
insert into auth.sessions (id, user_id, created_at) values (gen_random_uuid(), pg_temp.t('asha'), now());
select set_config('t.report', public.file_report(null, pg_temp.t('asha'), 'profile',
  pg_temp.t('asha'), 'underage', 'Looks very young', 'p0')::text, true);

---------------------------------------------------------------------------
-- Who may, and when not
---------------------------------------------------------------------------
select is(pg_temp.shut('support', 'asha'), 'not_allowed', 'not support');
select is(pg_temp.shut('reviewer', 'asha'), 'not_allowed', 'not a reviewer');
select is(pg_temp.shut('asha', 'ravi'), 'not_allowed', 'not a member');
select is(pg_temp.call('safety', format('select public.admin_close_underage(%L, ''no'')',
  pg_temp.t('asha'))), 'reason_required', 'say how you know');
select is(pg_temp.call('safety', format(
  'select public.admin_close_underage(%L, ''Her PAN is ABCDE1234F'')', pg_temp.t('asha'))),
  'id_number', 'without an ID number');
select is(pg_temp.shut('safety', 'asha', ', date ''1990-01-01'''), 'not_underage',
  'a date of birth that makes her old enough stops it');
select is(pg_temp.shut('safety', 'new'), 'not_verified', 'an unchecked account goes to the call');
select is(pg_temp.shut('safety', 'banned'), 'banned', 'a ban is not shortened to 90 days');
select is(pg_temp.shut('safety', 'safety'), 'not_allowed', 'nor your own account');
select is((select onboarding_state::text from public.profiles where id = pg_temp.t('asha')),
  'active', 'nothing was done by any of those');

---------------------------------------------------------------------------
-- Closing it
---------------------------------------------------------------------------
select is(pg_temp.shut('safety', 'asha', format(', (current_date - interval ''19 years'')::date, %L',
  pg_temp.t('report')))::jsonb ->> 'dates_cancelled', '1', 'safety closes it from the report');
select is((select onboarding_state::text || ' ' || (erasing_at is not null)::text
  || ' ' || (erase_after is null)::text from public.profiles where id = pg_temp.t('asha')),
  'deleted true true', 'closed, not left for the 30-day erasure that blocks no number');
select is((select status::text from public.dates where id = pg_temp.t('date')), 'cancelled',
  'her date is off');
select is((select sum(r.amount_paise)::int from public.refunds r join public.payments p
  on p.id = r.payment_id where p.user_id = pg_temp.t('asha')), 39900, 'and her pass goes back');
select is((select count(*)::int from auth.sessions where user_id = pg_temp.t('asha')), 0,
  'she is signed out');
select is((select action from public.access_changes where user_id = pg_temp.t('asha')
  and done_at is null), 'erase_underage', 'the number is blocked and the account erased');
select is((select status::text || ' | ' || resolution from public.reports
  where id = pg_temp.t('report')), 'actioned | underage: Said on a call that she is 19',
  'the report is closed');
select is((select meta ->> 'reason' from public.audit_log where action = 'closed_as_underage'
  and target_id = current_setting('t.asha')), 'Said on a call that she is 19', 'and audited');
select ok(not exists (select 1 from public.audit_log where action = 'closed_as_underage'
  and target_id = current_setting('t.asha') and meta ?| array['dob', 'birth_date']),
  'without the date of birth');
select is(pg_temp.call('asha', 'select public.restore_my_account()'), 'too_late',
  'she cannot take it back');
select is(pg_temp.shut('safety', 'asha'), 'already_ordered', 'and it is done once');

---------------------------------------------------------------------------
-- She is told, by text, and the number is not kept
---------------------------------------------------------------------------
update public.notification_templates set dlt_template_id = 'dlt-age'
where kind = 'account_closed_age';
create temp table due as
select x from jsonb_array_elements(public.claim_push(500)) as x
where x ->> 'kind' = 'account_closed_age';
select is((select count(*)::int from due), 1, 'one text is due');
select is((select x #>> '{sms,phone}' from due), '+919800008301', 'to her number');
select is((select x #>> '{sms,template_id}' from due), 'dlt-age', 'on its registered template');
select is((select user_id from public.notifications where kind = 'account_closed_age'), null,
  'held apart from the account, so erasing it leaves the text to go');
select public.record_sends(jsonb_build_array(jsonb_build_object('id', (select x ->> 'id' from due),
  'result', 'done')));
select ok((select not (payload ? 'to_phone') from public.notifications
  where kind = 'account_closed_age'), 'once sent, the number is taken out');

select * from finish();
rollback;
