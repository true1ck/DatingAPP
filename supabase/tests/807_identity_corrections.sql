begin;
select plan(12);

select set_config('t.safety', tests.create_staff('safety@t807.test', 'safety')::text, true);
select set_config('t.support', tests.create_staff('support@t807.test', 'support')::text, true);
select set_config('t.member', tests.create_member('919800008071', 'active')::text, true);
update public.profiles set first_name = 'Meera', birth_date = date '1996-03-04'
where id = current_setting('t.member')::uuid;
insert into public.verifications (user_id, provider, provider_ref, status, dob, doc_gender,
  completed_at, step)
values (current_setting('t.member')::uuid, 'manual', 't807', 'passed', date '1996-03-04', 'man',
  now(), 'done');
update public.private_details set legal_name = 'Meera Nayr'
where user_id = current_setting('t.member')::uuid;

select tests.authenticate(current_setting('t.support')::uuid);
select throws_ok($$ select public.admin_identity(current_setting('t.member')::uuid) $$,
  'P0001', 'not_allowed', 'support can''t read identity records here');

select tests.authenticate(current_setting('t.safety')::uuid);
select is(public.admin_identity(current_setting('t.member')::uuid) ->> 'legal_name',
  'Meera Nayr', 'safety reads the record');
select throws_ok($$ select public.admin_identity_correct(current_setting('t.member')::uuid,
  (current_date - interval '18 years')::date, 'Meera Nair', 'woman', 'Typo on the call') $$,
  'P0001', 'underage_dob', 'a correction can''t make them under age');
select throws_ok($$ select public.admin_identity_correct(current_setting('t.member')::uuid,
  date '1996-04-03', 'Meera Nair', 'woman', 'ok') $$, 'P0001', 'reason_required', 'say why');
select lives_ok($$ select public.admin_identity_correct(current_setting('t.member')::uuid,
  date '1996-04-03', 'Meera Nair', 'woman', 'Day and month were swapped on the call') $$,
  'a typo is corrected');

select tests.as_postgres();
select is((select p.birth_date::text || ' ' || d.legal_name || ' ' || v.doc_gender
  from public.profiles p join public.private_details d on d.user_id = p.id
  join public.verifications v on v.user_id = p.id
  where p.id = current_setting('t.member')::uuid), '1996-04-03 Meera Nair woman',
  'everywhere it is kept');
select is((select meta -> 'changed' from public.audit_log where action = 'identity_corrected'
  and target_id = current_setting('t.member')),
  '["dob", "legal_name", "doc_gender"]'::jsonb, 'audited by field, without the values');

-- A check by video call records no name: the date alone can still be put right.
select tests.as_postgres();
update public.private_details set legal_name = null
where user_id = current_setting('t.member')::uuid;
select tests.authenticate(current_setting('t.safety')::uuid);
select lives_ok($$ select public.admin_identity_correct(current_setting('t.member')::uuid,
  date '1996-04-04', '', 'woman', 'One digit of the date was wrong') $$,
  'no name is asked for where none was recorded');
select tests.as_postgres();

insert into public.blocked_phones (phone_hash, reason, expires_at)
values ('t807hash', 'underage', now() + interval '30 days'),
       ('t807ban', 'banned', now() + interval '30 days');
select throws_ok($$ select public.unblock_underage('+919800008079', 't807ban', 'Mistake',
  current_setting('t.safety')::uuid) $$, 'P0001', 'not_blocked', 'only an under-age block');
select throws_ok($$ select public.unblock_underage('+919800008071', 't807hash', 'Mistake',
  current_setting('t.safety')::uuid) $$, 'P0001', 'still_removing', 'not while erasing');
select public.unblock_underage('+919800008079', 't807hash', 'Wrong year typed',
  current_setting('t.safety')::uuid);
select is((select count(*)::int from public.blocked_phones where phone_hash = 't807hash'), 0,
  'the block is lifted');
select tests.authenticate(current_setting('t.safety')::uuid);
select throws_ok($$ select public.unblock_underage('+919800008079', 'x', 'Mistake',
  current_setting('t.safety')::uuid) $$, '42501', null, 'only the function may call it');

select * from finish();
rollback;
