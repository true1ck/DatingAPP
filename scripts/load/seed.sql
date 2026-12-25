-- The load test's members and week (scripts/load/run.mjs). Local stacks only:
-- it refuses a database with other active members. psql variable: members.
\set ON_ERROR_STOP on
set client_min_messages = error;
begin;
set local storage.allow_delete_query = 'true';

select exists (
    select 1 from auth.users u join public.profiles p on p.id = u.id
    where coalesce(u.phone, '') not like '9170%' and not p.is_test
      and p.onboarding_state = 'active') as real_members \gset
\if :real_members
  do $$ begin raise exception 'there are other active members: use a fresh local stack'; end $$;
\endif

-- What an earlier run left.
delete from storage.objects o using auth.users u
where u.phone like '9170%' and o.bucket_id = 'photos' and o.name like u.id || '/%';
delete from auth.users where phone like '9170%';
delete from public.match_runs where params ->> 'load' = 'true';
delete from public.venues where name = 'Load Test Cafe';

create temp table load_members on commit drop as
select n, gen_random_uuid() as id, case when n % 2 = 1 then 'woman' else 'man' end as gender
from generate_series(1, :members) n;

insert into auth.users (id, instance_id, aud, role, phone, phone_confirmed_at, created_at)
select id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       '9170' || lpad(n::text, 8, '0'), now(), now() - interval '60 days'
from load_members;

with areas as (
  select id, row_number() over (order by name) - 1 as i, count(*) over () as n
  from public.areas where city_code = 'blr'
)
update public.profiles p set
  onboarding_state = 'active', first_name = 'Load' || m.n,
  gender = m.gender::public.gender,
  interested_in = array[case m.gender when 'woman' then 'man' else 'woman' end]::public.gender[],
  birth_date = current_date - (22 * 365 + (m.n * 37) % (16 * 365))::int,
  city_code = 'blr', area_id = a.id, intent = 'serious', job_title = 'Engineer',
  company = 'Somewhere', education = 'BSc', height_cm = 150 + m.n % 40,
  languages = '{English,Kannada}', diet = 'veg', smoking = 'never', drinking = 'sometimes',
  has_children = false, wants_children = 'open', is_reviewed = true,
  created_at = now() - interval '60 days'
from load_members m join areas a on a.i = m.n % a.n
where p.id = m.id;

insert into public.consents (user_id, purpose, notice_version, granted)
select id, 'core_service', public.cfg('consent_notice_version') #>> '{}', true from load_members;

create temp table load_photos on commit drop as
select m.id as user_id, gen_random_uuid() as id, x as position
from load_members m cross join generate_series(0, 2) x;
insert into public.photos (id, user_id, storage_path, position, moderation, width, height)
select id, user_id, user_id || '/checked/' || id || '.jpg', position, 'approved', 1080, 1350
from load_photos;
-- Rows only: signing needs the object's row, not its bytes.
insert into storage.objects (bucket_id, name, metadata)
select 'photos', user_id || '/checked/' || id || '.jpg', '{"size": 200000, "mimetype": "image/jpeg"}'
from load_photos;

insert into public.profile_prompts (user_id, prompt_id, answer, position, moderation)
select m.id, p.id, 'A long walk and a filter coffee, mostly.', p.position, 'approved'
from load_members m cross join (values ('known_for', 0), ('small_joy', 1), ('first_date', 2)) p(id, position);

insert into public.devices (user_id, fcm_token, platform)
select id, 'load-' || id, 'android' from load_members;

update public.cities set weekly_matching_open = true, is_open = true where code = 'blr';

-- This week's run, approved and waiting for the drop: every woman with one man.
with run as (
  insert into public.match_runs (city_code, kind, week_start, params, status, finished_at,
    pool_size, pairs_considered, pairs_proposed)
  values ('blr', 'weekly', public.weekly_drop_date('blr', now()), '{"load": true}', 'approved',
    now(), :members, :members, :members / 2)
  returning id
), pool as (
  insert into public.match_run_pool (run_id, user_id)
  select run.id, m.id from run, load_members m
)
insert into public.introductions (run_id, city_code, a_id, b_id, source, status, note_for_a,
  note_for_b, final_score, reviewed_at)
select run.id, 'blr', least(w.id, m.id), greatest(w.id, m.id), 'weekly', 'approved',
  'You both want something serious.', 'You both want something serious.', 0.8, now()
from run, load_members w
join load_members m on m.n = w.n + 1
where w.n % 2 = 1;

commit;
analyze;
select id from public.match_runs where params ->> 'load' = 'true';
