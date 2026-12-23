-- Test-only helpers. Runs first and stays committed for the other files.
begin;
create extension if not exists pgtap with schema extensions;
create schema if not exists tests;
grant usage on schema tests to anon, authenticated, service_role;

-- A signed-up member: the auth trigger creates the profile, then we set it up.
create or replace function tests.create_member(
  p_phone text,
  p_state public.onboarding_state default 'phone_verified',
  p_gender public.gender default 'woman',
  p_city text default 'blr',
  p_consented boolean default true
) returns uuid language plpgsql as $$
declare v_id uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, phone, phone_confirmed_at)
  values (v_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
          p_phone, now());
  update public.profiles set onboarding_state = p_state, gender = p_gender, city_code = p_city,
         first_name = 'Test' || right(p_phone, 4), birth_date = date '1997-05-01'
  where id = v_id;
  if p_consented then
    insert into public.consents (user_id, purpose, notice_version, granted)
    values (v_id, 'core_service', public.cfg('consent_notice_version') #>> '{}', true);
  end if;
  return v_id;
end $$;

-- A staff or partner web user (email, no member profile).
create or replace function tests.create_web_user(p_email text) returns uuid
language plpgsql as $$
declare v_id uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, email_confirmed_at)
  values (v_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
          p_email, now());
  return v_id;
end $$;

create or replace function tests.create_staff(p_email text, p_role public.staff_role)
returns uuid language plpgsql as $$
declare v_id uuid := tests.create_web_user(p_email);
begin
  insert into public.staff_roles (user_id, role) values (v_id, p_role);
  return v_id;
end $$;

create or replace function tests.authenticate(p_user uuid) returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;

create or replace function tests.anonymous() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  perform set_config('role', 'anon', true);
end $$;

create or replace function tests.as_postgres() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'postgres', true);
end $$;


create or replace function tests.create_intro(
  p_one uuid, p_two uuid, p_status public.intro_status default 'sent'
) returns uuid language plpgsql as $$
declare v_id uuid;
begin
  insert into public.introductions (city_code, a_id, b_id, status, note_for_a, note_for_b,
    final_score, sent_at, expires_at)
  values ('blr', least(p_one, p_two), greatest(p_one, p_two), p_status, 'note a', 'note b', 0.8,
    case when p_status in ('sent', 'mutual', 'closed', 'expired') then now() end,
    case when p_status in ('sent', 'mutual', 'closed', 'expired') then now() + interval '48 hours' end)
  returning id into v_id;
  return v_id;
end $$;

-- A booked date between two members, with a venue and slot.
create or replace function tests.create_date(p_intro uuid) returns uuid language plpgsql as $$
declare v_venue uuid; v_slot uuid; v_date uuid;
begin
  insert into public.venues (name, city_code, area_id, address)
  select 'Test Cafe', 'blr', a.id, '1 Test Road' from public.areas a
  where a.city_code = 'blr' and a.name = 'Indiranagar' returning id into v_venue;
  insert into public.venue_slots (venue_id, starts_at) values (v_venue, now() + interval '3 days')
  returning id into v_slot;
  insert into public.dates (intro_id, slot_id, offered_slot_ids, status)
  values (p_intro, v_slot, array[v_slot], 'booked') returning id into v_date;
  return v_date;
end $$;

grant execute on all functions in schema tests to anon, authenticated, service_role;

-- pgTAP assertions must be callable while acting as a client role.
do $$
declare f record;
begin
  for f in
    select p.oid::regprocedure as sig
    from pg_proc p
    join pg_depend d on d.objid = p.oid and d.classid = 'pg_proc'::regclass
    join pg_extension e on e.oid = d.refobjid
    where e.extname = 'pgtap' and d.deptype = 'e'
  loop
    execute format('grant execute on function %s to anon, authenticated, service_role', f.sig);
  end loop;
end $$;

select plan(1);
select has_schema('tests');
select * from finish();
commit;
