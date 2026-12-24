begin;
select plan(10);

select set_config('t.safety', tests.create_staff('safety@t802.test', 'safety')::text, true);
select set_config('t.member', tests.create_member('919800008020', 'phone_verified', null)::text, true);
insert into public.verifications (user_id, provider, provider_ref, status, step)
values (current_setting('t.member')::uuid, 'manual', 'ref-802', 'pending', 'call');
select set_config('t.check',
  (select id::text from public.verifications where provider_ref = 'ref-802'), true);

select tests.authenticate(current_setting('t.safety')::uuid);
select throws_ok(format($$
  select public.admin_verify_member(%L, 'pass', date '1995-05-05', 'Arvind 1234 5678 9012',
    'aadhaar', '9012', true) $$, current_setting('t.check')),
  'P0001', 'name_digits', 'a number is refused in the name box');
select throws_ok(format($$
  select public.admin_verify_member(%L, 'fail', null, null, null, null, false,
    'PAN ABCDE1234F does not match') $$, current_setting('t.check')),
  'P0001', 'id_number', 'and a whole ID number in the reason');
select throws_ok(format($$
  select public.admin_verification_missed(%L, 'Aadhaar 1234-5678-9012, no answer') $$,
  current_setting('t.check')), 'P0001', 'id_number', 'and in a missed-call note');
select lives_ok(format($$
  select public.admin_verification_missed(%L, 'No answer on +91 98765 43210 at 10:30') $$,
  current_setting('t.check')), 'a phone number and a time are not ID numbers');

select tests.as_postgres();
select ok(public.holds_id_number('123412341234'), 'twelve digits together');
select ok(public.holds_id_number('passport K1234567'), 'a passport number');
select ok(not public.holds_id_number('ID ending 9012, born 12-03-1999'), 'the last four are fine');
update public.private_details set legal_name = 'Meera 4444 3333 2222'
where user_id = current_setting('t.member')::uuid;
select is((select legal_name from public.private_details
           where user_id = current_setting('t.member')::uuid), null,
  'a result from outside is kept without a name that holds digits');

select tests.authenticate(current_setting('t.safety')::uuid);
select lives_ok(format($$
  select public.admin_verify_member(%L, 'pass', date '1995-05-05', 'Arvind Kumar', 'aadhaar',
    '9012', true) $$, current_setting('t.check')), 'a name passes');
select tests.as_postgres();
select is((select legal_name from public.private_details
           where user_id = current_setting('t.member')::uuid), 'Arvind Kumar', 'and is kept');

select * from finish();
rollback;
