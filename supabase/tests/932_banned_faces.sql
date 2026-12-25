-- A banned face is kept aside, compared with new selfies, shown to safety staff,
-- and dropped again on an unban.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
create function pg_temp.keep(p_name text, p_id uuid) returns void language sql as $$
  select set_config('t.' || p_name, p_id::text, true);
$$;
grant execute on function pg_temp.t(text) to authenticated;
create function pg_temp.check_for(p_who text) returns uuid language sql as $$
  insert into public.verifications (user_id, provider, provider_ref, step, selfie_at)
  values (pg_temp.t(p_who), 'manual', p_who || '-932', 'call', now()) returning id;
$$;
create function pg_temp.face(p_who text) returns public.banned_faces language sql as $$
  select * from public.banned_faces where banned_user_id = pg_temp.t(p_who);
$$;

-- The face's id, for the calls made while acting as a client role.
create function pg_temp.face_id(p_who text) returns uuid language sql security definer as $$
  select id from public.banned_faces where banned_user_id = pg_temp.t(p_who);
$$;
grant execute on function pg_temp.face_id(text) to authenticated;

select pg_temp.keep('safety', tests.create_staff('safety@face.test', 'safety'));
select pg_temp.keep('reviewer', tests.create_staff('reviewer@face.test', 'reviewer'));
select pg_temp.keep('bad', tests.create_member('+919100095001', 'active', 'man'));
select pg_temp.keep('back', tests.create_member('+919100095002', 'phone_verified', 'man'));
select pg_temp.keep('other', tests.create_member('+919100095003', 'phone_verified', 'woman'));
select pg_temp.keep('member', tests.create_member('+919100095004', 'active', 'woman'));
insert into public.verifications (user_id, provider, provider_ref, status, completed_at)
values (pg_temp.t('bad'), 'manual', 'bad-932', 'passed', now());
insert into public.photos (user_id, storage_path, position, moderation)
values (pg_temp.t('bad'), pg_temp.t('bad') || '/checked/main.jpg', 0, 'approved');

select tests.authenticate(pg_temp.t('safety'));
select public.admin_ban(pg_temp.t('bad'), 'Threatened someone on a date.');
select tests.as_postgres();
select ok((select (f).gender = 'man' and (f).birth_year = 1997 and (f).city_code = 'blr'
                  and (f).image_path is null from pg_temp.face('bad') f),
  'a ban notes a face to keep');

create temp table claimed as select public.claim_banned_faces(false) as j;
select is((select jsonb_array_length(j) from claimed), 1, 'the function gets it');
select is((select j -> 0 -> 'sources' -> 0 ->> 'bucket' from claimed), 'selfies',
  'their selfie first');
select is((select j -> 0 -> 'sources' -> 1 ->> 'path' from claimed),
  pg_temp.t('bad') || '/checked/main.jpg', 'then their photos');
select is(public.claim_banned_faces(false), '[]'::jsonb, 'not handed out twice at once');
select public.banned_face_kept((select (f).id from pg_temp.face('bad') f), 'kept.jpg', 'face-932');
select is(public.claim_banned_faces(true), '[]'::jsonb, 'nothing more to do');

---------------------------------------------------------------------------
-- A new selfie
---------------------------------------------------------------------------
select pg_temp.keep('v', pg_temp.check_for('back'));
select is(public.record_face_matches(pg_temp.t('v'),
  '[{"face_id": "face-932", "similarity": 97.5}, {"face_id": "unknown", "similarity": 99}]'), 1,
  'a match with a banned face is noted');
select is(public.record_face_matches(pg_temp.t('v'), '[]'), 0, 'a new picture replaces it');
select is((select count(*)::int from public.face_matches where selfie_id = pg_temp.t('v')), 0,
  'with what that one matched');
select public.record_face_matches(pg_temp.t('v'), '[{"face_id": "face-932", "similarity": 97.5}]');
select pg_temp.keep('w', pg_temp.check_for('other'));

select tests.authenticate(pg_temp.t('safety'));
select is(public.admin_face_check(pg_temp.t('v')) -> 'matches' -> 0 ->> 'similarity', '97.50',
  'safety staff see the match');
select is(public.admin_face_check(pg_temp.t('v')) -> 'matches' -> 0 ->> 'member_id',
  pg_temp.t('bad')::text, 'and whose it is');
select is(jsonb_array_length(public.admin_face_check(pg_temp.t('v')) -> 'look_alikes'), 0,
  'a match is not listed twice');
select is(public.admin_face_check(pg_temp.t('w')) -> 'look_alikes' -> 0 ->> 'id',
  pg_temp.face_id('bad')::text,
  'without a match, the kept pictures are there to compare by eye');
select is(public.admin_banned_face_path(pg_temp.face_id('bad')), 'kept.jpg',
  'and can be opened');
select tests.as_postgres();
select ok(exists (select 1 from public.audit_log where action = 'banned_face_viewed'
                  and actor_id = pg_temp.t('safety')), 'which is recorded');
select tests.authenticate(pg_temp.t('reviewer'));
select throws_ok(format($$ select public.admin_face_check(%L) $$, pg_temp.t('w')), 'P0001',
  'not_allowed', 'not for reviewers');
select tests.as_postgres();

insert into storage.objects (bucket_id, name) values ('banned-faces', 'kept.jpg');
select tests.authenticate(pg_temp.t('safety'));
select is((select count(*)::int from storage.objects where bucket_id = 'banned-faces'), 1,
  'safety staff may read the pictures');
select tests.authenticate(pg_temp.t('member'));
select is((select count(*)::int from storage.objects where bucket_id = 'banned-faces'), 0,
  'members may not');
select throws_ok($$ select * from public.banned_faces $$, '42501', null,
  'nor read the table');
select tests.as_postgres();

select is(public.export_data_all(pg_temp.t('bad')) -> 'face_kept_after_ban' ->> 'picture_kept',
  'true', 'the banned person''s copy says it is kept');

---------------------------------------------------------------------------
-- Erasure and unban
---------------------------------------------------------------------------
update public.profiles set erase_after = now() - interval '1 minute' where id = pg_temp.t('bad');
select ok(public.erase_member(pg_temp.t('bad')), 'the banned account is erased');
select ok((select (f).image_path = 'kept.jpg' and (f).removed_at is null
           from pg_temp.face('bad') f), 'and the face stays');

select pg_temp.keep('gone', tests.create_member('+919100095005', 'active', 'man'));
select tests.authenticate(pg_temp.t('safety'));
select public.admin_ban(pg_temp.t('gone'), 'Mistaken for someone else.');
select public.admin_unban(pg_temp.t('gone'), 'It was not them after all.');
select tests.as_postgres();
select ok((select (f).removed_at is not null from pg_temp.face('gone') f),
  'an unban marks it for removal');
select is((select x ->> 'forget' from jsonb_array_elements(public.claim_banned_faces(false)) x
           where x ->> 'id' = (select (f).id from pg_temp.face('gone') f)::text), 'true',
  'which the function carries out');
select public.banned_face_forgotten((select (f).id from pg_temp.face('gone') f));
select ok((select (f).id is null from pg_temp.face('gone') f), 'and it is gone');

---------------------------------------------------------------------------
-- A provider set up later, and one that keeps failing
---------------------------------------------------------------------------
update public.banned_faces set face_id = null, claimed_at = null
where banned_user_id = pg_temp.t('bad');
select is(public.claim_banned_faces(false), '[]'::jsonb, 'without a provider nothing to add');
select is(public.claim_banned_faces(true) -> 0 ->> 'image_path', 'kept.jpg',
  'with one, the kept picture is added');
select public.banned_face_failed((select (f).id from pg_temp.face('bad') f))
from generate_series(1, 5);
select ok(exists (select 1 from public.ops_alerts where kind = 'banned_face'),
  'five failures raise an alert');
update public.banned_faces set claimed_at = null where banned_user_id = pg_temp.t('bad');
select is(public.claim_banned_faces(true), '[]'::jsonb, 'and it is left alone');

select * from finish();
rollback;
