-- M2: verification results, interview, preferences, photos, prompts, profile
-- submission and staff review.

alter table public.profiles
  add column profile_submitted_at timestamptz,
  add column review_note text;  -- what the reviewer asked the member to change
alter table public.photos add column rejection_reason text;
alter table public.profile_prompts add column rejection_reason text;
alter table public.verifications add column selfie_deleted_at timestamptz;
grant select (rejection_reason) on public.photos to authenticated;

-- true once an automatic photo check (Rekognition) is switched on. Until then
-- photos are reviewed by staff together with the profile.
insert into public.app_config (key, value) values ('photo_auto_moderation', 'false');

create policy photos_object_staff_read on storage.objects for select to authenticated
  using (bucket_id = 'photos'
         and public.is_staff(array['owner', 'reviewer', 'safety']::public.staff_role[]));

---------------------------------------------------------------------------
-- Guards
---------------------------------------------------------------------------
create function public.require_state(p_allowed public.onboarding_state[]) returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_consented_member();
  v_state public.onboarding_state;
begin
  select onboarding_state into v_state from public.profiles where id = v_uid;
  if v_state = any (p_allowed) then
    return v_uid;
  elsif v_state = 'profile_submitted' then
    raise exception using errcode = 'P0001', message = 'under_review',
      detail = 'We''re reviewing your profile. You can change it once we''re done.';
  end if;
  raise exception using errcode = 'P0001', message = 'wrong_step',
    detail = 'Finish the earlier steps first.';
end $$;

create function public.require_staff(p_roles public.staff_role[]) returns uuid
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_staff(p_roles) then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Your role can''t do this.';
  end if;
  return auth.uid();
end $$;

---------------------------------------------------------------------------
-- Interview
---------------------------------------------------------------------------
create function public.save_interview_answer(
  question_id text,
  choice_ids text[] default null,
  scale_value smallint default null,
  written text default null
) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_state(array['id_verified', 'interview_done', 'approved',
    'rejected', 'active', 'paused']::public.onboarding_state[]);
  v_q public.interview_questions;
  v_ids text[] := save_interview_answer.choice_ids;
  v_scale smallint := save_interview_answer.scale_value;
  v_text text := nullif(regexp_replace(coalesce(save_interview_answer.written, ''),
                                       '^\s+|\s+$', '', 'g'), '');
  v_ok boolean;
begin
  select * into v_q from public.interview_questions q
  where q.id = save_interview_answer.question_id and q.is_active;

  if v_q.id is null then
    v_ok := false;
  elsif v_q.kind in ('single', 'multi') then
    v_ok := v_scale is null and v_text is null
      and coalesce(cardinality(v_ids), 0) >= 1
      and (v_q.kind = 'multi' or cardinality(v_ids) = 1)
      and cardinality(v_ids) = (select count(distinct x) from unnest(v_ids) as x)
      and not exists (
        select 1 from unnest(v_ids) as x
        where x is null or not exists (
          select 1 from jsonb_array_elements(v_q.options) o where o ->> 'id' = x));
  elsif v_q.kind = 'scale' then
    v_ok := v_ids is null and v_text is null and coalesce(v_scale between 1 and 5, false);
  else
    v_ok := v_ids is null and v_scale is null;
    if v_ok and char_length(coalesce(v_text, '')) < 40 then
      raise exception using errcode = 'P0001', message = 'too_short',
        detail = 'Write at least 40 characters.';
    elsif v_ok and char_length(v_text) > 400 then
      raise exception using errcode = 'P0001', message = 'too_long',
        detail = 'Keep it under 400 characters.';
    end if;
  end if;

  if not v_ok then
    raise exception using errcode = 'P0001', message = 'invalid_choice',
      detail = 'That answer doesn''t fit the question.';
  end if;

  insert into public.interview_answers as a (user_id, question_id, choice_ids, scale_value, written)
  values (v_uid, v_q.id, v_ids, v_scale, v_text)
  on conflict (user_id, question_id) do update set
    choice_ids = excluded.choice_ids,
    scale_value = excluded.scale_value,
    written = excluded.written,
    embedding = case when a.written is distinct from excluded.written then null
                     else a.embedding end,
    embedded_at = case when a.written is distinct from excluded.written then null
                       else a.embedded_at end;
end $$;
grant execute on function public.save_interview_answer(text, text[], smallint, text)
  to authenticated;

---------------------------------------------------------------------------
-- Preferences. The engine (services/engine) applies the same "meets" rules.
---------------------------------------------------------------------------
-- A whole number, or null when the value is anything else.
create function public.jsonb_int(p jsonb) returns int
language sql immutable set search_path = '' as $$
  select case when jsonb_typeof(p) = 'number' and p::text ~ '^\d{1,6}$' then p::text::int end;
$$;

-- A non-empty list of short strings, all from p_allowed when it is given.
create function public.jsonb_choices(p jsonb, p_allowed text[] default null) returns boolean
language plpgsql immutable set search_path = '' as $$
begin
  if coalesce(jsonb_typeof(p), '') <> 'array' then return false; end if;
  if jsonb_array_length(p) not between 1 and 20 then return false; end if;
  return not exists (
    select 1 from jsonb_array_elements(p) e
    where jsonb_typeof(e) <> 'string'
       or char_length(e #>> '{}') not between 1 and 30
       or (p_allowed is not null and not (e #>> '{}' = any (p_allowed))));
end $$;

create function public.preference_is_valid(p_attribute text, p_value jsonb) returns boolean
language plpgsql immutable set search_path = '' as $$
declare
  v_min int;
  v_max int;
begin
  if coalesce(jsonb_typeof(p_value), '') <> 'object' then return false; end if;
  v_min := public.jsonb_int(p_value -> 'min');
  v_max := public.jsonb_int(p_value -> 'max');
  case p_attribute
    when 'age' then
      return coalesce(v_min >= 21 and v_max <= 99 and v_min <= v_max, false);
    when 'height' then
      return coalesce(v_min >= 120 and v_max <= 230 and v_min <= v_max, false);
    when 'travel_minutes' then
      return coalesce(v_max between 5 and 180, false);
    when 'intent' then
      return public.jsonb_choices(p_value -> 'any_of',
        array['serious', 'marriage_1_2y', 'marriage_open', 'not_sure']);
    when 'diet' then
      return public.jsonb_choices(p_value -> 'any_of',
        array['veg', 'eggetarian', 'non_veg', 'vegan', 'jain']);
    when 'smoking', 'drinking' then
      return public.jsonb_choices(p_value -> 'any_of', array['never', 'sometimes', 'often']);
    when 'children' then
      -- {"has_children": false} and/or {"any_of": [what they want]}
      if not (p_value ? 'has_children' or p_value ? 'any_of') then return false; end if;
      if p_value ? 'has_children'
         and jsonb_typeof(p_value -> 'has_children') <> 'boolean' then return false; end if;
      return not (p_value ? 'any_of')
        or public.jsonb_choices(p_value -> 'any_of', array['yes', 'no', 'open']);
    when 'religion', 'languages' then
      return public.jsonb_choices(p_value -> 'any_of');
    else
      return false;
  end case;
end $$;

-- Whether p_other meets one preference. Anything unknown about them does not.
create function public.meets_preference(
  p_attribute text, p_value jsonb, p_other public.profiles, p_travel_minutes int
) returns boolean
language sql stable set search_path = '' as $$
  select coalesce(case p_attribute
    when 'age' then date_part('year', age(p_other.birth_date))
      between (p_value ->> 'min')::int and (p_value ->> 'max')::int
    when 'height' then p_other.height_cm
      between (p_value ->> 'min')::int and (p_value ->> 'max')::int
    when 'travel_minutes' then p_travel_minutes <= (p_value ->> 'max')::int
    when 'intent' then p_value -> 'any_of' ? p_other.intent::text
    when 'diet' then p_value -> 'any_of' ? p_other.diet
    when 'smoking' then p_value -> 'any_of' ? p_other.smoking
    when 'drinking' then p_value -> 'any_of' ? p_other.drinking
    when 'children' then
      (not (p_value ? 'has_children')
         or p_other.has_children = (p_value ->> 'has_children')::boolean)
      and (not (p_value ? 'any_of') or p_value -> 'any_of' ? p_other.wants_children)
    when 'religion' then exists (
      select 1 from jsonb_array_elements_text(p_value -> 'any_of') x
      where lower(x) = lower(p_other.religion))
    when 'languages' then exists (
      select 1 from jsonb_array_elements_text(p_value -> 'any_of') x, unnest(p_other.languages) l
      where lower(x) = lower(l))
  end, false);
$$;

-- For each must: the share of people the member could otherwise be introduced
-- to that it rules out. Null while the pool is too small to say anything.
create function public.excluded_shares(p_user_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  with me as (
    select * from public.profiles where id = p_user_id
  ),
  pool as (
    select p as profile,
           (select t.minutes from public.area_travel_minutes t
            where t.from_area = me.area_id and t.to_area = p.area_id) as minutes
    from public.profiles p, me
    where p.id <> me.id
      and p.city_code = me.city_code
      and p.onboarding_state in ('approved', 'active', 'paused')
      and p.gender = any (me.interested_in)
      and me.gender = any (p.interested_in)
  ),
  size as (select count(*)::int as n from pool)
  select jsonb_build_object(
    'pool_size', (select n from size),
    'excluded_share', coalesce((
      select jsonb_object_agg(pr.attribute,
        case when (select n from size) >= 20 then
          (select round(avg(case when public.meets_preference(
                     pr.attribute, pr.value, pool.profile, pool.minutes)
                   then 0 else 1 end), 3) from pool)
        end)
      from public.preferences pr
      where pr.user_id = p_user_id and pr.importance = 'must'), '{}'::jsonb));
$$;

create function public.save_preferences(items jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_state(array['id_verified', 'interview_done', 'approved',
    'rejected', 'active', 'paused']::public.onboarding_state[]);
  v_item jsonb;
begin
  if coalesce(jsonb_typeof(items), '') <> 'array' then
    raise exception using errcode = 'P0001', message = 'invalid_preference',
      detail = 'Send a list of preferences.';
  end if;

  for v_item in select * from jsonb_array_elements(items) loop
    if coalesce(v_item ->> 'importance', '') not in ('must', 'nice', 'none')
       or not public.preference_is_valid(v_item ->> 'attribute', v_item -> 'value') then
      raise exception using errcode = 'P0001', message = 'invalid_preference',
        detail = 'That preference isn''t valid: ' || coalesce(v_item ->> 'attribute', '?');
    end if;

    insert into public.preferences (user_id, attribute, importance, value)
    values (v_uid, v_item ->> 'attribute', (v_item ->> 'importance')::public.importance,
            v_item -> 'value')
    on conflict (user_id, attribute) do update
      set importance = excluded.importance, value = excluded.value;
  end loop;

  return public.excluded_shares(v_uid);
end $$;
grant execute on function public.save_preferences(jsonb) to authenticated;

---------------------------------------------------------------------------
-- Submit the interview
---------------------------------------------------------------------------
create function public.submit_interview() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_consented_member();
  v_p public.profiles;
  v_missing text[];
begin
  select * into v_p from public.profiles where id = v_uid for update;
  if v_p.onboarding_state = 'phone_verified' then
    raise exception using errcode = 'P0001', message = 'wrong_step',
      detail = 'Verify your identity first.';
  elsif v_p.onboarding_state <> 'id_verified' then
    return jsonb_build_object('state', v_p.onboarding_state);
  end if;

  select coalesce(array_agg(f.field order by f.field), array[]::text[]) into v_missing
  from (values
    ('first_name', v_p.first_name = ''),
    ('gender', v_p.gender is null),
    ('interested_in', cardinality(v_p.interested_in) = 0),
    ('city_code', v_p.city_code is null),
    ('area_id', v_p.area_id is null),
    ('intent', v_p.intent is null),
    ('preferences', not exists (select 1 from public.preferences where user_id = v_uid))
  ) as f(field, is_missing)
  where f.is_missing;

  v_missing := v_missing || array(
    select 'question:' || q.id
    from public.interview_questions q
    where q.is_active and not exists (
      select 1 from public.interview_answers a
      where a.user_id = v_uid and a.question_id = q.id)
    order by q.sort);

  if cardinality(v_missing) > 0 then
    raise exception using errcode = 'P0001', message = 'incomplete',
      detail = 'A few answers are still missing.', hint = to_jsonb(v_missing)::text;
  end if;

  update public.profiles set onboarding_state = 'interview_done' where id = v_uid;
  return jsonb_build_object('state', 'interview_done');
end $$;
grant execute on function public.submit_interview() to authenticated;

---------------------------------------------------------------------------
-- Prompts
---------------------------------------------------------------------------
-- Contact details and links don't belong on a profile or in a note.
create function public.has_contact_details(p_text text) returns boolean
language sql immutable set search_path = '' as $$
  select
    -- phone numbers, allowing spaces, dots and dashes between the digits
    p_text ~ '(\d[\s().-]*){8,}'
    -- email addresses and UPI ids
    or p_text ~* '[a-z0-9._%+-]+@[a-z0-9.-]+'
    -- links
    or p_text ~* '(https?://|www\.|\m[a-z0-9-]+\.(com|in|me|io|net|org|co|app|gg|ly)\M)'
    -- handles and "message me on ..." apps
    or p_text ~* '(^|\s)@[a-z0-9_.]{3,}'
    or p_text ~* '\m(instagram|insta|snapchat|telegram|whatsapp|linkedin)\M';
$$;

create function public.queue_for_review(
  p_item_type text, p_item_id uuid, p_user_id uuid, p_reason text, p_labels jsonb default null
) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.moderation_queue
                 where item_type = p_item_type and item_id = p_item_id
                   and reason = p_reason and status = 'pending') then
    insert into public.moderation_queue (item_type, item_id, user_id, reason, auto_labels)
    values (p_item_type, p_item_id, p_user_id, p_reason, p_labels);
  end if;
end $$;

create function public.save_prompt("position" smallint, prompt_id text, answer text)
returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_state(array['interview_done', 'approved', 'rejected', 'active',
    'paused']::public.onboarding_state[]);
  v_position smallint := save_prompt."position";
  v_prompt text := save_prompt.prompt_id;
  v_answer text := regexp_replace(coalesce(save_prompt.answer, ''), '^\s+|\s+$', '', 'g');
  v_id uuid;
begin
  if v_position is null or v_position not between 0 and 2
     or not exists (select 1 from public.prompts p where p.id = v_prompt and p.is_active) then
    raise exception using errcode = 'P0001', message = 'invalid_prompt',
      detail = 'Pick one of the prompts.';
  elsif char_length(v_answer) < 10 then
    raise exception using errcode = 'P0001', message = 'too_short',
      detail = 'Write at least 10 characters.';
  elsif char_length(v_answer) > 200 then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = 'Keep it under 200 characters.';
  elsif public.has_contact_details(v_answer) then
    raise exception using errcode = 'P0001', message = 'contains_contact_details',
      detail = 'Leave out phone numbers, handles and links.';
  elsif exists (select 1 from public.profile_prompts pp
                where pp.user_id = v_uid and pp.prompt_id = v_prompt
                  and pp.position <> v_position) then
    raise exception using errcode = 'P0001', message = 'duplicate_prompt',
      detail = 'You''ve already answered that one.';
  end if;

  insert into public.profile_prompts as pp (user_id, prompt_id, answer, position)
  values (v_uid, v_prompt, v_answer, v_position)
  on conflict (user_id, position) do update set
    prompt_id = excluded.prompt_id,
    answer = excluded.answer,
    moderation = case when pp.answer = excluded.answer and pp.prompt_id = excluded.prompt_id
                      then pp.moderation else 'pending' end,
    rejection_reason = case when pp.answer = excluded.answer
                             and pp.prompt_id = excluded.prompt_id
                            then pp.rejection_reason end
  returning id into v_id;

  -- Before the first approval the whole profile is reviewed; after it, edits are.
  if exists (select 1 from public.profiles p where p.id = v_uid and p.is_reviewed
             and p.onboarding_state <> 'rejected')
     and exists (select 1 from public.profile_prompts pp
                 where pp.id = v_id and pp.moderation = 'pending') then
    perform public.queue_for_review('prompt', v_id, v_uid, 'edited');
  end if;
end $$;
grant execute on function public.save_prompt(smallint, text, text) to authenticated;

-- Name and work text can be edited directly; after approval, staff see edits.
create function public.queue_profile_edit() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() = new.id and new.is_reviewed
     and (new.first_name, new.job_title, new.company, new.education)
         is distinct from (old.first_name, old.job_title, old.company, old.education) then
    perform public.queue_for_review('profile', new.id, new.id, 'profile_text_edited');
  end if;
  return new;
end $$;
create trigger profiles_queue_edit after update on public.profiles
  for each row execute function public.queue_profile_edit();

---------------------------------------------------------------------------
-- Photos. Rows are written by the photo-upload-complete function after it has
-- checked the file; members can only reorder and delete.
---------------------------------------------------------------------------
create function public.photo_upload_allowed(p_user_id uuid) returns void
language plpgsql stable security definer set search_path = '' as $$
declare v_state public.onboarding_state;
begin
  select onboarding_state into v_state from public.profiles where id = p_user_id;
  if v_state = 'profile_submitted' then
    raise exception using errcode = 'P0001', message = 'under_review',
      detail = 'We''re reviewing your profile. You can change it once we''re done.';
  elsif v_state is null or v_state not in
        ('interview_done', 'approved', 'rejected', 'active', 'paused') then
    raise exception using errcode = 'P0001', message = 'wrong_step',
      detail = 'Finish the earlier steps first.';
  elsif not public.has_core_consent(p_user_id) then
    raise exception using errcode = 'P0001', message = 'consent_required',
      detail = 'Please read and accept the privacy notice first.';
  end if;
end $$;
grant execute on function public.photo_upload_allowed(uuid) to service_role;

create function public.register_photo(
  p_user_id uuid,
  p_photo_id uuid,
  p_path text,
  p_position smallint,
  p_moderation public.moderation_status,
  p_has_face boolean default null,
  p_matches_selfie boolean default null,
  p_labels jsonb default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_old public.photos;
  v_reviewed boolean;
begin
  perform public.photo_upload_allowed(p_user_id);
  perform 1 from public.profiles where id = p_user_id for update;

  -- A retry of the same upload changes nothing.
  if exists (select 1 from public.photos where id = p_photo_id and user_id = p_user_id) then
    return jsonb_build_object('replaced_path', null);
  end if;

  delete from public.photos where user_id = p_user_id and position = p_position
  returning * into v_old;
  if v_old.id is not null then
    delete from public.moderation_queue
    where item_type = 'photo' and item_id = v_old.id and status = 'pending';
  end if;

  insert into public.photos (id, user_id, storage_path, position, moderation, has_face,
                             matches_selfie, moderation_labels)
  values (p_photo_id, p_user_id, p_path, p_position, p_moderation, p_has_face,
          p_matches_selfie, p_labels);

  select is_reviewed and onboarding_state <> 'rejected' into v_reviewed
  from public.profiles where id = p_user_id;
  if p_moderation = 'pending'
     and (v_reviewed or public.cfg('photo_auto_moderation') = 'true'::jsonb) then
    perform public.queue_for_review('photo', p_photo_id, p_user_id, 'photo_check', p_labels);
  end if;

  return jsonb_build_object('replaced_path', v_old.storage_path);
end $$;
grant execute on function public.register_photo(
  uuid, uuid, text, smallint, public.moderation_status, boolean, boolean, jsonb) to service_role;

-- The first photo has to show the member.
create function public.check_main_photo(p_user_id uuid) returns void
language plpgsql stable security definer set search_path = '' as $$
declare v_main public.photos;
begin
  select * into v_main from public.photos
  where user_id = p_user_id order by position limit 1;
  if v_main.has_face = false then
    raise exception using errcode = 'P0001', message = 'no_face',
      detail = 'Your first photo needs to show your face.';
  elsif v_main.matches_selfie = false then
    raise exception using errcode = 'P0001', message = 'not_matching_selfie',
      detail = 'Your first photo needs to be of you.';
  end if;
end $$;

create function public.reorder_photos(photo_ids uuid[]) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_state(array['interview_done', 'approved', 'rejected', 'active',
    'paused']::public.onboarding_state[]);
begin
  if coalesce(cardinality(photo_ids), 0)
       <> (select count(*) from public.photos where user_id = v_uid)
     or cardinality(photo_ids) <> (select count(distinct x) from unnest(photo_ids) x)
     or exists (select 1 from unnest(photo_ids) x
                where not exists (select 1 from public.photos p
                                  where p.id = x and p.user_id = v_uid)) then
    raise exception using errcode = 'P0001', message = 'invalid_order',
      detail = 'List each of your photos once.';
  end if;

  set constraints public.photos_user_id_position_key deferred;
  update public.photos p set position = (o.n - 1)::smallint
  from unnest(photo_ids) with ordinality as o(id, n)
  where p.id = o.id and p.user_id = v_uid;
  set constraints public.photos_user_id_position_key immediate;

  perform public.check_main_photo(v_uid);
end $$;
grant execute on function public.reorder_photos(uuid[]) to authenticated;

-- Returns the storage path so the app can then remove the file.
create function public.delete_photo(photo_id uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_state(array['interview_done', 'approved', 'rejected', 'active',
    'paused']::public.onboarding_state[]);
  v_old public.photos;
  v_live boolean;
begin
  select onboarding_state in ('approved', 'active', 'paused') into v_live
  from public.profiles where id = v_uid for update;

  delete from public.photos p where p.id = delete_photo.photo_id and p.user_id = v_uid
  returning * into v_old;
  if v_old.id is null then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'That photo is already gone.';
  end if;
  if v_live and (select count(*) from public.photos
                 where user_id = v_uid and moderation <> 'rejected') < 3 then
    raise exception using errcode = 'P0001', message = 'need_3_photos',
      detail = 'Keep at least 3 photos. Add one before removing this.';
  end if;
  delete from public.moderation_queue
  where item_type = 'photo' and item_id = v_old.id and status = 'pending';

  set constraints public.photos_user_id_position_key deferred;
  update public.photos set position = position - 1
  where user_id = v_uid and position > v_old.position;
  set constraints public.photos_user_id_position_key immediate;
  if v_old.position = 0 then
    perform public.check_main_photo(v_uid);
  end if;

  return v_old.storage_path;
end $$;
grant execute on function public.delete_photo(uuid) to authenticated;

---------------------------------------------------------------------------
-- Submit the profile
---------------------------------------------------------------------------
create function public.submit_profile() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_consented_member();
  v_state public.onboarding_state;
  v_auto boolean := public.cfg('photo_auto_moderation') = 'true'::jsonb;
  v_usable int;
  v_approved int;
begin
  select onboarding_state into v_state from public.profiles where id = v_uid for update;
  if v_state in ('phone_verified', 'id_verified') then
    raise exception using errcode = 'P0001', message = 'wrong_step',
      detail = 'Finish the earlier steps first.';
  elsif v_state not in ('interview_done', 'rejected') then
    return jsonb_build_object('state', v_state);
  end if;

  select count(*) filter (where moderation <> 'rejected'),
         count(*) filter (where moderation = 'approved')
  into v_usable, v_approved
  from public.photos where user_id = v_uid;

  if v_usable < 3 or not exists (select 1 from public.photos
                                 where user_id = v_uid and position = 0
                                   and moderation <> 'rejected') then
    raise exception using errcode = 'P0001', message = 'need_3_photos',
      detail = 'Add at least 3 photos, with one of you first.';
  elsif v_auto and v_approved < 3 then
    raise exception using errcode = 'P0001', message = 'pending_moderation',
      detail = 'We''re still checking your photos. Try again shortly.';
  end if;
  perform public.check_main_photo(v_uid);

  if (select count(*) from public.profile_prompts
      where user_id = v_uid and moderation <> 'rejected') < 3 then
    raise exception using errcode = 'P0001', message = 'need_3_prompts',
      detail = 'Answer 3 prompts.';
  end if;

  update public.profiles
  set onboarding_state = 'profile_submitted', profile_submitted_at = now(), review_note = null
  where id = v_uid;
  return jsonb_build_object('state', 'profile_submitted');
end $$;
grant execute on function public.submit_profile() to authenticated;

---------------------------------------------------------------------------
-- Staff review
---------------------------------------------------------------------------
create function public.admin_review_queue() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(item order by submitted_at)
    from (
      select p.profile_submitted_at as submitted_at, jsonb_build_object(
        'user_id', p.id,
        'first_name', p.first_name,
        'age', date_part('year', age(p.birth_date))::int,
        'gender', p.gender,
        'city_code', p.city_code,
        'area', (select a.name from public.areas a where a.id = p.area_id),
        'job_title', p.job_title,
        'company', p.company,
        'education', p.education,
        'submitted_at', p.profile_submitted_at,
        'legal_initial', (select left(d.legal_name, 1) from public.private_details d
                          where d.user_id = p.id),
        'verification', (
          select jsonb_build_object('status', v.status, 'liveness_passed', v.liveness_passed,
                                    'name_match', v.name_match,
                                    'face_match_score', v.face_match_score)
          from public.verifications v where v.user_id = p.id
          order by v.created_at desc limit 1),
        'photos', coalesce((
          select jsonb_agg(jsonb_build_object('id', ph.id, 'path', ph.storage_path,
                   'position', ph.position, 'moderation', ph.moderation,
                   'has_face', ph.has_face, 'matches_selfie', ph.matches_selfie)
                 order by ph.position)
          from public.photos ph where ph.user_id = p.id), '[]'::jsonb),
        'prompts', coalesce((
          select jsonb_agg(jsonb_build_object('id', pp.id, 'question', q.question,
                   'answer', pp.answer, 'moderation', pp.moderation) order by pp.position)
          from public.profile_prompts pp join public.prompts q on q.id = pp.prompt_id
          where pp.user_id = p.id), '[]'::jsonb),
        'flags', coalesce((
          select jsonb_agg(m.reason order by m.created_at) from public.moderation_queue m
          where m.user_id = p.id and m.status = 'pending'), '[]'::jsonb)
      ) as item
      from public.profiles p
      where p.onboarding_state = 'profile_submitted' and p.id <> auth.uid()
      order by p.profile_submitted_at
      limit 50
    ) queue), '[]'::jsonb);
end $$;
grant execute on function public.admin_review_queue() to authenticated;

create function public.admin_review_profile(user_id uuid, decision text, reason text default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  v_uid uuid := admin_review_profile.user_id;
  v_decision text := admin_review_profile.decision;
  v_reason text := nullif(btrim(coalesce(admin_review_profile.reason, '')), '');
  v_p public.profiles;
  v_state public.onboarding_state;
begin
  if v_uid = v_staff then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Someone else has to review your own profile.';
  end if;
  select * into v_p from public.profiles p where p.id = v_uid for update;
  if v_p.id is null or v_p.onboarding_state <> 'profile_submitted' then
    raise exception using errcode = 'P0001', message = 'not_pending',
      detail = 'This profile is no longer waiting for review.';
  end if;

  if v_decision = 'approve' then
    update public.photos set moderation = 'approved'
    where user_id = v_uid and moderation = 'pending';
    update public.profile_prompts set moderation = 'approved'
    where user_id = v_uid and moderation = 'pending';
    if (select count(*) from public.photos
        where user_id = v_uid and moderation = 'approved') < 3 then
      raise exception using errcode = 'P0001', message = 'need_3_photos',
        detail = 'Fewer than 3 photos are approved. Ask for changes instead.';
    elsif (select count(*) from public.profile_prompts
           where user_id = v_uid and moderation = 'approved') < 3 then
      raise exception using errcode = 'P0001', message = 'need_3_prompts',
        detail = 'Fewer than 3 prompts are approved. Ask for changes instead.';
    end if;

    select case when c.weekly_matching_open and v_p.paused_at is null
                then 'active' else 'approved' end::public.onboarding_state
    into v_state from public.cities c where c.code = v_p.city_code;
    update public.profiles
    set onboarding_state = v_state, is_reviewed = true, review_note = null
    where id = v_uid;
    update public.moderation_queue
    set status = 'approved', decided_by = v_staff, decided_at = now()
    where user_id = v_uid and status = 'pending';
    perform public.enqueue_notification(v_uid, 'profile_approved', '{}'::jsonb, 'push');
  elsif v_decision in ('reject', 'request_changes') then
    if v_reason is null or char_length(v_reason) not between 5 and 500 then
      raise exception using errcode = 'P0001', message = 'reason_required',
        detail = 'Say what needs to change, in 5 to 500 characters.';
    end if;
    v_state := 'rejected';
    update public.profiles set onboarding_state = v_state, review_note = v_reason
    where id = v_uid;
    perform public.enqueue_notification(v_uid, 'profile_changes', '{}'::jsonb, 'push');
  else
    raise exception using errcode = 'P0001', message = 'invalid_decision',
      detail = 'Approve, reject or request changes.';
  end if;

  perform public.audit('staff', 'profile_' || v_decision, 'profile', v_uid::text,
    jsonb_build_object('before', v_p.onboarding_state, 'after', v_state, 'reason', v_reason));
  return jsonb_build_object('state', v_state);
end $$;
grant execute on function public.admin_review_profile(uuid, text, text) to authenticated;

-- Edits and flags raised outside a first review.
create function public.admin_moderation_queue() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(item order by created_at)
    from (
      select m.created_at, jsonb_build_object(
        'queue_id', m.id, 'item_type', m.item_type, 'item_id', m.item_id,
        'user_id', m.user_id, 'reason', m.reason, 'created_at', m.created_at,
        'first_name', p.first_name, 'job_title', p.job_title, 'company', p.company,
        'education', p.education,
        'photo_path', (select ph.storage_path from public.photos ph
                       where m.item_type = 'photo' and ph.id = m.item_id),
        'prompt_answer', (select pp.answer from public.profile_prompts pp
                          where m.item_type = 'prompt' and pp.id = m.item_id)
      ) as item
      from public.moderation_queue m
      join public.profiles p on p.id = m.user_id
      where m.status = 'pending' and p.onboarding_state <> 'profile_submitted'
        and m.user_id <> auth.uid()
      order by m.created_at
      limit 100
    ) queue), '[]'::jsonb);
end $$;
grant execute on function public.admin_moderation_queue() to authenticated;

create function public.admin_moderate(queue_id uuid, decision text, reason text default null)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_staff uuid := public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  v_item public.moderation_queue;
  v_status public.moderation_status;
  v_reason text := nullif(btrim(coalesce(admin_moderate.reason, '')), '');
begin
  if admin_moderate.decision is null or admin_moderate.decision not in ('approve', 'reject') then
    raise exception using errcode = 'P0001', message = 'invalid_decision',
      detail = 'Approve or reject.';
  end if;
  v_status := case admin_moderate.decision when 'approve' then 'approved' else 'rejected'
              end::public.moderation_status;

  select * into v_item from public.moderation_queue m
  where m.id = admin_moderate.queue_id for update;
  if v_item.id is null or v_item.status <> 'pending' then
    raise exception using errcode = 'P0001', message = 'not_pending',
      detail = 'Someone else has already decided this.';
  elsif v_item.user_id = v_staff then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Someone else has to review your own content.';
  elsif v_status = 'rejected' and v_reason is null then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, so the member can fix it.';
  end if;

  if v_item.item_type = 'photo' then
    update public.photos set moderation = v_status,
      rejection_reason = case when v_status = 'rejected' then v_reason end
    where id = v_item.item_id;
  elsif v_item.item_type = 'prompt' then
    update public.profile_prompts set moderation = v_status,
      rejection_reason = case when v_status = 'rejected' then v_reason end
    where id = v_item.item_id;
  end if;

  update public.moderation_queue
  set status = v_status, decided_by = v_staff, decided_at = now()
  where id = v_item.id;
  if v_status = 'rejected' and v_item.item_type in ('photo', 'prompt') then
    perform public.enqueue_notification(v_item.user_id, v_item.item_type || '_rejected',
      '{}'::jsonb, 'push');
  end if;
  perform public.audit('staff', 'moderation_' || admin_moderate.decision, v_item.item_type,
    v_item.item_id::text, jsonb_build_object('queue_id', v_item.id, 'reason', v_reason));
end $$;
grant execute on function public.admin_moderate(uuid, text, text) to authenticated;

---------------------------------------------------------------------------
-- Pause, devices, opening a city
---------------------------------------------------------------------------
create function public.set_pause(paused boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_member();
  v_p public.profiles;
  v_state public.onboarding_state;
begin
  select * into v_p from public.profiles where id = v_uid for update;
  v_state := v_p.onboarding_state;

  if set_pause.paused and v_state in ('approved', 'active') then
    v_state := 'paused';
    update public.profiles set onboarding_state = v_state, paused_at = now() where id = v_uid;
  elsif not set_pause.paused and v_state = 'paused' then
    select case when c.weekly_matching_open then 'active' else 'approved' end::public.onboarding_state
    into v_state from public.cities c where c.code = v_p.city_code;
    update public.profiles
    set onboarding_state = v_state, paused_at = null, ignored_weeks = 0 where id = v_uid;
  end if;
  return jsonb_build_object('state', v_state);
end $$;
grant execute on function public.set_pause(boolean) to authenticated;

create function public.register_device(fcm_token text, platform text, app_version text default null)
returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare v_uid uuid := public.require_member();
begin
  if coalesce(char_length(register_device.fcm_token), 0) not between 20 and 4096
     or coalesce(register_device.platform, '') not in ('ios', 'android') then
    raise exception using errcode = 'P0001', message = 'invalid_device',
      detail = 'This device couldn''t be registered.';
  end if;

  -- A token belongs to the phone, so it follows whoever is signed in on it.
  insert into public.devices (user_id, fcm_token, platform, app_version)
  values (v_uid, register_device.fcm_token, register_device.platform,
          left(register_device.app_version, 40))
  on conflict (fcm_token) do update set user_id = excluded.user_id,
    platform = excluded.platform, app_version = excluded.app_version, last_seen_at = now();

  delete from public.devices where id in (
    select id from public.devices where user_id = v_uid
    order by last_seen_at desc offset 10);
end $$;
grant execute on function public.register_device(text, text, text) to authenticated;

create function public.activate_approved() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.weekly_matching_open and not old.weekly_matching_open then
    update public.profiles set onboarding_state = 'active'
    where city_code = new.code and onboarding_state = 'approved' and paused_at is null;
  end if;
  return new;
end $$;
create trigger cities_activate_approved after update of weekly_matching_open on public.cities
  for each row execute function public.activate_approved();

---------------------------------------------------------------------------
-- Verification (called by Edge Functions with the service role)
---------------------------------------------------------------------------
create function public.start_verification(p_user_id uuid, p_provider text, p_provider_ref text)
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_state public.onboarding_state;
  v_recent int;
  v_id uuid;
begin
  select onboarding_state into v_state from public.profiles where id = p_user_id for update;
  if v_state is null or v_state in ('banned', 'deleted') then
    raise exception using errcode = 'P0001', message = 'account_closed',
      detail = 'This account is closed.';
  elsif v_state <> 'phone_verified' then
    raise exception using errcode = 'P0001', message = 'already_verified',
      detail = 'You''re already verified.';
  elsif not public.has_core_consent(p_user_id) then
    raise exception using errcode = 'P0001', message = 'consent_required',
      detail = 'Please read and accept the privacy notice first.';
  elsif not public.is_admitted(p_user_id) then
    raise exception using errcode = 'P0001', message = 'not_admitted',
      detail = 'You''re on the list. We''ll text you when it''s your turn.';
  end if;

  select count(*) into v_recent from public.verifications
  where user_id = p_user_id and created_at > now() - interval '1 day';
  if v_recent >= 3 then
    raise exception using errcode = 'P0001', message = 'too_many_attempts',
      detail = 'That''s 3 tries today. Try again tomorrow.';
  end if;

  insert into public.verifications (user_id, provider, provider_ref, attempts)
  values (p_user_id, p_provider, p_provider_ref, v_recent + 1)
  returning id into v_id;
  return v_id;
end $$;
grant execute on function public.start_verification(uuid, text, text) to service_role;

-- Applies a provider result once. Under-age applicants are reported back so the
-- caller can erase the account.
create function public.apply_verification_result(
  p_provider_ref text,
  p_passed boolean,
  p_liveness boolean,
  p_face_score numeric default null,
  p_name_match boolean default null,
  p_dob date default null,
  p_doc_last4 text default null,
  p_legal_name text default null,
  p_gender text default null,
  p_failure_reason text default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_v public.verifications;
  v_p public.profiles;
  v_passed boolean;
begin
  select * into v_v from public.verifications where provider_ref = p_provider_ref for update;
  if v_v.id is null then
    return jsonb_build_object('outcome', 'unknown');
  elsif v_v.failure_reason = 'underage' then
    return jsonb_build_object('outcome', 'underage', 'user_id', v_v.user_id);
  elsif v_v.status <> 'pending' then
    return jsonb_build_object('outcome', 'duplicate', 'user_id', v_v.user_id,
                              'verification_id', v_v.id);
  end if;

  select * into v_p from public.profiles where id = v_v.user_id for update;
  v_passed := coalesce(p_passed and p_liveness, false) and p_dob is not null;

  -- Compare dates, not age() intervals: Postgres treats "20 years 11 months 30
  -- days" as equal to 21 years. "Today" is the day in India.
  if v_passed
     and p_dob > ((now() at time zone 'Asia/Kolkata')::date
                  - make_interval(years => (public.cfg('min_join_age') #>> '{}')::int))::date then
    update public.verifications
    set status = 'failed', failure_reason = 'underage', completed_at = now()
    where id = v_v.id;
    return jsonb_build_object('outcome', 'underage', 'user_id', v_v.user_id);
  end if;

  update public.verifications set
    status = case when v_passed then 'passed' else 'failed' end::public.verification_status,
    liveness_passed = p_liveness,
    face_match_score = p_face_score,
    name_match = p_name_match,
    dob = case when v_passed then p_dob end,
    failure_reason = case when not v_passed
                          then coalesce(left(p_failure_reason, 60), 'failed') end,
    completed_at = now()
  where id = v_v.id;

  if v_passed then
    if v_p.onboarding_state = 'phone_verified' then
      update public.profiles set birth_date = p_dob, onboarding_state = 'id_verified'
      where id = v_v.user_id;
      perform public.enqueue_notification(v_v.user_id, 'verified', '{}'::jsonb, 'push');
    end if;
    update public.private_details
    set legal_name = left(p_legal_name, 120), doc_last4 = right(p_doc_last4, 4)
    where user_id = v_v.user_id;
    if p_name_match = false then
      perform public.queue_for_review('profile', v_v.user_id, v_v.user_id, 'name_mismatch');
    end if;
    if p_gender is not null and v_p.gender is not null
       and lower(p_gender) <> v_p.gender::text then
      perform public.queue_for_review('profile', v_v.user_id, v_v.user_id, 'gender_mismatch');
    end if;
  else
    if (select count(*) from public.verifications
        where user_id = v_v.user_id and failure_reason = 'face_mismatch') >= 3 then
      perform public.queue_for_review('profile', v_v.user_id, v_v.user_id,
                                      'verification_manual_review');
    end if;
    perform public.enqueue_notification(v_v.user_id, 'verification_failed', '{}'::jsonb, 'push');
  end if;

  return jsonb_build_object('outcome', case when v_passed then 'passed' else 'failed' end,
                            'user_id', v_v.user_id, 'verification_id', v_v.id);
end $$;
grant execute on function public.apply_verification_result(
  text, boolean, boolean, numeric, boolean, date, text, text, text, text) to service_role;

-- Keeps only a hashed phone number, for 90 days, so the refusal holds. The
-- caller then deletes the auth user, which removes everything else.
create function public.record_underage(p_user_id uuid, p_phone_hash text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.blocked_phones (phone_hash, reason, expires_at)
  values (p_phone_hash, 'underage', now() + interval '90 days')
  on conflict (phone_hash) do update set reason = excluded.reason,
    expires_at = excluded.expires_at;
  delete from public.waitlist w using public.private_details d
  where d.user_id = p_user_id and w.phone_e164 = d.phone_e164;
  perform public.audit('system', 'underage_refused', 'profile', p_user_id::text, '{}'::jsonb);
end $$;
grant execute on function public.record_underage(uuid, text) to service_role;

-- Selfies are kept for 30 days after a pass, to check new photos against.
create function public.selfies_due_for_deletion(p_limit int default 100)
returns table (verification_id uuid, user_id uuid)
language sql stable security definer set search_path = '' as $$
  select v.id, v.user_id from public.verifications v
  where v.selfie_deleted_at is null and v.completed_at < now() - interval '30 days'
  order by v.completed_at limit p_limit;
$$;
grant execute on function public.selfies_due_for_deletion(int) to service_role;

create function public.mark_selfies_deleted(p_ids uuid[]) returns void
language sql security definer set search_path = '' as $$
  update public.verifications set selfie_deleted_at = now() where id = any (p_ids);
$$;
grant execute on function public.mark_selfies_deleted(uuid[]) to service_role;

-- Uploads that never became a profile photo, or were replaced or removed. They
-- may still carry location data, so they go after a day.
create function public.orphan_photo_uploads(p_limit int default 500)
returns setof text
language sql stable security definer set search_path = '' as $$
  select o.name from storage.objects o
  where o.bucket_id = 'photos' and o.created_at < now() - interval '1 day'
    and not exists (select 1 from public.photos p where p.storage_path = o.name)
  order by o.created_at limit p_limit;
$$;
grant execute on function public.orphan_photo_uploads(int) to service_role;

---------------------------------------------------------------------------
-- Written answers: embeddings, and calling Edge Functions on a schedule
---------------------------------------------------------------------------
create function public.pending_embeddings(p_limit int default 50)
returns table (user_id uuid, question_id text, written text, updated_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select a.user_id, a.question_id, a.written, a.updated_at
  from public.interview_answers a
  where a.written is not null and a.embedded_at is null
  order by a.updated_at limit p_limit;
$$;
grant execute on function public.pending_embeddings(int) to service_role;

-- Ignored if the answer changed while it was being embedded.
create function public.save_embedding(
  p_user_id uuid, p_question_id text, p_updated_at timestamptz, p_embedding text
) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  update public.interview_answers
  set embedding = p_embedding::extensions.vector, embedded_at = now()
  where user_id = p_user_id and question_id = p_question_id and updated_at = p_updated_at;
  return found;
end $$;
grant execute on function public.save_embedding(uuid, text, timestamptz, text) to service_role;

-- Needs two Vault secrets, 'project_url' and 'cron_secret'. Without them the
-- scheduled jobs do nothing (see docs/runbooks/environments.md).
create function public.invoke_edge_function(p_name text, p_body jsonb default '{}')
returns bigint
language plpgsql security definer set search_path = '' as $$
declare
  v_url text;
  v_secret text;
begin
  select decrypted_secret into v_url from vault.decrypted_secrets where name = 'project_url';
  select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'cron_secret';
  if v_url is null or v_secret is null then
    return null;
  end if;
  return net.http_post(
    url := v_url || '/functions/v1/' || p_name,
    headers := jsonb_build_object('content-type', 'application/json', 'x-cron-secret', v_secret),
    body := p_body,
    timeout_milliseconds := 30000);
end $$;

select cron.schedule('embed-answers', '* * * * *', $$
  select public.invoke_edge_function('embed-answers')
  where exists (select 1 from public.interview_answers
                where written is not null and embedded_at is null)
$$);
select cron.schedule('purge-files', '17 21 * * *', $$
  select public.invoke_edge_function('purge-files')
$$);
