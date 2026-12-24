-- auth-verify asks whether a code is the one Auth sent before it says that a
-- number is banned.
begin;
select plan(5);

select set_config('t.member', tests.create_member('919800008001')::text, true);
insert into auth.one_time_tokens (id, user_id, token_type, token_hash, relates_to, created_at, updated_at)
values (gen_random_uuid(), current_setting('t.member')::uuid, 'confirmation_token',
        encode(sha224(convert_to('919800008001123456', 'utf8')), 'hex'), '919800008001',
        now(), now());
update auth.users set confirmation_token =
  encode(sha224(convert_to('919800008001654321', 'utf8')), 'hex')
where id = current_setting('t.member')::uuid;

select ok(public.sign_in_code_matches('919800008001', '123456'), 'the code Auth holds matches');
select ok(public.sign_in_code_matches('919800008001', '654321'), 'and the one on the account');
select ok(not public.sign_in_code_matches('919800008001', '000000'), 'a guess does not');
select ok(not public.sign_in_code_matches('919800008002', '123456'),
  'nor the code of another number');
select is(
  (select string_agg(role, ',') from unnest(array['anon', 'authenticated']) as role
   where has_function_privilege(role, 'public.sign_in_code_matches(text, text)', 'execute')),
  null, 'only the sign-in functions may ask');

select * from finish();
rollback;
