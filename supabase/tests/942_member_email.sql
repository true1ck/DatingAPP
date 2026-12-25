-- A member gives an address, confirms it with a code, and mail reaches it.
begin;
select no_plan();
-- An installed server may have no email service; all of this is rolled back.
update public.app_config set value = 'null' where key = 'host_services';

select set_config('t.asha', tests.create_member('919800009421', 'active')::text, true);
select set_config('t.ravi', tests.create_member('919800009422', 'active', 'man')::text, true);
delete from public.notifications;

create function pg_temp.code() returns text language sql as $$
  select payload ->> 'code' from public.notifications where kind = 'email_code'
  order by payload ->> 'code' is null, scheduled_for desc, id desc limit 1;
$$;

select tests.authenticate(current_setting('t.asha')::uuid);
select is(public.my_email(), '{"email": null, "pending": null, "available": true}'::jsonb,
  'none to begin with');
select throws_ok($$ select public.start_email('asha at example') $$, 'P0001', 'invalid_email',
  'something that is no address is refused');
select throws_ok($$ update public.private_details set email = 'someone@else.test' $$,
  'P0001', 'email_unconfirmed', 'an address can''t be written without its code');

select is(public.start_email('  Asha@Example.Test ') ->> 'confirmed', 'false', 'a code is sent');
select is(public.my_email() ->> 'pending', 'asha@example.test', 'it waits');
select is(public.my_email() ->> 'email', null, 'and nothing is sent there yet');
select tests.as_postgres();
select matches(pg_temp.code(), '^[0-9]{6}$', 'six figures');
select is((select x ->> 'email' from jsonb_array_elements(public.claim_emails(5)) x),
  'asha@example.test', 'the code goes to the new address');
select set_config('t.code', pg_temp.code(), true);

select tests.authenticate(current_setting('t.asha')::uuid);
select is(public.confirm_email(case when current_setting('t.code') = '000000' then '000001'
                                    else '000000' end) ->> 'message', 'code_invalid',
  'a wrong code is answered');
select tests.as_postgres();
select is((select tries::int from public.email_checks), 1, 'and counted');
select tests.authenticate(current_setting('t.asha')::uuid);
select is(public.confirm_email(' ' || current_setting('t.code') || ' ') ->> 'email',
  'asha@example.test', 'the right one confirms it');
select is(public.my_email() ->> 'email', 'asha@example.test', 'the address is theirs');
select is(public.my_email() ->> 'pending', null, 'and nothing waits');
select is(public.confirm_email(current_setting('t.code')) ->> 'message', 'code_expired',
  'a code works once');
select is(public.start_email('asha@example.test') ->> 'confirmed', 'true',
  'the same address again needs none');

-- Too many wrong tries.
select public.start_email('other@example.test');
select public.confirm_email('x'), public.confirm_email('x'), public.confirm_email('x'),
  public.confirm_email('x'), public.confirm_email('x');
select tests.as_postgres();
select set_config('t.code', pg_temp.code(), true);
select tests.authenticate(current_setting('t.asha')::uuid);
select is(public.confirm_email(current_setting('t.code')) ->> 'message', 'too_many_tries',
  'after five the code is no good');

-- Five an hour.
select lives_ok($$ select public.start_email('a1@example.test'),
  public.start_email('a2@example.test'), public.start_email('a3@example.test') $$,
  'five codes in an hour');
select throws_ok($$ select public.start_email('a4@example.test') $$, 'P0001', 'rate_limited',
  'and no sixth');

-- Receipts, the copy and the year's warning reach it.
select tests.as_postgres();
delete from public.notifications;
select public.enqueue_notification(current_setting('t.asha')::uuid, 'payment_receipt',
  '{"heading": "Receipt"}', 'email', now(), true);
select is((select x ->> 'email' from jsonb_array_elements(public.claim_emails(5)) x
           where x ->> 'kind' = 'payment_receipt'), 'asha@example.test', 'a receipt reaches it');

insert into public.data_requests (user_id, kind, status)
values (current_setting('t.asha')::uuid, 'export', 'processing'),
       (current_setting('t.ravi')::uuid, 'export', 'processing');
select public.finish_export(d.id, d.user_id || '/copy.json', null)
from public.data_requests d;
select is((select count(*)::int from public.notifications
           where kind = 'export_ready' and channel = 'email'
             and user_id = current_setting('t.asha')::uuid), 1,
  'the copy being ready is said by email');
select is((select count(*)::int from public.notifications
           where kind = 'export_ready' and channel = 'email'
             and user_id = current_setting('t.ravi')::uuid), 0,
  'to nobody without an address');

update public.profiles set last_active_at = '2025-12-20 09:00+05:30'
where id in (current_setting('t.asha')::uuid, current_setting('t.ravi')::uuid);
select public.inactivity_clock('2026-12-15 09:00+05:30');
select is((select string_agg(channel::text, ',' order by channel::text) from public.notifications
           where kind = 'account_erase_notice' and user_id = current_setting('t.asha')::uuid),
  'email,push,sms', 'the warning goes by email too');
select is((select string_agg(channel::text, ',' order by channel::text) from public.notifications
           where kind = 'account_erase_notice' and user_id = current_setting('t.ravi')::uuid),
  'push,sms', 'for those who gave an address');
select matches((select body from public.notifications
                where kind = 'account_erase_notice' and channel = 'email'),
  'deleted on 22 December 2026', 'naming the day: a week from the first warning');

-- A closed account still says where its appeal is to be answered.
update public.profiles set onboarding_state = 'banned'
where id = current_setting('t.ravi')::uuid;
select tests.authenticate(current_setting('t.ravi')::uuid);
select lives_ok($$ update public.private_details set email = 'ravi@example.test' $$,
  'a closed account writes its own');
select tests.as_postgres();

select tests.authenticate(current_setting('t.asha')::uuid);
select public.remove_email();
select is(public.my_email() ->> 'email', null, 'it can be taken away');
select tests.as_postgres();

-- A server with no email says so.
update public.app_config set value = '{"email": false}'::jsonb where key = 'host_services';
select tests.authenticate(current_setting('t.asha')::uuid);
select is(public.my_email() ->> 'available', 'false', 'not available here');
select throws_ok($$ select public.start_email('asha@example.test') $$,
  'P0001', 'email_unavailable', 'and no code is promised');
select tests.as_postgres();

select * from finish();
rollback;
