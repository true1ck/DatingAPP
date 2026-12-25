-- The numbers an owner reads before switching weekly introductions on.
begin;
select no_plan();

create function pg_temp.pool(p_user uuid) returns jsonb language plpgsql as $$
declare v_out jsonb;
begin
  perform tests.authenticate(p_user);
  select public.admin_city_pool('pnq') into v_out;
  perform tests.as_postgres();
  return v_out;
end $$;

select set_config('t.owner', tests.create_staff('owner@t931.test', 'owner')::text, true);
select set_config('t.safety', tests.create_staff('safety@t931.test', 'safety')::text, true);
-- Whoever the seed or another run left in the city is out of the way.
update public.profiles set city_code = 'blr' where city_code = 'pnq';
select set_config('t.w1', tests.create_member('919800009311', 'active', 'woman', 'pnq')::text, true);
select tests.create_member('919800009312', 'approved', 'woman', 'pnq');
select tests.create_member('919800009313', 'active', 'man', 'pnq');
select tests.create_member('919800009314', 'paused', 'man', 'pnq');
select tests.create_member('919800009315', 'profile_submitted', 'man', 'pnq');
select tests.create_member('919800009316', 'active', 'man', 'pnq', false);
select tests.create_member('910000009317', 'active', 'man', 'pnq');
select tests.create_member('919800009318', 'active', 'man', 'blr');
update public.profiles set suspended_at = now() where id = current_setting('t.w1')::uuid;

select is(
  pg_temp.pool(current_setting('t.owner')::uuid) - 'name' - 'weekly_matching_open',
  '{"women": 1, "men": 1, "nonbinary": 0}'::jsonb,
  'counts who could be introduced: not the held, paused, unreviewed, unagreed, test or elsewhere');
select is(pg_temp.pool(current_setting('t.owner')::uuid) ->> 'name', 'Pune', 'and names the city');

select tests.authenticate(current_setting('t.safety')::uuid);
select throws_ok($$ select public.admin_city_pool('pnq') $$, 'P0001', 'not_allowed',
  'owners only');
select tests.as_postgres();

select * from finish();
rollback;
