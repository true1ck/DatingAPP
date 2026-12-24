-- Closing an account as under age erases nothing while a safety case is open:
-- the other person's call for help and messages stay until it is dealt with,
-- and the erasure then keeps what any erasure keeps.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
grant execute on function pg_temp.t(text) to authenticated;

select set_config('t.safety', tests.create_staff('safety@t861.test', 'safety')::text, true);
select set_config('t.asha', tests.create_member('919800008611', 'active', 'woman')::text, true);
select set_config('t.ravi', tests.create_member('919800008612', 'active', 'man')::text, true);
select set_config('t.new', tests.create_member('919800008613', 'phone_verified')::text, true);
insert into public.verifications (user_id, provider, provider_ref, status, dob, completed_at, step)
values (pg_temp.t('asha'), 'manual', 't861', 'passed', date '1997-05-01', now(), 'done');
select set_config('t.intro', tests.create_intro(pg_temp.t('asha'), pg_temp.t('ravi'),
  'mutual')::text, true);
select set_config('t.date', tests.create_date(pg_temp.t('intro'))::text, true);
-- The date is under way, and he has asked for help.
update public.venue_slots set starts_at = now() - interval '1 hour', booked = 1
where id = (select slot_id from public.dates where id = pg_temp.t('date'));
insert into public.date_checkins (date_id, user_id, due_at, answered_at, answer, escalated_at,
  reason, priority)
values (pg_temp.t('date'), pg_temp.t('ravi'), now(), now(), 'need_help', now(), 'need_help', 'p0')
on conflict (date_id, user_id, outside_window) do update set answered_at = now(),
  answer = 'need_help', escalated_at = now(), reason = 'need_help', priority = 'p0';
insert into public.conversations (date_id, a_id, b_id)
select pg_temp.t('date'), i.a_id, i.b_id from public.introductions i
where i.id = pg_temp.t('intro')
on conflict (date_id) do nothing;
insert into public.messages (id, conversation_id, sender_id, body)
select gen_random_uuid(), c.id, pg_temp.t('ravi'), 'Where are you?'
from public.conversations c where c.date_id = pg_temp.t('date');
insert into public.payments (user_id, date_id, purpose, amount_paise, status, idempotency_key,
  razorpay_payment_id, raw)
values (pg_temp.t('asha'), pg_temp.t('date'), 'date_pass', 39900, 'captured', 't861', 'pay_861',
  '{"id": "pay_861", "amount": 39900, "contact": "+919800008611", "email": "a@t861.test"}');

select tests.authenticate(pg_temp.t('safety'));
select public.admin_close_underage(pg_temp.t('asha'), 'Said on a call that she is 19');
select tests.as_postgres();

-- What member-access does next.
select is(public.record_underage(pg_temp.t('asha'), 'hash-861'), false,
  'a call for help holds the erasure');
select is((select onboarding_state::text || ' ' || (erase_after <= now())::text
    || ' ' || (erasing_at is not null)::text from public.profiles where id = pg_temp.t('asha')),
  'deleted true true', 'the account is closed and due');
select is((select count(*)::int from public.blocked_phones
    where phone_hash = 'hash-861' and reason = 'underage'), 1, 'the number is refused');
update public.profiles set erasing_at = now() - interval '2 hours' where id = pg_temp.t('asha');
select ok(not public.claim_erasures(100) ? current_setting('t.asha'),
  'the nightly erasure leaves it');
select throws_ok(format('select public.erase_member(%L)', pg_temp.t('asha')), 'P0001', 'not_due',
  'and nothing else erases it');
select is((select count(*)::int from public.date_checkins
    where user_id = pg_temp.t('ravi') and escalated_at is not null and resolved_at is null), 1,
  'his call for help is still open');
select is((select count(*)::int from public.messages where sender_id = pg_temp.t('ravi')), 1,
  'and his message is there');

-- Dealt with, and the date's hours over (863_date_under_way.sql).
update public.date_checkins set resolved_at = now(), outcome = 'safe'
where user_id = pg_temp.t('ravi');
update public.venue_slots set starts_at = now() - interval '13 hours'
where id = (select slot_id from public.dates where id = pg_temp.t('date'));
select ok(public.claim_erasures(100) ? current_setting('t.asha'), 'then it is erased');
select is(public.erase_member(pg_temp.t('asha')), true, 'as any account is');
select is((select count(*)::int from public.audit_log l
    where l.action = 'safety_incident_archived' and l.meta ->> 'reason' = 'need_help'), 1,
  'with the call for help on record');
select is((select raw from public.payments where idempotency_key = 't861'),
  '{"id": "pay_861", "amount": 39900}'::jsonb, 'and the money without who paid');

-- With nothing to hold it, one never checked is closed and may go at once.
select is(public.record_underage(pg_temp.t('new'), 'hash-861-new'), true, 'no case, no wait');
select is((select onboarding_state::text from public.profiles where id = pg_temp.t('new')),
  'deleted', 'closed first all the same');
select is(public.erase_member(pg_temp.t('new')), true, 'and erased');
select is(public.record_underage(pg_temp.t('new'), null), true, 'safe to repeat');

select ok(has_function_privilege('service_role', 'public.record_underage(uuid,text)', 'execute'),
  'the functions may close one');
select ok(not has_function_privilege(r, 'public.record_underage(uuid,text)', 'execute'),
  r || ' may not')
from unnest(array['anon', 'authenticated']) as r;

select * from finish();
rollback;
