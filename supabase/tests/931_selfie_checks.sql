-- A new selfie: after most photos change, after "didn't match their profile",
-- every 12 months and when staff ask; what it holds back and what it doesn't.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
create function pg_temp.keep(p_name text, p_id uuid) returns void language sql as $$
  select set_config('t.' || p_name, p_id::text, true);
$$;
grant execute on function pg_temp.t(text) to authenticated;
create function pg_temp.call(p_who text, p_sql text) returns jsonb language plpgsql as $$
declare v_result jsonb;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  execute p_sql into v_result;
  perform tests.as_postgres();
  return v_result;
end $$;
create function pg_temp.photo(p_who text, p_name text, p_position int) returns void
language sql as $$
  insert into public.photos (user_id, storage_path, position, moderation)
  values (pg_temp.t(p_who), pg_temp.t(p_who) || '/checked/' || p_name || '.jpg',
          p_position, 'approved');
$$;
create function pg_temp.swap(p_who text, p_old text, p_new text) returns void
language plpgsql as $$
declare v_position int;
begin
  delete from public.photos where user_id = pg_temp.t(p_who)
    and storage_path like '%/' || p_old || '.jpg' returning position into v_position;
  perform pg_temp.photo(p_who, p_new, v_position);
end $$;
-- Approved as a reviewer does it: from profile_submitted, with four photos.
create function pg_temp.approved(p_who text, p_phone text) returns void language plpgsql as $$
begin
  perform pg_temp.keep(p_who, tests.create_member(p_phone, 'profile_submitted', 'woman'));
  for i in 0..3 loop
    perform pg_temp.photo(p_who, p_who || i, i);
  end loop;
  update public.profiles set onboarding_state = 'active', is_reviewed = true
  where id = pg_temp.t(p_who);
end $$;
create function pg_temp.chk(p_who text) returns public.selfie_checks language sql as $$
  select * from public.selfie_checks where user_id = pg_temp.t(p_who) and done_at is null;
$$;
create function pg_temp.standing(p_who text) returns jsonb language sql as $$
  select pg_temp.call(p_who, 'select public.get_standing()');
$$;
create function pg_temp.told(p_who text, p_kind text default 'new_selfie') returns int
language sql as $$
  select count(*)::int from public.notifications
  where user_id = pg_temp.t(p_who) and kind = p_kind;
$$;

update public.cities set weekly_matching_open = true where code = 'blr';
select pg_temp.keep('safety', tests.create_staff('safety@selfie.test', 'safety'));
select pg_temp.keep('reviewer', tests.create_staff('reviewer@selfie.test', 'reviewer'));
select pg_temp.approved('ana', '+919100094001');
select pg_temp.approved('bea', '+919100094002');
select pg_temp.keep('cam', tests.create_member('+919100094003', 'active', 'man'));

---------------------------------------------------------------------------
-- Photos
---------------------------------------------------------------------------
select is((select cardinality(photo_ids) from public.checked_photos
           where user_id = pg_temp.t('ana')), 4, 'approval is the first comparison');
select pg_temp.swap('ana', 'ana0', 'new0');
select pg_temp.swap('ana', 'ana1', 'new1');
select ok((select (c).id is null from pg_temp.chk('ana') c), 'half is not more than half');
select pg_temp.swap('ana', 'ana2', 'new2');
select is((select (c).reason from pg_temp.chk('ana') c), 'photos', 'more than half is');
select ok((select (c).due_by between now() + interval '6 days' and now() + interval '8 days'
           from pg_temp.chk('ana') c), 'with a week to do it');
select is(pg_temp.told('ana'), 1, 'and they are asked, once');
select pg_temp.swap('ana', 'ana3', 'new3');
select is(pg_temp.told('ana'), 1, 'not again for the next change');
select ok(public.member_is_safe(pg_temp.t('ana')), 'nothing is held back yet');
select is(pg_temp.standing('ana') -> 'new_selfie' ->> 'held', 'false', 'the app says so');

-- A member whose photos were never compared has nothing to measure against.
select pg_temp.photo('cam', 'c0', 0);
select ok((select (c).id is null from pg_temp.chk('cam') c), 'no baseline, nothing asked');

update public.selfie_checks set due_by = now() - interval '1 minute'
where user_id = pg_temp.t('ana');
select ok(not public.member_is_safe(pg_temp.t('ana')), 'overdue: held out of introductions');
select ok(not public.in_matching_pool(pg_temp.t('ana')), 'and of the weekly pool');
select ok(public.member_can_meet(pg_temp.t('ana')), 'chats and dates go on');
select is(pg_temp.standing('ana') -> 'new_selfie' ->> 'held', 'true', 'the app says so');

---------------------------------------------------------------------------
-- Sending it
---------------------------------------------------------------------------
select pg_temp.keep('check', (select (c).id from pg_temp.chk('ana') c));
select is(public.verification_for_selfie(pg_temp.t('ana'), pg_temp.t('check')::text)
          ->> 'provider', 'check', 'sent the way the first selfie is');
select throws_ok(format($$ select public.verification_for_selfie(%L, %L) $$,
  pg_temp.t('bea'), pg_temp.t('check')::text), 'P0001', 'not_found', 'only by them');
select public.selfie_check_sent(pg_temp.t('check'));
select throws_ok(format($$ select public.verification_for_selfie(%L, %L) $$,
  pg_temp.t('ana'), pg_temp.t('check')::text), 'P0001', 'already_done', 'once');
select ok(public.member_is_safe(pg_temp.t('ana')), 'once sent, the wait for us holds nothing');
select is(pg_temp.standing('ana') -> 'new_selfie' ->> 'waiting', 'true', 'it is being checked');

---------------------------------------------------------------------------
-- Staff
---------------------------------------------------------------------------
select tests.authenticate(pg_temp.t('reviewer'));
select throws_ok($$ select public.admin_selfie_checks() $$, 'P0001', 'not_allowed',
  'reviewers don''t see selfies');
select tests.authenticate(pg_temp.t('safety'));
select is(public.admin_selfie_checks() -> 'waiting' -> 0 ->> 'check_id',
  pg_temp.t('check')::text, 'safety staff see what waits');
select is((select count(*)::int from jsonb_array_elements(
    public.admin_selfie_check(pg_temp.t('check')) -> 'photos') p where (p ->> 'new')::boolean),
  4, 'with the photos, marking the unchecked ones');
select is(public.admin_selfie_check_path(pg_temp.t('check')),
  pg_temp.t('ana') || '/' || pg_temp.t('check') || '.jpg', 'and the selfie');
select throws_ok(format($$ select public.admin_decide_selfie_check(%L, false) $$,
  pg_temp.t('check')), 'P0001', 'reason_required', 'a refusal says why');
select public.admin_decide_selfie_check(pg_temp.t('check'), false, 'Your face is in shadow.');
select tests.as_postgres();
select ok((select (c).selfie_at is null and (c).refused_note = 'Your face is in shadow.'
                  and (c).due_by >= now() + interval '2 days' - interval '1 minute'
           from pg_temp.chk('ana') c), 'another is wanted, with time to take it');
select is(pg_temp.standing('ana') -> 'new_selfie' ->> 'refused', 'Your face is in shadow.',
  'and the member reads why');
select is(pg_temp.told('ana'), 2, 'and is told');

select public.selfie_check_sent(pg_temp.t('check'));
select tests.authenticate(pg_temp.t('safety'));
select public.admin_decide_selfie_check(pg_temp.t('check'), true);
select tests.as_postgres();
select ok((select (c).id is null from pg_temp.chk('ana') c), 'passed: the check is over');
select is(pg_temp.told('ana', 'new_selfie_ok'), 1, 'and they hear so');
select ok(not pg_temp.standing('ana') ? 'new_selfie', 'nothing left to show');
select pg_temp.swap('ana', 'new0', 'again0');
select ok((select (c).id is null from pg_temp.chk('ana') c),
  'the photos of that day are the new baseline');

---------------------------------------------------------------------------
-- "Didn't match their profile"
---------------------------------------------------------------------------
with v as (
  insert into public.venues (name, city_code, area_id, address)
  select 'Selfie Cafe', 'blr', id, '1 Road' from public.areas
  where city_code = 'blr' and name = 'Indiranagar' returning id),
s as (insert into public.venue_slots (venue_id, starts_at)
      select id, now() - interval '1 day' from v returning id),
d as (insert into public.dates (intro_id, slot_id, offered_slot_ids, status)
      select tests.create_intro(pg_temp.t('bea'), pg_temp.t('cam'), 'mutual'), id, array[id],
        'booked' from s returning id)
select pg_temp.keep('date', id) from d;
select pg_temp.call('cam', format(
  'select public.submit_feedback(%L, true, %L, %L, true)', pg_temp.t('date'), 'no', 'no'));
select is((select (c).reason from pg_temp.chk('bea') c), 'did_not_match', 'one answer is enough');
select ok((select (c).due_by <= now() + interval '3 days' from pg_temp.chk('bea') c),
  'with three days');
select is(pg_temp.standing('bea') -> 'new_selfie' ->> 'reason', 'check',
  'without saying that someone said so');
select ok((select body not like '%match%' and body not like '%met%' from public.notifications
           where user_id = pg_temp.t('bea') and kind = 'new_selfie'), 'nor in the message');
select ok((select (c).id is null from pg_temp.chk('cam') c), 'nothing for the one who said it');

---------------------------------------------------------------------------
-- Staff ask again
---------------------------------------------------------------------------
select tests.authenticate(pg_temp.t('safety'));
select throws_ok(format($$ select public.admin_ask_new_selfie(%L, 'x') $$, pg_temp.t('ana')),
  'P0001', 'reason_required', 'staff say why');
select public.admin_ask_new_selfie(pg_temp.t('ana'), 'A photo looks like someone else.');
select tests.as_postgres();
select ok(not public.member_is_safe(pg_temp.t('ana')), 'held at once');
select public.selfie_check_sent((select (c).id from pg_temp.chk('ana') c));
select ok(not public.member_is_safe(pg_temp.t('ana')), 'until it has been looked at');
select pg_temp.keep('new', tests.create_member('+919100094004', 'id_verified', 'woman'));
select tests.authenticate(pg_temp.t('safety'));
select throws_ok(format($$ select public.admin_ask_new_selfie(%L, 'A good reason') $$,
  pg_temp.t('new')), 'P0001', 'not_verified', 'only an approved member');
select is(public.admin_member_standing(pg_temp.t('ana')) -> 'selfie_check' ->> 'note',
  'A photo looks like someone else.', 'the member page has the note');
select tests.as_postgres();

---------------------------------------------------------------------------
-- A year on, and keeping pictures
---------------------------------------------------------------------------
select pg_temp.keep('old', tests.create_member('+919100094005', 'active', 'man'));
select pg_temp.keep('recent', tests.create_member('+919100094006', 'active', 'man'));
insert into public.verifications (user_id, provider, provider_ref, status, completed_at)
values (pg_temp.t('old'), 'manual', 'old-931', 'passed', now() - interval '13 months'),
       (pg_temp.t('recent'), 'manual', 'recent-931', 'passed', now() - interval '11 months');
select public.ask_yearly_selfies();
select is((select (c).reason from pg_temp.chk('old') c), 'yearly', 'a year after the last check');
select ok((select (c).id is null from pg_temp.chk('recent') c), 'not before');

update public.selfie_checks set done_at = now() - interval '31 days',
  uploaded_at = now() - interval '31 days' where id = pg_temp.t('check');
select ok(exists (select 1 from public.selfies_due_for_deletion()
                  where verification_id = pg_temp.t('check')), 'the selfie goes after 30 days');
select public.mark_selfies_deleted(array[pg_temp.t('check')]);
select ok((select selfie_deleted_at is not null from public.selfie_checks
           where id = pg_temp.t('check')), 'and is marked gone');

update public.profiles set is_test = false where id = pg_temp.t('ana');
select public.selfie_watch(now() + interval '2 days');
select ok(exists (select 1 from public.ops_alerts where dedupe_key = 'health:calls_late:selfies'
                  and kind = 'calls_late' and resolved_at is null),
  'a selfie left a day is on staff');

select is(jsonb_array_length(public.export_data_all(pg_temp.t('ana')) -> 'selfie_checks'), 2,
  'both checks are in their copy');

select tests.authenticate(pg_temp.t('ana'));
select throws_ok($$ select * from public.selfie_checks $$, '42501', null,
  'members cannot read the table');
select throws_ok(format($$ select public.ask_new_selfie(%L, 'staff') $$, pg_temp.t('bea')),
  '42501', null, 'or ask anyone');
select tests.as_postgres();

select * from finish();
rollback;
