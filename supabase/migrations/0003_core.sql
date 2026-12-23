-- Staff, config, cities and the member tables.

---------------------------------------------------------------------------
-- Staff. Comes first because is_staff() is used by policies everywhere.
---------------------------------------------------------------------------
create table public.staff_roles (
  user_id uuid not null references auth.users(id) on delete cascade,
  role public.staff_role not null,
  granted_by uuid references auth.users(id) on delete set null,
  granted_at timestamptz not null default now(),
  revoked_at timestamptz,
  primary key (user_id, role)
);
alter table public.staff_roles enable row level security;

create function public.is_staff(roles public.staff_role[] default null) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.staff_roles s
    where s.user_id = auth.uid() and s.revoked_at is null
      and (roles is null or s.role = any (roles)));
$$;
grant execute on function public.is_staff(public.staff_role[]) to authenticated;

create policy staff_roles_read on public.staff_roles for select to authenticated
  using (user_id = (select auth.uid()) or public.is_staff(array['owner']::public.staff_role[]));
grant select on public.staff_roles to authenticated;

---------------------------------------------------------------------------
-- Audit log: append-only, including for the service role.
---------------------------------------------------------------------------
create table public.audit_log (
  id bigint generated always as identity primary key,
  actor_id uuid,
  actor_kind text not null check (actor_kind in ('member', 'partner', 'staff', 'system')),
  action text not null,
  target_type text,
  target_id text,
  meta jsonb,
  created_at timestamptz not null default now()
);
alter table public.audit_log enable row level security;
create policy audit_owner_read on public.audit_log for select to authenticated
  using (public.is_staff(array['owner']::public.staff_role[]));
grant select on public.audit_log to authenticated;
revoke update, delete, truncate on public.audit_log from service_role;

create function public.audit(
  p_actor_kind text, p_action text, p_target_type text default null,
  p_target_id text default null, p_meta jsonb default null
) returns void
language sql security definer set search_path = '' as $$
  insert into public.audit_log (actor_id, actor_kind, action, target_type, target_id, meta)
  values (auth.uid(), p_actor_kind, p_action, p_target_type, p_target_id, p_meta);
$$;

---------------------------------------------------------------------------
-- Cities, areas, travel time
---------------------------------------------------------------------------
create table public.cities (
  code text primary key,
  name text not null,
  timezone text not null default 'Asia/Kolkata',
  is_open boolean not null default false,
  weekly_matching_open boolean not null default false,
  require_pair_review boolean not null default true,
  max_male_share numeric(4,3) not null default 0.600 check (max_male_share between 0 and 1),
  created_at timestamptz not null default now()
);
alter table public.cities enable row level security;
create policy cities_read on public.cities for select to anon, authenticated using (true);
-- The join screen needs the city list before sign-in; ratio settings stay private.
grant select (code, name, timezone, is_open, weekly_matching_open)
  on public.cities to anon, authenticated;

create table public.areas (
  id uuid primary key default gen_random_uuid(),
  city_code text not null references public.cities(code),
  name text not null,
  centroid extensions.geography(point, 4326) not null,
  unique (city_code, name)
);
alter table public.areas enable row level security;
create policy areas_read on public.areas for select to authenticated using (true);
grant select on public.areas to authenticated;

create table public.area_travel_minutes (
  from_area uuid not null references public.areas(id) on delete cascade,
  to_area uuid not null references public.areas(id) on delete cascade,
  minutes smallint not null check (minutes between 0 and 300),
  refreshed_at timestamptz not null default now(),
  primary key (from_area, to_area)
);
alter table public.area_travel_minutes enable row level security;
create policy travel_read on public.area_travel_minutes for select to authenticated using (true);
grant select on public.area_travel_minutes to authenticated;

---------------------------------------------------------------------------
-- Config and flags. Members only see keys marked public.
---------------------------------------------------------------------------
create table public.app_config (
  key text primary key,
  value jsonb not null,
  is_public boolean not null default false,
  updated_at timestamptz not null default now()
);
alter table public.app_config enable row level security;
create policy app_config_public_read on public.app_config for select to authenticated
  using (is_public);
grant select on public.app_config to authenticated;
create trigger app_config_updated before update on public.app_config
  for each row execute function public.set_updated_at();

create table public.feature_flags (
  key text not null,
  city_code text references public.cities(code),
  enabled boolean not null default false,
  updated_at timestamptz not null default now(),
  -- A null city is the global default; only one of those may exist per key.
  unique nulls not distinct (key, city_code)
);
alter table public.feature_flags enable row level security;
create policy feature_flags_read on public.feature_flags for select to authenticated using (true);
grant select on public.feature_flags to authenticated;
create trigger feature_flags_updated before update on public.feature_flags
  for each row execute function public.set_updated_at();

create function public.cfg(p_key text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select value from public.app_config where key = p_key;
$$;

-- A city row overrides the global row.
create function public.flag(p_key text, p_city text default null) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select enabled from public.feature_flags where key = p_key and city_code = p_city),
    (select enabled from public.feature_flags where key = p_key and city_code is null),
    false);
$$;

---------------------------------------------------------------------------
-- Members
---------------------------------------------------------------------------
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  first_name text not null default '' check (char_length(first_name) <= 30),
  gender public.gender,
  interested_in public.gender[] not null default '{}',
  birth_date date,
  city_code text references public.cities(code),
  area_id uuid references public.areas(id),
  intent public.intent,
  job_title text check (char_length(job_title) <= 60),
  company text check (char_length(company) <= 60),
  education text check (char_length(education) <= 80),
  height_cm smallint check (height_cm between 120 and 230),
  languages text[] not null default '{}',
  religion text check (char_length(religion) <= 30),
  diet text check (diet in ('veg', 'eggetarian', 'non_veg', 'vegan', 'jain')),
  smoking text check (smoking in ('never', 'sometimes', 'often')),
  drinking text check (drinking in ('never', 'sometimes', 'often')),
  has_children boolean,
  wants_children text check (wants_children in ('yes', 'no', 'open')),
  onboarding_state public.onboarding_state not null default 'new',
  private_photos boolean not null default false,
  paused_at timestamptz,
  is_reviewed boolean not null default false,
  reliability numeric(4,3) not null default 1.000 check (reliability between 0 and 1),
  last_intro_at timestamptz,
  last_active_at timestamptz not null default now(),
  ignored_weeks smallint not null default 0,
  cooldown_until timestamptz,
  invites_left smallint not null default 2 check (invites_left >= 0),
  deleted_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index profiles_pool_idx on public.profiles (city_code, onboarding_state)
  where deleted_at is null;
create trigger profiles_updated before update on public.profiles
  for each row execute function public.set_updated_at();

-- Column grants below are the main protection. This trigger adds the rules a
-- grant cannot express and backstops the server-only columns. It checks
-- current_user rather than auth.role(): inside a security definer function the
-- JWT role is still 'authenticated', which would block the server functions
-- that are meant to change these columns.
create function public.profiles_guard() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.area_id is not null
     and (new.area_id is distinct from old.area_id or new.city_code is distinct from old.city_code)
     and not exists (select 1 from public.areas a
                     where a.id = new.area_id and a.city_code = new.city_code) then
    raise exception using errcode = 'P0001', message = 'area_not_in_city',
      detail = 'Choose an area in your city.';
  end if;

  if current_user in ('anon', 'authenticated') then
    if new.id is distinct from old.id
       or new.birth_date is distinct from old.birth_date
       or new.onboarding_state is distinct from old.onboarding_state
       or new.reliability is distinct from old.reliability
       or new.is_reviewed is distinct from old.is_reviewed
       or new.cooldown_until is distinct from old.cooldown_until
       or new.paused_at is distinct from old.paused_at
       or new.last_intro_at is distinct from old.last_intro_at
       or new.ignored_weeks is distinct from old.ignored_weeks
       or new.invites_left is distinct from old.invites_left
       or new.deleted_at is distinct from old.deleted_at
       -- Set once: gender drives pricing and the ratio cap, city drives the pool.
       or (old.gender is not null and new.gender is distinct from old.gender)
       or (old.city_code is not null and new.city_code is distinct from old.city_code) then
      raise exception using errcode = '42501', message = 'protected_field';
    end if;
  end if;
  return new;
end $$;
create trigger profiles_guard before update on public.profiles
  for each row execute function public.profiles_guard();

alter table public.profiles enable row level security;
create policy profiles_self_read on public.profiles for select to authenticated
  using (id = (select auth.uid()));
create policy profiles_self_update on public.profiles for update to authenticated
  using (id = (select auth.uid()) and onboarding_state not in ('banned', 'deleted'))
  with check (id = (select auth.uid()));
grant select on public.profiles to authenticated;
grant update (
  first_name, gender, interested_in, city_code, area_id, intent, job_title, company,
  education, height_cm, languages, religion, diet, smoking, drinking, has_children,
  wants_children, private_photos
) on public.profiles to authenticated;

---------------------------------------------------------------------------
-- Private details
---------------------------------------------------------------------------
create table public.private_details (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  phone_e164 text not null unique,
  email extensions.citext,
  legal_name text,
  doc_last4 text check (char_length(doc_last4) <= 8),
  doc_fingerprint bytea,  -- only populate after legal sign-off
  marketing_opt_in boolean not null default false,
  updated_at timestamptz not null default now()
);
create unique index private_details_fp_idx on public.private_details (doc_fingerprint)
  where doc_fingerprint is not null;
create trigger private_details_updated before update on public.private_details
  for each row execute function public.set_updated_at();

alter table public.private_details enable row level security;
create policy private_self_read on public.private_details for select to authenticated
  using (user_id = (select auth.uid()));
create policy private_self_update on public.private_details for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy private_staff_read on public.private_details for select to authenticated
  using (public.is_staff(array['owner', 'safety', 'support']::public.staff_role[]));
grant select (user_id, phone_e164, email, marketing_opt_in, updated_at)
  on public.private_details to authenticated;
grant update (email, marketing_opt_in) on public.private_details to authenticated;

---------------------------------------------------------------------------
-- Verifications
---------------------------------------------------------------------------
create table public.verifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  provider text not null,
  provider_ref text not null unique,
  status public.verification_status not null default 'pending',
  liveness_passed boolean,
  face_match_score numeric(5,4),
  name_match boolean,
  dob date,
  failure_reason text,
  attempts smallint not null default 1,
  created_at timestamptz not null default now(),
  completed_at timestamptz
);
create index verifications_user_idx on public.verifications (user_id, created_at desc);
alter table public.verifications enable row level security;
create policy verifications_own_read on public.verifications for select to authenticated
  using (user_id = (select auth.uid()));
create policy verifications_staff_read on public.verifications for select to authenticated
  using (public.is_staff(array['owner', 'safety', 'support']::public.staff_role[]));
-- No match scores for the client: they would help someone tune a spoof.
grant select (id, user_id, provider, status, failure_reason, attempts, created_at, completed_at)
  on public.verifications to authenticated;

---------------------------------------------------------------------------
-- Photos. Rows are written only by the server, so moderation can't be skipped.
---------------------------------------------------------------------------
create table public.photos (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  -- Object name in the 'photos' bucket: the server's checked copy, which members
  -- can't write to (see 0012_storage.sql).
  storage_path text not null unique,
  position smallint not null check (position between 0 and 5),
  width int,
  height int,
  has_face boolean,
  matches_selfie boolean,
  moderation public.moderation_status not null default 'pending',
  moderation_labels jsonb,
  created_at timestamptz not null default now(),
  unique (user_id, position) deferrable initially immediate,
  check (storage_path ~ ('^' || user_id::text || '/checked/[A-Za-z0-9-]+\.(jpg|webp)$'))
);
alter table public.photos enable row level security;
create policy photos_own_read on public.photos for select to authenticated
  using (user_id = (select auth.uid()));
grant select (id, user_id, storage_path, position, width, height, has_face, matches_selfie,
  moderation, created_at) on public.photos to authenticated;

---------------------------------------------------------------------------
-- Prompts
---------------------------------------------------------------------------
create table public.prompts (
  id text primary key,
  question text not null,
  category text not null,
  is_active boolean not null default true,
  sort smallint not null default 0
);
alter table public.prompts enable row level security;
create policy prompts_read on public.prompts for select to authenticated using (is_active);
grant select on public.prompts to authenticated;

create table public.profile_prompts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  prompt_id text not null references public.prompts(id),
  answer text not null check (char_length(answer) between 10 and 200),
  position smallint not null check (position between 0 and 2),
  moderation public.moderation_status not null default 'pending',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, position),
  unique (user_id, prompt_id)
);
create trigger profile_prompts_updated before update on public.profile_prompts
  for each row execute function public.set_updated_at();
alter table public.profile_prompts enable row level security;
create policy profile_prompts_own_read on public.profile_prompts for select to authenticated
  using (user_id = (select auth.uid()));
grant select on public.profile_prompts to authenticated;  -- writes go through save_prompt()

---------------------------------------------------------------------------
-- Reference rows the functions depend on. Present in every environment.
---------------------------------------------------------------------------
insert into public.cities (code, name) values ('blr', 'Bengaluru'), ('pnq', 'Pune');

insert into public.app_config (key, value, is_public) values
  ('min_join_age', '21', true),
  ('matching_age_range', '{"min": 21, "max": 99}', false),
  ('intro_window_hours', '48', true),
  ('note_max_chars', '140', true),
  ('drop_weekday', '4', true),
  ('drop_time', '"20:00"', true),
  ('max_intros_by_gender', '{"woman": 2, "man": 1, "nonbinary": 1}', false),
  ('max_pairs_per_person', '2', false),
  ('min_mutual_score', '0.6', false),
  ('explore_share', '0.2', false),
  ('weights',
   '{"values": 0.35, "nice_to_haves": 0.25, "lifestyle": 0.15, "written": 0.15, "taste": 0.10}',
   false),
  ('date_pass_price_paise', '39900', true),
  ('date_pass_free_genders', '["woman"]', true),
  ('chat_close_days', '7', true),
  ('hard_delete_after_days', '30', false),
  ('inactivity_erase_months', '12', false),
  ('consent_notice_version', '"v1"', true);

insert into public.feature_flags (key, enabled) values
  ('same_gender_intros', false),
  ('photos_hidden_until_mutual', false),
  ('show_first_yes_to_other', true),
  ('man_first_mode', false),
  ('chat_on_mutual_yes', false),
  ('voice_interview', false),
  ('pass_via_iap', false);
