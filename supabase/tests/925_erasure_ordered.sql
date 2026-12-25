-- An erasure the owner orders cannot be taken back by the member, and is still
-- picked up by the night's run. One the member asked for can be.
begin;
select no_plan();

select set_config('t.own', tests.create_staff('own925@staff.test', 'owner')::text, true);
select set_config('t.a', tests.create_member('+919800092501', 'active', 'woman')::text, true);
select set_config('t.b', tests.create_member('+919800092502', 'active', 'man')::text, true);

select tests.authenticate(current_setting('t.own')::uuid);
select lives_ok(format($$ select public.admin_erase_member(%L, 'Asked by letter.') $$,
  current_setting('t.a')), 'the owner orders it');
select tests.authenticate(current_setting('t.a')::uuid);
select throws_ok($$ select public.restore_my_account() $$, 'P0001', 'too_late',
  'she cannot bring it back');
select is(public.get_onboarding() ->> 'erasing', 'true', 'and the app is told not to offer it');
select tests.as_postgres();
select ok(public.claim_erasures(100) ? current_setting('t.a'), 'and tonight''s run takes it');

select public.delete_account(current_setting('t.b')::uuid);
select tests.authenticate(current_setting('t.b')::uuid);
select lives_ok($$ select public.restore_my_account() $$, 'his own deletion can be taken back');
select tests.as_postgres();

select * from finish();
rollback;
