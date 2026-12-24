begin;
select plan(5);

select set_config('t.safety', tests.create_staff('safety@t804.test', 'safety')::text, true);
select set_config('t.support', tests.create_staff('support@t804.test', 'support')::text, true);
select set_config('t.member', tests.create_member('919800008040', 'active')::text, true);

update public.profiles set suspended_at = now() - interval '1 hour', suspend_reason = 'Reported'
where id = current_setting('t.member')::uuid;
insert into public.support_requests (reference, user_id, topic, message, created_at)
values ('ML-804A', current_setting('t.member')::uuid, 'help',
  'Why can I not book a date any more?', now() - interval '30 minutes');
insert into public.support_requests (reference, user_id, topic, message, created_at)
values ('ML-804B', current_setting('t.member')::uuid, 'payment',
  'Where is the receipt for last month?', now() - interval '2 days');

select tests.authenticate(current_setting('t.safety')::uuid);
select is(jsonb_array_length(public.admin_member(current_setting('t.member')::uuid) -> 'support'),
  1, 'safety sees what was written while suspended');
select public.admin_unsuspend(current_setting('t.member')::uuid, 'Cleared after a call.');
select is(public.admin_member(current_setting('t.member')::uuid) #>> '{support,0,reference}',
  'ML-804A', 'and still sees it once the suspension is lifted');
select is(jsonb_array_length(public.admin_member(current_setting('t.member')::uuid) -> 'support'),
  1, 'but not the rest');

select tests.as_postgres();
insert into public.reports (reporter_id, reported_id, context_type, category, details, priority,
  status, assigned_to)
values (null, current_setting('t.member')::uuid, 'profile', 'other', 'x', 'p2', 'in_review',
  current_setting('t.safety')::uuid);
select set_config('t.report', (select id::text from public.reports
  where reported_id = current_setting('t.member')::uuid), true);
select tests.authenticate(current_setting('t.safety')::uuid);
select is(public.admin_safety_holders() ->> current_setting('t.report'), 'safety@t804.test',
  'a report says who has it');
select tests.authenticate(current_setting('t.support')::uuid);
select throws_ok($$ select public.admin_safety_holders() $$, 'P0001', 'not_allowed',
  'to the safety team');

select * from finish();
rollback;
