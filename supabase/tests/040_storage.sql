-- Object policies: a moderated photo can't be swapped out, selfies are server-only.
begin;
select plan(10);

select set_config('t.asha', tests.create_member('+919000000101', 'active', 'woman')::text, true);
select set_config('t.ravi', tests.create_member('+919000000102', 'active', 'man')::text, true);
select set_config('storage.allow_delete_query', 'true', true);  -- SQL-level delete for the test
select set_config('t.upload', current_setting('t.asha') || '/' || gen_random_uuid() || '.jpg', true);
select set_config('t.photo', current_setting('t.asha') || '/checked/' || gen_random_uuid() || '.jpg', true);

select tests.authenticate(current_setting('t.asha')::uuid);
select lives_ok(format(
  $$ insert into storage.objects (bucket_id, name) values ('photos', %L) $$,
  current_setting('t.upload')), 'a member can upload into their own folder');
select throws_ok(format(
  $$ insert into storage.objects (bucket_id, name) values ('photos', %L) $$,
  current_setting('t.photo')), '42501', null, 'but not where checked photos live');
select throws_ok(format(
  $$ insert into storage.objects (bucket_id, name) values ('photos', %L) $$,
  current_setting('t.ravi') || '/x.jpg'), '42501', null,
  'but not into someone else''s');
select throws_ok(format(
  $$ insert into storage.objects (bucket_id, name) values ('selfies', %L) $$,
  current_setting('t.asha') || '/selfie.jpg'), '42501', null,
  'and never a selfie');

-- The server writes the checked copy, registers it and removes the upload.
delete from storage.objects where name = current_setting('t.upload');
select tests.as_postgres();
insert into storage.objects (bucket_id, name) values ('photos', current_setting('t.photo'));
insert into public.photos (user_id, storage_path, position, moderation)
values (current_setting('t.asha')::uuid, current_setting('t.photo'), 0, 'approved');

select tests.authenticate(current_setting('t.asha')::uuid);
delete from storage.objects where name = current_setting('t.photo');
select is((select count(*)::int from storage.objects where name = current_setting('t.photo')), 1,
  'a registered photo file cannot be deleted by its owner');
with u as (update storage.objects set metadata = '{"x":1}' where name = current_setting('t.photo')
           returning 1)
select is((select count(*)::int from u), 0, 'or overwritten');

select tests.authenticate(current_setting('t.ravi')::uuid);
select is((select count(*)::int from storage.objects where bucket_id = 'photos'), 0,
  'another member sees no files without an introduction');

select tests.as_postgres();
select tests.create_intro(current_setting('t.asha')::uuid, current_setting('t.ravi')::uuid);
select tests.authenticate(current_setting('t.ravi')::uuid);
select is((select count(*)::int from storage.objects where bucket_id = 'photos'), 1,
  'an introduction lets them read approved photos');

-- Once the row is gone the owner can clean up the file.
select tests.as_postgres();
delete from public.photos where storage_path = current_setting('t.photo');
select tests.authenticate(current_setting('t.ravi')::uuid);
select is((select count(*)::int from storage.objects where bucket_id = 'photos'), 0,
  'an unregistered file is private again');
select tests.authenticate(current_setting('t.asha')::uuid);
delete from storage.objects where name = current_setting('t.photo');
select is((select count(*)::int from storage.objects where name = current_setting('t.photo')), 0,
  'and its owner can delete it');

select * from finish();
rollback;
