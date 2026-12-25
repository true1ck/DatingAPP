-- The record DigiLocker was asked for, and the way out of it.
begin;
select no_plan();

select set_config('t.asha', tests.create_member('919800009431', 'phone_verified')::text, true);
insert into public.invites (code, redeemed_by, redeemed_at)
values ('DIGI9431', current_setting('t.asha')::uuid, now());
insert into public.verifications (user_id, provider, provider_ref, step, provider_state, selfie_at)
values (current_setting('t.asha')::uuid, 'cashfree', 'ref-943', 'digilocker',
  '{"link_id": "l-943", "document": "driving_licence"}', now());

select is((select public.claim_verification_checks(5) -> 0 ->> 'document'), 'driving_licence',
  'the sweep is told which record to read');

select tests.authenticate(current_setting('t.asha')::uuid);
select is(public.verification_without_digilocker() ->> 'step', 'call',
  'someone who can''t use DigiLocker goes to the call');
select is(public.get_verification() ->> 'step', 'call', 'and waits for it');
select throws_ok($$ select public.verification_without_digilocker() $$, 'P0001', 'not_pending',
  'once');
select tests.as_postgres();
select is((select public.claim_verification_checks(5)), '[]'::jsonb,
  'the sweep leaves it to the person');
select tests.create_staff('owner@943.test', 'owner') as owner \gset
select tests.authenticate(:'owner');
select ok(public.admin_verification_queue()::text like '%' || current_setting('t.asha') || '%',
  'staff see it in the call queue');
select tests.as_postgres();

select * from finish();
rollback;
