-- A second step someone set up counts everywhere, required of all staff or not.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

-- Whether the database takes this session for staff, at the given assurance level.
create function pg_temp.staff(p_name text, p_aal text) returns boolean language plpgsql as $$
declare v_is boolean;
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', pg_temp.t(p_name), 'role', 'authenticated', 'aal', p_aal)::text,
    true);
  perform set_config('role', 'authenticated', true);
  v_is := public.is_staff(array['analyst']::public.staff_role[]);
  perform tests.as_postgres();
  return v_is;
end $$;

select set_config('t.plain', tests.create_staff('plain245@test.invalid', 'analyst')::text, true);
select set_config('t.careful', tests.create_staff('two245@test.invalid', 'analyst')::text, true);
insert into auth.mfa_factors (id, user_id, friendly_name, factor_type, status, created_at,
  updated_at, secret)
values (gen_random_uuid(), pg_temp.t('careful'), 'test', 'totp', 'unverified', now(), now(),
  'JBSWY3DPEHPK3PXP');

update public.app_config set value = 'false' where key = 'staff_mfa_required';
select ok(pg_temp.staff('plain', 'aal1'), 'without a second step, the link is enough');
select ok(pg_temp.staff('careful', 'aal1'), 'one that was never confirmed changes nothing');

update auth.mfa_factors set status = 'verified' where user_id = pg_temp.t('careful');
select ok(not pg_temp.staff('careful', 'aal1'), 'once set up, the link alone is not enough');
select ok(pg_temp.staff('careful', 'aal2'), 'and with the code it is');

update public.app_config set value = 'true' where key = 'staff_mfa_required';
select ok(not pg_temp.staff('plain', 'aal1'), 'where all staff must have one, none goes without');
select ok(pg_temp.staff('careful', 'aal2'), 'and those who used it get in');

select * from finish();
rollback;
