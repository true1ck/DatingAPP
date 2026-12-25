-- The matching age range is obeyed; review waits are measured; a pair's changes
-- are recorded with before and after.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
create function pg_temp.keep(p_name text, p_id uuid) returns void language sql as $$
  select set_config('t.' || p_name, p_id::text, true);
$$;
grant execute on function pg_temp.t(text) to authenticated;
create function pg_temp.aged(p_who text, p_phone text, p_years int) returns void
language plpgsql as $$
begin
  perform pg_temp.keep(p_who, tests.create_member(p_phone, 'active'));
  update public.profiles set
    birth_date = (current_date - make_interval(years => p_years, months => 6))::date
  where id = pg_temp.t(p_who);
end $$;

---------------------------------------------------------------------------
-- Ages
---------------------------------------------------------------------------
update public.cities set weekly_matching_open = true where code = 'blr';
update public.app_config set value = '{"min": 24, "max": 30}' where key = 'matching_age_range';
select pg_temp.aged('young', '+919100096001', 22);
select pg_temp.aged('within', '+919100096002', 27);
select pg_temp.aged('older', '+919100096003', 33);
select pg_temp.aged('edge', '+919100096004', 30);

select is(array[public.in_matching_pool(pg_temp.t('young')),
                public.in_matching_pool(pg_temp.t('within')),
                public.in_matching_pool(pg_temp.t('older')),
                public.in_matching_pool(pg_temp.t('edge'))],
  array[false, true, false, true], 'only the ages matched are in the pool, both ends included');
select tests.authenticate(pg_temp.t('older'));
select is(public.get_standing() -> 'matching_ages', '{"max": 30, "min": 24}'::jsonb,
  'someone outside is told the ages');
select tests.authenticate(pg_temp.t('within'));
select ok(not public.get_standing() ? 'matching_ages', 'someone inside is told nothing');
select tests.as_postgres();
select ok(has_function_privilege('mila_engine', 'public.age_is_matched(uuid)', 'execute'),
  'the engine can ask, for event runs');

---------------------------------------------------------------------------
-- How long profiles wait
---------------------------------------------------------------------------
delete from public.review_times where id > 0;
select pg_temp.keep('reviewer', tests.create_staff('reviewer@wait.test', 'reviewer'));
create function pg_temp.sent_in(p_who text, p_phone text, p_ago interval) returns void
language plpgsql as $$
begin
  perform pg_temp.keep(p_who, tests.create_member(p_phone, 'profile_submitted'));
  update public.profiles set profile_submitted_at = now() - p_ago where id = pg_temp.t(p_who);
end $$;
select pg_temp.sent_in('one', '+919100096011', interval '1 hour');
select pg_temp.sent_in('two', '+919100096012', interval '3 hours');
select pg_temp.sent_in('mine', '+919100096013', interval '9 days');

select tests.authenticate(pg_temp.t('reviewer'));
select public.admin_review_profile(pg_temp.t('one'), 'request_changes', 'A clearer photo, please.');
select public.admin_review_profile(pg_temp.t('two'), 'reject', 'This is not a real person.');
select tests.as_postgres();
-- Not a review: the member closed their account while waiting.
update public.profiles set onboarding_state = 'deleted', deleted_at = now()
where id = pg_temp.t('mine');

select tests.authenticate(pg_temp.t('reviewer'));
select is(public.admin_review_stats() ->> 'decided', '2', 'each decision is counted');
select is((public.admin_review_stats() ->> 'median_seconds')::int, 7200, 'with the median wait');
select tests.authenticate(pg_temp.t('within'));
select throws_ok($$ select public.admin_review_stats() $$, 'P0001', 'not_allowed',
  'for staff only');
select tests.as_postgres();

---------------------------------------------------------------------------
-- A pair, before and after
---------------------------------------------------------------------------
select pg_temp.keep('pair', tests.create_intro(pg_temp.t('within'), pg_temp.t('edge'), 'proposed'));
select tests.authenticate(pg_temp.t('reviewer'));
select public.admin_pair_action(pg_temp.t('pair'), 'edit_note', note_for_a => 'You both cycle.');
select public.admin_pair_action(pg_temp.t('pair'), 'hold');
select tests.as_postgres();

create function pg_temp.changes() returns table (meta jsonb) language sql as $$
  select l.meta from public.audit_log l
  where l.action = 'pair_changed' and l.target_id = pg_temp.t('pair')::text order by l.id;
$$;
select is((select count(*)::int from pg_temp.changes()), 2, 'each change is recorded');
select is((select meta -> 'after' ->> 'note_for_a' from pg_temp.changes() limit 1),
  'You both cycle.', 'with the note after');
select is((select meta -> 'before' ->> 'note_for_a' from pg_temp.changes() limit 1), 'note a',
  'and before');
select is((select (meta -> 'before' ->> 'status') || ' ' || (meta -> 'after' ->> 'status')
           from pg_temp.changes() offset 1), 'proposed held', 'and the status either side');
select ok(exists (select 1 from public.audit_log where action = 'pair_changed'
                  and actor_id = pg_temp.t('reviewer') and actor_kind = 'staff'), 'by whom');

update public.introductions set status = 'sent', sent_at = now() where id = pg_temp.t('pair');
select is((select count(*)::int from pg_temp.changes()), 2, 'sending is not an edit');

delete from public.introductions where id = pg_temp.t('pair');
select ok((select bool_and(meta -> 'before' = '{"status": "proposed"}'::jsonb)
           from pg_temp.changes()), 'the notes go when the introduction does');

select * from finish();
rollback;
