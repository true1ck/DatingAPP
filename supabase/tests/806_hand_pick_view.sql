begin;
select plan(6);

select set_config('t.reviewer', tests.create_staff('reviewer@t806.test', 'reviewer')::text, true);
select set_config('t.support', tests.create_staff('support@t806.test', 'support')::text, true);
select set_config('t.kavya', tests.create_member('919800008061', 'active')::text, true);
select set_config('t.arun', tests.create_member('919800008062', 'active')::text, true);
select set_config('t.ananya', tests.create_member('919800008063', 'active')::text, true);
update public.profiles set city_code = 'blr', gender = 'woman', interested_in = '{man}',
  birth_date = date '1996-01-01' where id = current_setting('t.kavya')::uuid;
update public.profiles set city_code = 'blr', gender = 'man', interested_in = '{woman}',
  birth_date = date '1995-01-01' where id = current_setting('t.arun')::uuid;
update public.profiles set city_code = 'blr', gender = 'woman', interested_in = '{man}',
  birth_date = date '1997-01-01' where id = current_setting('t.ananya')::uuid;
insert into public.preferences (user_id, attribute, value, importance)
values (current_setting('t.kavya')::uuid, 'age', '{"min": 27, "max": 36}', 'nice')
on conflict (user_id, attribute) do update set value = excluded.value,
  importance = excluded.importance;

select tests.authenticate(current_setting('t.support')::uuid);
select throws_ok($$ select public.admin_hand_candidates(current_setting('t.kavya')::uuid) $$,
  'P0001', 'not_allowed', 'for reviewers');

select tests.authenticate(current_setting('t.reviewer')::uuid);
select set_config('t.wants', public.admin_match_wants(array[current_setting('t.kavya')::uuid,
  current_setting('t.ananya')::uuid], current_setting('t.kavya')::uuid)::text, true);
select is(current_setting('t.wants')::jsonb #> array[current_setting('t.kavya'),
  'interested_in'], '["man"]', 'who she wants to meet');
select is(current_setting('t.wants')::jsonb #>> array[current_setting('t.kavya'), 'age_min'],
  '27', 'and the ages');
select is(current_setting('t.wants')::jsonb #>> array[current_setting('t.ananya'), 'problem'],
  'They aren''t looking to meet each other.', 'why two can''t be introduced, before the notes');
select set_config('t.list', public.admin_hand_candidates(
  current_setting('t.kavya')::uuid)::text, true);
select ok(current_setting('t.list')::jsonb @> format('[{"id": "%s"}]',
  current_setting('t.arun'))::jsonb, 'suggestions without a run');
select ok(not current_setting('t.list')::jsonb @> format('[{"id": "%s"}]',
  current_setting('t.ananya'))::jsonb, 'only people who could meet');

select * from finish();
rollback;
