-- Refused as under age: told in the app by their own sign-in, and by one text
-- to their own number. Nobody else learns anything.
begin;
select no_plan();

create temp table t (name text primary key, id uuid);
insert into t values
  ('kid', tests.create_member('919800009411', 'phone_verified')),
  ('other', tests.create_member('919800009412', 'phone_verified'));
create function pg_temp.t(p text) returns uuid language sql as
  'select id from t where name = p';
delete from public.notifications;

select tests.authenticate(pg_temp.t('kid'));
select is(public.my_refusal(), null, 'nobody is refused to begin with');
select tests.as_postgres();

select public.record_underage(pg_temp.t('kid'), 'hash-of-the-kid');

select is((select count(*)::int from public.notifications
           where kind = 'signup_refused_age' and channel = 'sms' and user_id is null), 1,
  'one text is queued');
select is((select payload ->> 'to_phone' from public.notifications
           where kind = 'signup_refused_age'), '+919800009411', 'to their own number');
select matches((select body from public.notifications where kind = 'signup_refused_age'),
  '^Mila is only for people aged 21 and over', 'saying why, with the age');
select is((select x -> 'sms' -> 'variables' ->> 'age'
           from jsonb_array_elements(public.claim_push(10)) x
           where x ->> 'kind' = 'signup_refused_age'), '21',
  'and the age goes to the SMS vendor as its variable');
select public.record_underage(pg_temp.t('kid'), 'hash-of-the-kid');
select is((select count(*)::int from public.notifications where kind = 'signup_refused_age'), 1,
  'a repeat sends no second one');

-- The same sign-in still names them after the account is erased.
select ok(public.erase_member(pg_temp.t('kid')), 'the account is erased');
select tests.authenticate(pg_temp.t('kid'));
select is(public.my_refusal(), '{"reason": "underage", "min_age": 21}'::jsonb,
  'they are told why');
select is((public.get_onboarding() ->> 'state'), 'new', 'though nothing of them is left');
select tests.as_postgres();
select tests.authenticate(pg_temp.t('other'));
select is(public.my_refusal(), null, 'anyone else learns nothing');
select tests.as_postgres();
select tests.anonymous();
select throws_ok($$ select public.my_refusal() $$, '42501', null,
  'and without a sign-in there is nothing to ask');
select tests.as_postgres();
select is((select count(*)::int from public.underage_refusals
           where user_hash like '%' || pg_temp.t('kid')::text || '%'), 0,
  'only a hash of the account is kept');

-- The staff call closes the account before the sweeper takes it away.
insert into t values ('caller', tests.create_member('919800009413', 'phone_verified'));
insert into public.verifications (user_id, provider, provider_ref, status, failure_reason)
values (pg_temp.t('caller'), 'manual', 'call-941', 'failed', 'underage');
update public.profiles set onboarding_state = 'deleted' where id = pg_temp.t('caller');
select tests.authenticate(pg_temp.t('caller'));
select is(public.my_refusal() ->> 'reason', 'underage', 'already told why then');
select tests.as_postgres();

-- Someone whose account staff closed had their own text already.
insert into t values ('member', tests.create_member('919800009414', 'active'));
insert into public.notifications (user_id, kind, channel, payload, title, body, dedupe_key)
values (null, 'account_closed_age', 'sms', '{"to_phone": "+919800009414"}', 'Mila', 'x',
  'account_closed_age:' || pg_temp.t('member'));
select public.record_underage(pg_temp.t('member'), null);
select is((select count(*)::int from public.notifications
           where kind = 'signup_refused_age' and payload ->> 'to_phone' = '+919800009414'), 0,
  'and gets no second text');

-- Kept for a day.
update public.underage_refusals set at = now() - interval '2 days'
where user_hash <> '';
select is((select schedule from cron.job where jobname = 'forget-refusals'), '27 * * * *',
  'a job forgets them');

select * from finish();
rollback;
