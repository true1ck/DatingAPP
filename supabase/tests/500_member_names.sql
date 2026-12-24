-- A first name is letters.
begin;
select no_plan();

select ok(public.is_name(n), 'a name: ' || n)
from unnest(array[
  'Asha', 'Mary-Jane', 'O''Brien', 'D’Souza', 'A. R. Rahman', 'José', 'अनीता',
  'ரவி', 'মিতা', E'र्\u200Dया']) as n;

select ok(not public.is_name(n), 'not a name: ' || n)
from unnest(array[
  '😎 123', '12345', '😎😎', 'Asha2', 'Asha ❤', 'Asha™', '...', ' ', 'a@b', 'Ra_vi',
  'Ravi (Pune)', 'Ravi!', 'Ravi#', 'Ravi [x]', 'Ravi \o/', '१२३']) as n;

select set_config('t.m', tests.create_member('+919750000001', 'id_verified')::text, true);
select tests.authenticate(current_setting('t.m')::uuid);
select throws_ok($$ update public.profiles set first_name = '😎 123' where id = auth.uid() $$,
  'P0001', 'invalid_name', 'a member can''t save one that isn''t');
select lives_ok($$ update public.profiles set first_name = 'Anaïs' where id = auth.uid() $$,
  'but can save a name');
select tests.as_postgres();
select is((select first_name from public.profiles where id = current_setting('t.m')::uuid),
  'Anaïs', 'and it is saved');

select * from finish();
rollback;
