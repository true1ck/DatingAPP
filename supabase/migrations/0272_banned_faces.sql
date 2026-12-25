-- Someone banned who comes back with a new number (plan sections 12 and 16).
--
-- When a member is banned, one picture of their face is kept aside (by the
-- banned-faces function), and with a photo provider also added to its set of
-- banned faces. Every new selfie is compared with that set, and a match waits
-- for a person. Without a provider staff see the banned accounts' pictures
-- beside the selfie and compare by eye. An unban takes both away again.

create table public.banned_faces (
  id uuid primary key default gen_random_uuid(),
  -- No reference: kept when the banned account is erased, which is the point.
  banned_user_id uuid not null unique,
  -- To sort the pictures staff compare by eye. No name, no number.
  gender public.gender,
  birth_year int,
  city_code text,
  banned_at timestamptz not null default now(),
  -- Object in the 'banned-faces' bucket, once copied.
  image_path text,
  -- In the provider's set of banned faces, when there is a provider.
  face_id text,
  -- Unbanned: waiting to be taken out of both.
  removed_at timestamptz,
  tries int not null default 0,
  claimed_at timestamptz
);
create unique index banned_faces_face on public.banned_faces (face_id) where face_id is not null;
alter table public.banned_faces enable row level security;  -- functions only

-- What a provider found, by the selfie (a verification or a selfie check).
create table public.face_matches (
  selfie_id uuid not null,
  banned_face_id uuid not null references public.banned_faces(id) on delete cascade,
  similarity numeric(5,2) not null,
  found_at timestamptz not null default now(),
  primary key (selfie_id, banned_face_id)
);
alter table public.face_matches enable row level security;  -- functions only

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('banned-faces', 'banned-faces', false, 8388608, array['image/jpeg'])
on conflict (id) do nothing;
create policy banned_faces_safety_read on storage.objects for select to authenticated
  using (bucket_id = 'banned-faces'
         and public.is_staff(array['owner', 'safety']::public.staff_role[]));

create function public.note_banned_face() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.onboarding_state = 'banned' then
    insert into public.banned_faces (banned_user_id, gender, birth_year, city_code)
    values (new.id, new.gender, extract(year from new.birth_date)::int, new.city_code)
    on conflict (banned_user_id) do update
      set removed_at = null, banned_at = now(), tries = 0, claimed_at = null;
  elsif new.onboarding_state <> 'deleted' then
    update public.banned_faces f set removed_at = now(), tries = 0, claimed_at = null
    where f.banned_user_id = new.id and f.removed_at is null;
  end if;
  return null;
end $$;
create trigger profiles_banned_face after update of onboarding_state on public.profiles
  for each row when ((old.onboarding_state = 'banned') is distinct from
                     (new.onboarding_state = 'banned'))
  execute function public.note_banned_face();

insert into public.banned_faces (banned_user_id, gender, birth_year, city_code)
select p.id, p.gender, extract(year from p.birth_date)::int, p.city_code
from public.profiles p where p.onboarding_state = 'banned';

---------------------------------------------------------------------------
-- The banned-faces function (service role)
---------------------------------------------------------------------------
-- What is waiting: a picture to keep aside, one to take away, or, with
-- `p_index` (there is a provider), one not yet in its set. `sources` are where a
-- picture of them may be found, best first.
create function public.claim_banned_faces(p_index boolean, p_limit int default 10)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_claimed jsonb;
begin
  with due as (
    select f.id from public.banned_faces f
    where (f.claimed_at is null or f.claimed_at < now() - interval '4 minutes')
      and (f.removed_at is not null
        or (f.tries < 5 and (f.image_path is null
                             or (coalesce(p_index, false) and f.face_id is null))))
    order by (f.removed_at is null), f.banned_at
    limit least(greatest(coalesce(p_limit, 10), 1), 50)
    for update skip locked
  ), claimed as (
    update public.banned_faces f set claimed_at = now() from due where f.id = due.id
    returning f.*
  )
  select jsonb_agg(jsonb_build_object(
    'id', c.id,
    'forget', c.removed_at is not null,
    'image_path', c.image_path,
    'face_id', c.face_id,
    'sources', case when c.removed_at is null and c.image_path is null then coalesce((
      select jsonb_agg(jsonb_build_object('bucket', s.bucket, 'path', s.path)
                       order by s.rank, s.at desc)
      from (
        -- A selfie that passed, then one still waiting, then their photos.
        select 'selfies' as bucket, v.user_id::text || '/' || v.id::text || '.jpg' as path,
          case when v.status = 'passed' then 1 else 2 end as rank,
          coalesce(v.completed_at, v.created_at) as at
        from public.verifications v
        where v.user_id = c.banned_user_id and v.selfie_deleted_at is null
          and (v.status = 'passed' or v.selfie_at is not null)
        union all
        select 'selfies', k.user_id::text || '/' || k.id::text || '.jpg',
          case when k.passed then 1 else 3 end, k.uploaded_at
        from public.selfie_checks k
        where k.user_id = c.banned_user_id and k.selfie_deleted_at is null
          and k.uploaded_at is not null
        union all
        select 'photos', ph.storage_path,
          case when ph.matches_selfie then 4 when ph.has_face then 5 else 6 end
            + ph.position / 10.0, ph.created_at
        from public.photos ph
        where ph.user_id = c.banned_user_id and ph.moderation <> 'rejected'
      ) s), '[]'::jsonb) else '[]'::jsonb end))
  into v_claimed
  from claimed c;
  return coalesce(v_claimed, '[]'::jsonb);
end $$;
grant execute on function public.claim_banned_faces(boolean, int) to service_role;

create function public.banned_face_kept(p_id uuid, p_image_path text, p_face_id text default null)
returns void
language sql security definer set search_path = '' as $$
  update public.banned_faces f set image_path = coalesce(p_image_path, f.image_path),
    face_id = coalesce(p_face_id, f.face_id), claimed_at = null,
    -- Still not in the provider's set: not tried for ever.
    tries = case when coalesce(p_face_id, f.face_id) is null then f.tries + 1 else 0 end
  where f.id = p_id;
$$;
grant execute on function public.banned_face_kept(uuid, text, text) to service_role;

create function public.banned_face_failed(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v_tries int;
begin
  update public.banned_faces f set tries = f.tries + 1 where f.id = p_id
  returning f.tries into v_tries;
  if v_tries = 5 then
    perform public.raise_alert('banned_face', 'warn', 'banned_face:' || p_id,
      'A banned member''s face could not be kept for comparison. Ask whoever runs the server.');
  end if;
end $$;
grant execute on function public.banned_face_failed(uuid) to service_role;

-- Gone from the bucket and the provider. One banned again meanwhile stays.
create function public.banned_face_forgotten(p_id uuid) returns void
language sql security definer set search_path = '' as $$
  delete from public.banned_faces f where f.id = p_id and f.removed_at is not null;
$$;
grant execute on function public.banned_face_forgotten(uuid) to service_role;

-- [{face_id, similarity}] from the provider; how many are banned accounts. They
-- replace what was noted for an earlier picture of the same check.
create function public.record_face_matches(p_selfie_id uuid, p_matches jsonb) returns int
language plpgsql security definer set search_path = '' as $$
declare v_count int;
begin
  delete from public.face_matches m where m.selfie_id = p_selfie_id;
  insert into public.face_matches (selfie_id, banned_face_id, similarity)
  select p_selfie_id, f.id, max((m ->> 'similarity')::numeric)
  from jsonb_array_elements(coalesce(p_matches, '[]'::jsonb)) m
  join public.banned_faces f on f.face_id = m ->> 'face_id' and f.removed_at is null
  where not exists (select 1 from public.verifications v
                    where v.id = p_selfie_id and v.user_id = f.banned_user_id)
  group by f.id;
  get diagnostics v_count = row_count;
  return v_count;
end $$;
grant execute on function public.record_face_matches(uuid, jsonb) to service_role;

select cron.schedule('banned-faces', '*/5 * * * *', $$
  select public.invoke_edge_function('banned-faces')
  where exists (select 1 from public.banned_faces f
                where f.removed_at is not null or (f.image_path is null and f.tries < 5))
$$);
-- Once a day, those kept before a provider was set up.
select cron.schedule('banned-faces-index', '33 3 * * *', $$
  select public.invoke_edge_function('banned-faces')
  where exists (select 1 from public.banned_faces f where f.face_id is null and f.tries < 5)
$$);

---------------------------------------------------------------------------
-- Staff
---------------------------------------------------------------------------
create function public.banned_face_json(p_face public.banned_faces, p_similarity numeric)
returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', p_face.id, 'banned_at', p_face.banned_at,
    'gender', p_face.gender, 'birth_year', p_face.birth_year, 'city_code', p_face.city_code,
    'has_picture', p_face.image_path is not null, 'similarity', p_similarity,
    -- While the account is still there, its page says why.
    'member_id', (select p.id from public.profiles p where p.id = p_face.banned_user_id),
    'first_name', (select nullif(btrim(p.first_name), '') from public.profiles p
                   where p.id = p_face.banned_user_id));
$$;

-- For one selfie: what the provider matched, and pictures to compare by eye,
-- likeliest first.
create function public.admin_face_check(selfie_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_selfie uuid := admin_face_check.selfie_id;
  v_p public.profiles;
begin
  perform public.require_staff(array['owner', 'safety']::public.staff_role[]);
  select p.* into v_p from public.profiles p
  where p.id = coalesce(
    (select v.user_id from public.verifications v where v.id = v_selfie),
    (select c.user_id from public.selfie_checks c where c.id = v_selfie));
  if v_p.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such check.';
  end if;
  return jsonb_build_object(
    'matches', coalesce((
      select jsonb_agg(public.banned_face_json(f, m.similarity) order by m.similarity desc, f.id)
      from public.face_matches m
      join public.banned_faces f on f.id = m.banned_face_id and f.removed_at is null
      where m.selfie_id = v_selfie), '[]'::jsonb),
    'look_alikes', coalesce((
      select jsonb_agg(public.banned_face_json(x.f, null) order by x.n)
      from (
        select f, row_number() over (
          order by (f.gender = v_p.gender) desc nulls last,
            (f.city_code = v_p.city_code) desc nulls last,
            abs(f.birth_year - extract(year from v_p.birth_date)) nulls last,
            f.banned_at desc, f.id) as n
        from public.banned_faces f
        where f.removed_at is null and f.image_path is not null and f.banned_user_id <> v_p.id
          and not exists (select 1 from public.face_matches m
                          where m.selfie_id = v_selfie and m.banned_face_id = f.id)
      ) x where x.n <= 12), '[]'::jsonb),
    'kept', (select count(*) from public.banned_faces f
             where f.removed_at is null and f.image_path is not null));
end $$;
grant execute on function public.admin_face_check(uuid) to authenticated;

create function public.admin_banned_face_path(face_id uuid) returns text
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_path text;
  v_face uuid := admin_banned_face_path.face_id;
begin
  perform public.require_staff(array['owner', 'safety']::public.staff_role[]);
  select f.image_path into v_path from public.banned_faces f
  where f.id = v_face and f.removed_at is null;
  if v_path is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No picture kept.';
  end if;
  perform public.audit('staff', 'banned_face_viewed', 'banned_face', v_face::text);
  return v_path;
end $$;
grant execute on function public.admin_banned_face_path(uuid) to authenticated;
