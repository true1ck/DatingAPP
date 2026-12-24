-- One stray tap on the waitlist set a member's gender for good, and no screen,
-- member's or staff's, could change it. It can now be put right until the
-- profile has first been sent for review, which is when others start to rely
-- on it. After that it stays, as before.

-- As before (0016), but for a gender that may still be corrected.
create or replace function public.profiles_guard() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.area_id is not null
     and (new.area_id is distinct from old.area_id or new.city_code is distinct from old.city_code)
     and not exists (select 1 from public.areas a
                     where a.id = new.area_id and a.city_code = new.city_code) then
    raise exception using errcode = 'P0001', message = 'area_not_in_city',
      detail = 'Choose an area in your city.';
  end if;

  -- Shape rules hold for every writer: everything that reads these relies on them.
  if new.languages is distinct from old.languages then
    if coalesce(array_ndims(new.languages), 1) > 1
       or exists (select 1 from unnest(new.languages) l where l is null or btrim(l) = '') then
      raise exception using errcode = '23514', message = 'invalid_languages',
        detail = 'List each language by name.';
    elsif cardinality(new.languages) > 10 then
      raise exception using errcode = 'P0001', message = 'too_many_languages',
        detail = 'List up to 10 languages.';
    elsif exists (select 1 from unnest(new.languages) l where char_length(l) > 30) then
      raise exception using errcode = '23514', message = 'invalid_languages',
        detail = 'Keep each language under 30 characters.';
    end if;
  end if;
  if new.interested_in is distinct from old.interested_in
     and (coalesce(array_ndims(new.interested_in), 1) > 1
          or exists (select 1 from unnest(new.interested_in) g where g is null)) then
    raise exception using errcode = '23514', message = 'invalid_interested_in',
      detail = 'Choose who you would like to meet.';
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
       or new.is_test is distinct from old.is_test
       or new.suspended_at is distinct from old.suspended_at
       or new.suspend_reason is distinct from old.suspend_reason
       or new.suspended_by is distinct from old.suspended_by
       -- Gender drives pricing and the ratio cap: corrected only until the
       -- profile is first sent for review, and never taken back to nothing.
       -- City drives the pool, and is set once.
       or (old.gender is not null and new.gender is distinct from old.gender
           and (new.gender is null or old.profile_submitted_at is not null
                or old.onboarding_state
                   not in ('new', 'phone_verified', 'id_verified', 'interview_done')))
       or (old.city_code is not null and new.city_code is distinct from old.city_code) then
      raise exception using errcode = '42501', message = 'protected_field';
    end if;
    -- Staff approved a person under this name.
    if old.is_reviewed and new.first_name is distinct from old.first_name then
      raise exception using errcode = 'P0001', message = 'name_locked',
        detail = 'Your name can''t be changed after approval. Contact support.';
    end if;
  end if;
  return new;
end $$;

-- What was taken from the old answer follows a correction: the place on the
-- waitlist, and a flag that it didn't match the ID. The change is on record.
create function public.profiles_gender_corrected() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is distinct from new.id then
    return null;
  end if;
  update public.waitlist w set gender = new.gender
  from public.private_details d
  where d.user_id = new.id and w.phone_e164 = d.phone_e164;
  update public.moderation_queue m set status = 'approved', decided_at = now()
  where m.user_id = new.id and m.reason = 'gender_mismatch' and m.status = 'pending'
    and exists (
      select 1 from (
        select v.doc_gender from public.verifications v
        where v.user_id = new.id and v.status = 'passed'
        order by v.created_at desc limit 1) latest
      where latest.doc_gender = new.gender::text);
  perform public.audit('member', 'gender_corrected', 'profile', new.id::text,
    jsonb_build_object('from', old.gender, 'to', new.gender));
  return null;
end $$;
create trigger profiles_gender_corrected after update of gender on public.profiles
  for each row when (old.gender is not null and new.gender is distinct from old.gender)
  execute function public.profiles_gender_corrected();
