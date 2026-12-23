-- WP0, foundations: test members walled off from real ones, staff suspension,
-- operational alerts, public config, cron that catches up, and a database role
-- for the matching engine.

---------------------------------------------------------------------------
-- Stage. supabase/functions/_shared/stage.ts follows the same rule: a database
-- that doesn't say it is local or ci is production.
---------------------------------------------------------------------------
create function public.is_production() returns boolean
language sql stable set search_path = '' as $$
  select coalesce(current_setting('mila.env', true), '') not in ('local', 'ci');
$$;

---------------------------------------------------------------------------
-- Members: test accounts and staff suspension
---------------------------------------------------------------------------
-- +91 00... is never issued in India, so only seeding scripts can use it.
create function public.is_test_phone(p_phone text) returns boolean
language sql immutable set search_path = '' as $$
  select coalesce('+' || ltrim(p_phone, '+') like '+9100%', false);
$$;

alter table public.profiles
  add column is_test boolean not null default false,
  -- Set and cleared by staff only; pausing is the member's own switch.
  add column suspended_at timestamptz,
  add column suspend_reason text check (char_length(suspend_reason) <= 500),
  add column suspended_by uuid references auth.users(id) on delete set null;

update public.profiles p set is_test = true
from public.private_details d
where d.user_id = p.id and public.is_test_phone(d.phone_e164);

create or replace function public.handle_phone_confirmed() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(new.phone, '') = '' or new.phone_confirmed_at is null then
    return new;  -- email-only users (partners, staff) get no member profile
  end if;

  insert into public.profiles as p (id, onboarding_state, is_test)
  values (new.id, 'phone_verified', public.is_test_phone(new.phone))
  on conflict (id) do update set onboarding_state = 'phone_verified', is_test = excluded.is_test
    where p.onboarding_state = 'new';

  insert into public.private_details (user_id, phone_e164)
  values (new.id, '+' || ltrim(new.phone, '+'))
  on conflict (user_id) do update set phone_e164 = excluded.phone_e164;
  return new;
end $$;

-- Members could read their own hidden scores, which invites gaming them.
revoke select on public.profiles from authenticated;
grant select (id, first_name, gender, interested_in, birth_date, city_code, area_id, intent,
  job_title, company, education, height_cm, languages, religion, diet, smoking, drinking,
  has_children, wants_children, onboarding_state, private_photos, paused_at, last_active_at,
  invites_left, review_note, profile_submitted_at, deleted_at, created_at, updated_at)
  on public.profiles to authenticated;

---------------------------------------------------------------------------
-- Profile rules
---------------------------------------------------------------------------
-- Lists written before the shape rules below: the engine can't read a null or
-- nested entry, and one such row stopped the whole city's run.
update public.profiles p set languages = array(
  select left(btrim(l), 30) from unnest(p.languages) with ordinality as u(l, n)
  where btrim(coalesce(l, '')) <> '' order by n limit 10)
where coalesce(array_ndims(p.languages), 1) > 1 or cardinality(p.languages) > 10
   or exists (select 1 from unnest(p.languages) l
              where l is null or btrim(l) = '' or char_length(l) > 30);

update public.profiles p set interested_in = array(
  select distinct g from unnest(p.interested_in) g where g is not null order by g)
where coalesce(array_ndims(p.interested_in), 1) > 1
   or exists (select 1 from unnest(p.interested_in) g where g is null);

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
       -- Set once: gender drives pricing and the ratio cap, city drives the pool.
       or (old.gender is not null and new.gender is distinct from old.gender)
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

-- Degrees ("B.Com") and year ranges ("2015-2019") look like links and phone
-- numbers to has_contact_details, and are ordinary things to put in a profile.
create function public.scrub_profile_text(p_text text) returns text
language sql immutable set search_path = '' as $$
  select regexp_replace(
    regexp_replace(coalesce(p_text, ''), '\m([bm])\.(com)\M', '\1 \2', 'gi'),
    '\m(19|20)\d\d\s*[-–]\s*(19|20)\d\d\M', '', 'g');
$$;

-- Free text that other members see. It applies to members editing themselves,
-- whatever the path. A separate, security definer trigger, so that clients need
-- no execute grant on the helpers.
create function public.profiles_content_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is distinct from new.id then
    return new;
  end if;
  if (new.first_name is distinct from old.first_name
        and public.has_contact_details(new.first_name))
     or (new.job_title is distinct from old.job_title
        and public.has_contact_details(public.scrub_profile_text(new.job_title)))
     or (new.company is distinct from old.company
        -- Working at one of these is not handing out a handle.
        and coalesce(new.company, '')
              !~* '^\s*(linkedin|instagram|snapchat|whatsapp|telegram)(\s+india)?\s*$'
        and public.has_contact_details(public.scrub_profile_text(new.company)))
     or (new.education is distinct from old.education
        and public.has_contact_details(public.scrub_profile_text(new.education)))
     or (new.religion is distinct from old.religion
        and public.has_contact_details(new.religion))
     or (new.languages is distinct from old.languages
        and public.has_contact_details(array_to_string(new.languages, ' '))) then
    raise exception using errcode = 'P0001', message = 'contains_contact_details',
      detail = 'Leave out phone numbers, handles and links.';
  end if;
  return new;
end $$;
create trigger profiles_content_guard
  before update of first_name, job_title, company, education, religion, languages
  on public.profiles for each row execute function public.profiles_content_guard();

-- After approval staff see edits; during review they are told the profile moved.
create or replace function public.queue_profile_edit() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is distinct from new.id then
    return new;
  end if;
  if new.is_reviewed then
    if (new.first_name, new.job_title, new.company, new.education)
         is distinct from (old.first_name, old.job_title, old.company, old.education) then
      perform public.queue_for_review('profile', new.id, new.id, 'profile_text_edited');
    end if;
  elsif old.onboarding_state = 'profile_submitted'
      and (new.first_name, new.job_title, new.company, new.education, new.religion, new.languages)
          is distinct from
          (old.first_name, old.job_title, old.company, old.education, old.religion, old.languages)
  then
    perform public.queue_for_review('profile', new.id, new.id, 'edited_during_review');
  end if;
  return new;
end $$;

---------------------------------------------------------------------------
-- Two worlds: test members, cafés and events never meet real ones.
---------------------------------------------------------------------------
alter table public.venues add column is_test boolean not null default false;
alter table public.events add column is_test boolean not null default false;

-- For row policies: members have no grant on profiles.is_test.
create function public.caller_is_test() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select p.is_test from public.profiles p where p.id = auth.uid()), false);
$$;
grant execute on function public.caller_is_test() to authenticated;

drop policy venues_read on public.venues;
create policy venues_read on public.venues for select to authenticated
  using (is_active and is_test = (select public.caller_is_test()));

drop policy events_members_read on public.events;
create policy events_members_read on public.events for select to authenticated using (
  approved_at is not null
  and is_test = (select public.caller_is_test())
  and city_code = (select p.city_code from public.profiles p where p.id = (select auth.uid())));

-- Triggers rather than checks in each function, so no caller can forget.
create function public.introductions_same_world() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if (select count(distinct p.is_test) from public.profiles p
      where p.id in (new.a_id, new.b_id)) > 1 then
    raise exception using errcode = 'P0001', message = 'mixed_world',
      detail = 'Test members can only meet test members.';
  end if;
  return new;
end $$;
create trigger introductions_same_world before insert or update of a_id, b_id
  on public.introductions for each row execute function public.introductions_same_world();

create function public.event_rsvps_same_world() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.events e, public.profiles p
             where e.id = new.event_id and p.id = new.user_id and e.is_test <> p.is_test) then
    raise exception using errcode = 'P0001', message = 'mixed_world',
      detail = 'Test members can only join test events.';
  end if;
  return new;
end $$;
create trigger event_rsvps_same_world before insert or update of event_id, user_id
  on public.event_rsvps for each row execute function public.event_rsvps_same_world();

create function public.dates_same_world() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (
    select 1
    from public.introductions i
    join public.profiles p on p.id = i.a_id
    join public.venue_slots s on s.id = any (new.offered_slot_ids || new.slot_id)
    join public.venues v on v.id = s.venue_id
    where i.id = new.intro_id and v.is_test <> p.is_test) then
    raise exception using errcode = 'P0001', message = 'mixed_world',
      detail = 'Test dates only use test cafés.';
  end if;
  return new;
end $$;
create trigger dates_same_world before insert or update of intro_id, slot_id, offered_slot_ids
  on public.dates for each row execute function public.dates_same_world();

---------------------------------------------------------------------------
-- Matching changes
---------------------------------------------------------------------------
create or replace function public.member_is_safe(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.profiles p
    where p.id = p_user_id
      and p.onboarding_state in ('approved', 'active')
      and p.paused_at is null
      and p.suspended_at is null
      and not exists (
        select 1 from public.reports r
        where r.reported_id = p.id and r.status in ('open', 'in_review')
          and r.priority in ('p0', 'p1'))
      and (select count(*) from public.reports r
           where r.reported_id = p.id and r.status in ('open', 'in_review')) < 2);
$$;

-- A run only releases its own world's unsent pairs, so trying the engine on test
-- members late on a drop day cannot cancel real introductions.
drop function public.cancel_stale_intros(text, date);
create function public.cancel_stale_intros(
  p_city text, p_week_start date, p_test boolean default false
) returns int
language sql security definer set search_path = '' as $$
  with gone as (
    update public.introductions i set status = 'cancelled'
    from public.profiles a
    where a.id = i.a_id and a.is_test = p_test
      and i.city_code = p_city and public.intro_is_stale(i, p_week_start)
    returning 1)
  select count(*)::int from gone;
$$;
grant execute on function public.cancel_stale_intros(text, date, boolean) to service_role;

-- When an introduction was closed, to tell "didn't answer" from "never had time to".
alter table public.introductions add column closed_at timestamptz;

create function public.introductions_stamp_closed() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.status = 'closed' and new.closed_at is null then
    new.closed_at := now();
  end if;
  return new;
end $$;
create trigger introductions_closed_at before insert or update of status
  on public.introductions for each row execute function public.introductions_stamp_closed();

-- Only an introduction that ran out, or stayed open to them for a day, counts
-- against someone who didn't answer it. If the other person passed first, they
-- are neither rewarded nor penalised.
create or replace function public.settle_run(p_run_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_limit int := (public.cfg('pause_after_ignored_weeks') #>> '{}')::int;
  v_run public.match_runs;
  v_runs uuid[];
  v_member record;
  v_ignored int;
begin
  -- A week is judged once, across the weekly run and any re-run of it.
  select * into v_run from public.match_runs r where r.id = p_run_id;
  select array_agg(r.id) into v_runs from public.match_runs r
  where r.city_code = v_run.city_code and r.week_start = v_run.week_start
    and r.kind in ('weekly', 'manual') and r.status = 'sent' and r.settled_at is null;
  if v_runs is null then
    return;
  end if;
  -- Off until members can answer: otherwise everyone "ignores".
  if not coalesce((public.cfg('count_ignored_intros') #>> '{}')::boolean, false) then
    update public.match_runs set settled_at = now() where id = any (v_runs);
    return;
  end if;

  for v_member in
    select m.id,
      bool_or(exists (
        select 1 from public.intro_responses r
        where r.intro_id = i.id and r.user_id = m.id)) as answered,
      coalesce(bool_or(i.status = 'expired'
        or (i.status = 'closed' and i.closed_at >= i.sent_at + interval '24 hours')), false)
        as had_chance
    from public.introductions i,
         lateral (values (i.a_id), (i.b_id)) as m(id)
    where i.run_id = any (v_runs) and i.sent_at is not null
    group by m.id
  loop
    if v_member.answered then
      update public.profiles
      set reliability = least(1.0, reliability + 0.05), ignored_weeks = 0
      where id = v_member.id;
    elsif v_member.had_chance then
      update public.profiles
      set reliability = greatest(0.5, reliability - 0.1), ignored_weeks = ignored_weeks + 1
      where id = v_member.id
      returning ignored_weeks into v_ignored;

      if v_ignored >= v_limit then
        update public.profiles set onboarding_state = 'paused', paused_at = now()
        where id = v_member.id and onboarding_state in ('approved', 'active');
        if found then
          perform public.enqueue_notification(v_member.id, 'paused_for_inactivity',
            '{}'::jsonb, 'push');
        end if;
      end if;
    end if;
  end loop;
  update public.match_runs set settled_at = now() where id = any (v_runs);
end $$;

create or replace function public.set_pause(paused boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_member();
  v_p public.profiles;
  v_state public.onboarding_state;
begin
  select * into v_p from public.profiles where id = v_uid for update;
  v_state := v_p.onboarding_state;

  if not set_pause.paused and v_p.suspended_at is not null then
    raise exception using errcode = 'P0001', message = 'suspended',
      detail = 'Your account is on hold. Contact support.';
  end if;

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

-- The counts members are shown about their musts, within their own world.
create or replace function public.excluded_shares(p_user_id uuid) returns jsonb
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
      and p.is_test = me.is_test
      and p.suspended_at is null
      and p.city_code = me.city_code
      and p.onboarding_state in ('approved', 'active', 'paused')
      and p.gender = any (me.interested_in)
      and me.gender = any (p.interested_in)
  ),
  size as (select count(*)::int as n from pool),
  musts as (
    select attribute, value from public.preferences
    where user_id = p_user_id and importance = 'must'
  )
  select jsonb_build_object(
    'pool_size', (select n from size),
    'excluded_share', coalesce((
      select jsonb_object_agg(m.attribute,
        case when (select n from size) >= 20 then
          (select round(avg(case when public.meets_preference(
                     m.attribute, m.value, pool.profile, pool.minutes)
                   then 0 else 1 end), 3) from pool)
        end)
      from musts m), '{}'::jsonb),
    -- People who meet every must together.
    'matching', case when (select n from size) >= 20 then (
      select count(*)::int from pool
      where not exists (
        select 1 from musts m
        where not public.meets_preference(m.attribute, m.value, pool.profile, pool.minutes)))
      end);
$$;

---------------------------------------------------------------------------
-- Waitlist, codes, onboarding
---------------------------------------------------------------------------
-- As before, but the male share is worked out separately for each world.
create or replace function public.admit_waitlist(p_city text) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_max numeric;
  v_test boolean;
  v_men int;
  v_others int;
  v_count int := 0;
  v_row record;
begin
  perform pg_advisory_xact_lock(hashtextextended('admit_waitlist:' || p_city, 0));
  select c.max_male_share into v_max from public.cities c where c.code = p_city and c.is_open;
  if not found then
    return 0;
  end if;

  for v_row in
    update public.waitlist w set admitted_at = now()
    where w.city_code = p_city and w.admitted_at is null and w.gender is distinct from 'man'
    returning w.id, w.phone_e164, w.created_at
  loop
    v_count := v_count + 1;
    perform public.notify_admitted(v_row.phone_e164, v_row.created_at);
  end loop;

  foreach v_test in array array[false, true] loop
    select count(*) filter (where p.gender = 'man'),
           count(*) filter (where p.gender is distinct from 'man')
      into v_men, v_others
    from public.profiles p
    where p.city_code = p_city and p.deleted_at is null and p.is_test = v_test
      and p.onboarding_state in ('id_verified', 'interview_done', 'profile_submitted',
                                 'approved', 'rejected', 'active', 'paused');

    v_men := v_men + (
      select count(*) from public.waitlist w
      join public.private_details d on d.phone_e164 = w.phone_e164
      join public.profiles p on p.id = d.user_id
      where w.city_code = p_city and w.gender = 'man' and p.is_test = v_test
        and w.admitted_at > now() - interval '14 days'
        and p.onboarding_state = 'phone_verified');

    for v_row in
      select w.id, w.phone_e164, w.created_at from public.waitlist w
      where w.city_code = p_city and w.gender = 'man' and w.admitted_at is null
        and public.is_test_phone(w.phone_e164) = v_test
      order by w.created_at, w.id
    loop
      exit when (v_men + 1)::numeric / (v_others + v_men + 1) > v_max;
      update public.waitlist w set admitted_at = now() where w.id = v_row.id;
      v_men := v_men + 1;
      v_count := v_count + 1;
      perform public.notify_admitted(v_row.phone_e164, v_row.created_at);
    end loop;
  end loop;
  return v_count;
end $$;

create function public.waitlist_band(p_entry public.waitlist) returns text
language sql stable security definer set search_path = '' as $$
  select case
    when p_entry.admitted_at is not null then 'soon'
    when not exists (select 1 from public.cities c
                     where c.code = p_entry.city_code and c.is_open) then 'later'
    when (select count(*) from public.waitlist w
          where w.city_code = p_entry.city_code and w.gender = 'man' and w.admitted_at is null
            and public.is_test_phone(w.phone_e164) = public.is_test_phone(p_entry.phone_e164)
            and (w.created_at, w.id) < (p_entry.created_at, p_entry.id)) < 25 then 'weeks'
    else 'later' end;
$$;

create or replace function public.join_waitlist(city_code text, gender public.gender)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_consented_member();
  v_city text := join_waitlist.city_code;
  v_gender public.gender;
  v_phone text;
  v_entry public.waitlist;
begin
  if join_waitlist.gender is null then
    raise exception using errcode = 'P0001', message = 'gender_required',
      detail = 'Tell us your gender so we can give you an honest wait estimate.';
  end if;
  if not exists (select 1 from public.cities c where c.code = v_city) then
    raise exception using errcode = 'P0001', message = 'unknown_city',
      detail = 'Choose one of the listed cities.';
  end if;

  -- A gender already on the profile wins over the one sent now.
  select coalesce(p.gender, join_waitlist.gender) into v_gender
  from public.profiles p where p.id = v_uid;
  select d.phone_e164 into v_phone from public.private_details d where d.user_id = v_uid;

  insert into public.waitlist (phone_e164, city_code, gender, source)
  values (v_phone, v_city, v_gender, 'organic')
  on conflict (phone_e164) do nothing
  returning * into v_entry;
  if v_entry.id is null then
    raise exception using errcode = 'P0001', message = 'already_listed',
      detail = 'You''re already on the waitlist.';
  end if;

  update public.profiles p
  set city_code = coalesce(p.city_code, v_city), gender = coalesce(p.gender, v_gender)
  where p.id = v_uid;

  perform public.admit_waitlist(v_city);
  select * into v_entry from public.waitlist w where w.id = v_entry.id;
  return jsonb_build_object('admitted', v_entry.admitted_at is not null,
    'position_band', public.waitlist_band(v_entry));
end $$;

-- So the join screen can show the member's place again after a restart.
create function public.get_waitlist() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_member();
  v_entry public.waitlist;
begin
  select w.* into v_entry from public.waitlist w
  join public.private_details d on d.phone_e164 = w.phone_e164
  where d.user_id = v_uid;
  if v_entry.id is null then
    return null;
  end if;
  return jsonb_build_object('city_code', v_entry.city_code, 'gender', v_entry.gender,
    'position_band', public.waitlist_band(v_entry), 'joined_at', v_entry.created_at,
    'admitted', v_entry.admitted_at is not null);
end $$;
grant execute on function public.get_waitlist() to authenticated;

-- As before, plus event_id so an event code can open that event.
create or replace function public.check_code(code text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_code text := public.normalize_code(check_code.code);
  v_invite public.invites;
  v_pc public.partner_codes;
  v_kind text;
  v_city text;
  v_partner_active boolean;
begin
  select * into v_invite from public.invites i where i.code = v_code;
  if found then
    if v_invite.redeemed_at is not null then
      raise exception using errcode = 'P0001', message = 'code_used',
        detail = 'This invite has already been used.';
    end if;
    if v_invite.expires_at < now() then
      raise exception using errcode = 'P0001', message = 'code_expired',
        detail = 'This invite has expired. Ask for a new one.';
    end if;
    select p.city_code into v_city from public.profiles p
    where p.id = v_invite.inviter_id and p.onboarding_state not in ('banned', 'deleted');
    v_kind := 'invite';
  else
    select * into v_pc from public.partner_codes c where c.code = v_code;
    if found then
      select pt.city_code, pt.is_active into v_city, v_partner_active
      from public.partners pt where pt.id = v_pc.partner_id;
      if not (v_pc.is_active and v_partner_active) then
        raise exception using errcode = 'P0001', message = 'code_expired',
          detail = 'This code is no longer active.';
      end if;
      if v_pc.max_uses is not null and v_pc.uses >= v_pc.max_uses then
        raise exception using errcode = 'P0001', message = 'code_used',
          detail = 'This code has reached its limit.';
      end if;
      v_kind := case when v_pc.event_id is null then 'partner' else 'event' end;
    end if;
  end if;

  if v_city is null then
    raise exception using errcode = 'P0001', message = 'code_invalid',
      detail = 'We don''t recognise that code.';
  end if;
  if not exists (select 1 from public.cities c where c.code = v_city and c.is_open) then
    raise exception using errcode = 'P0001', message = 'city_closed',
      detail = 'We haven''t opened in that city yet. Join the waitlist.';
  end if;
  return jsonb_build_object('kind', v_kind, 'city_code', v_city, 'event_id', v_pc.event_id);
end $$;

-- As before, plus the basics step: a verified member gives name, gender, who
-- they want to meet, city, area and intent before the interview.
create or replace function public.get_onboarding() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_state public.onboarding_state;
  v_route text;
  v_missing text[] := array[]::text[];
  v_step int;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_signed_in', detail = 'Sign in again.';
  end if;
  select p.onboarding_state into v_state from public.profiles p where p.id = v_uid;
  if v_state is null then
    return jsonb_build_object('state', 'new', 'next_route', '/auth/phone', 'missing', '[]'::jsonb);
  end if;

  update public.profiles p set last_active_at = now()
  where p.id = v_uid and p.last_active_at < now() - interval '1 hour';

  if v_state = 'banned' then
    v_route := '/blocked';
  elsif v_state = 'deleted' then
    v_route := '/welcome';
  elsif not public.has_core_consent(v_uid) then
    v_route := '/consent';
    v_missing := array['consent'];
  elsif v_state in ('new', 'phone_verified') then
    if public.is_admitted(v_uid) then
      v_route := '/onboarding/verify';
      v_missing := array['verification'];
    else
      v_route := '/join';
      v_missing := array['invite_or_waitlist'];
    end if;
  elsif v_state = 'id_verified' and exists (
      select 1 from public.profiles p
      where p.id = v_uid and (p.first_name = '' or p.gender is null
        or cardinality(p.interested_in) = 0 or p.city_code is null or p.area_id is null
        or p.intent is null)) then
    v_route := '/onboarding/basics';
    v_missing := array['basics'];
  elsif v_state = 'id_verified' then
    -- First unanswered quick-tap step, then written answers, then preferences.
    select s.step into v_step from (
      select q.id, row_number() over (order by q.sort, q.id) as step
      from public.interview_questions q where q.is_active and q.kind <> 'written') s
    where not exists (select 1 from public.interview_answers a
                      where a.user_id = v_uid and a.question_id = s.id)
    order by s.step limit 1;
    if v_step is not null then
      v_route := '/onboarding/interview/' || v_step;
      v_missing := array['interview'];
    else
      select s.step into v_step from (
        select q.id, row_number() over (order by q.sort, q.id) as step
        from public.interview_questions q where q.is_active and q.kind = 'written') s
      where not exists (select 1 from public.interview_answers a
                        where a.user_id = v_uid and a.question_id = s.id)
      order by s.step limit 1;
      if v_step is not null then
        v_route := '/onboarding/written/' || v_step;
        v_missing := array['written_answers'];
      else
        v_route := '/onboarding/preferences';
        v_missing := array['preferences'];
      end if;
    end if;
  elsif v_state = 'interview_done' then
    v_route := '/onboarding/profile';
    v_missing := array['profile'];
  elsif v_state in ('profile_submitted', 'rejected') then
    v_route := '/onboarding/review';
  else
    v_route := '/intros';
  end if;

  return jsonb_build_object('state', v_state, 'next_route', v_route,
    'missing', to_jsonb(v_missing));
end $$;

---------------------------------------------------------------------------
-- Public config. An empty string or null means "not set up yet".
---------------------------------------------------------------------------
insert into public.app_config (key, value, is_public) values
  ('site_url', '""', true),
  ('min_app_version', '{"ios": "0.0.0", "android": "0.0.0"}', true),
  ('store_url', '{"ios": null, "android": null}', true),
  ('maintenance', 'false', true),
  ('maintenance_message', 'null', true),
  ('support_email', '""', true),
  ('privacy_contact', '{"name": "", "email": ""}', true),
  ('grievance_officer', '{"name": "", "email": ""}', true),
  ('emergency_number', '"112"', true),
  ('safety_phone', 'null', true),
  ('payments_enabled', 'false', true),
  ('verification_mode', '"manual"', true),
  ('slot_hold_hours', '24', false),
  ('payment_hold_minutes', '120', false),
  ('booking_window_hours', '72', false),
  ('sms_daily_cap', '500', false),
  ('staff_mfa_required', 'false', false),
  ('chat_ai_screening', 'false', false),
  ('gst_rate_bps', '0', false),
  ('gstin', '""', false)
on conflict (key) do nothing;

create function public.get_public_config() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'maintenance', public.cfg('maintenance'),
    'maintenance_message', public.cfg('maintenance_message'),
    'min_app_version', public.cfg('min_app_version'),
    'store_url', public.cfg('store_url'),
    'min_join_age', public.cfg('min_join_age'),
    'consent_notice_version', public.cfg('consent_notice_version'),
    'drop_weekday', public.cfg('drop_weekday'),
    'drop_time', public.cfg('drop_time'),
    'intro_window_hours', public.cfg('intro_window_hours'),
    'note_max_chars', public.cfg('note_max_chars'),
    'date_pass', jsonb_build_object('enabled', public.cfg('payments_enabled'),
                                    'price_paise', public.cfg('date_pass_price_paise')),
    'verification_mode', case
      when public.cfg('verification_mode') = '"sandbox"'::jsonb and public.is_production()
        then '"manual"'::jsonb
      else public.cfg('verification_mode') end,
    'site_url', public.cfg('site_url'),
    'support_email', public.cfg('support_email'),
    'privacy_contact', public.cfg('privacy_contact'),
    'grievance_officer', public.cfg('grievance_officer'),
    'emergency_number', public.cfg('emergency_number'),
    'safety_phone', public.cfg('safety_phone'));
$$;
grant execute on function public.get_public_config() to anon, authenticated;

---------------------------------------------------------------------------
-- Invited staff and partner emails (the sign-up hook that reads it is WP7)
---------------------------------------------------------------------------
create table public.invited_emails (
  email extensions.citext primary key
    check (char_length(email::text) <= 254 and email::text ~ '^[^@\s]+@[^@\s]+$'),
  invited_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
alter table public.invited_emails enable row level security;

---------------------------------------------------------------------------
-- Operational alerts. The ops-alert function delivers them.
---------------------------------------------------------------------------
create table public.ops_alerts (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (char_length(kind) between 1 and 60),
  severity text not null check (severity in ('p0', 'warn')),
  dedupe_key text not null check (char_length(dedupe_key) between 1 and 200),
  -- Sent off the machine (webhook, SMS, email): no names or contact details.
  text text not null check (char_length(text) between 1 and 500),
  context jsonb not null default '{}',
  created_at timestamptz not null default now(),
  next_send_at timestamptz default now(),
  sent_count int not null default 0,
  acked_by uuid references auth.users(id) on delete set null,
  acked_at timestamptz,
  resolved_at timestamptz
);
create unique index ops_alerts_open_key on public.ops_alerts (dedupe_key)
  where resolved_at is null;
create index ops_alerts_due_idx on public.ops_alerts (next_send_at)
  where resolved_at is null and acked_at is null;
alter table public.ops_alerts enable row level security;
create policy ops_alerts_staff_read on public.ops_alerts for select to authenticated
  using (public.is_staff());
grant select on public.ops_alerts to authenticated;

-- Raising an alert that is already open changes nothing.
create function public.raise_alert(
  p_kind text, p_severity text, p_key text, p_text text, p_context jsonb default '{}'
) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  insert into public.ops_alerts (kind, severity, dedupe_key, text, context)
  values (p_kind, p_severity, p_key, left(p_text, 500), coalesce(p_context, '{}'::jsonb))
  on conflict (dedupe_key) where resolved_at is null do nothing
  returning id into v_id;
  if v_id is null then
    select a.id into v_id from public.ops_alerts a
    where a.dedupe_key = p_key and a.resolved_at is null;
  end if;
  return v_id;
end $$;
grant execute on function public.raise_alert(text, text, text, text, jsonb) to service_role;

create function public.resolve_alert(p_key text) returns void
language sql security definer set search_path = '' as $$
  update public.ops_alerts set resolved_at = now(), next_send_at = null
  where dedupe_key = p_key and resolved_at is null;
$$;
grant execute on function public.resolve_alert(text) to service_role;

-- Hands due alerts to the sender. The claim is a 5-minute lease, so a second
-- sender skips them and a sender that dies doesn't lose them.
create function public.claim_alerts(p_limit int default 20) returns setof public.ops_alerts
language sql security definer set search_path = '' as $$
  update public.ops_alerts a
  set next_send_at = date_trunc('minute', now()) + interval '5 minutes'
  where a.id in (
    select d.id from public.ops_alerts d
    where d.resolved_at is null and d.acked_at is null and d.next_send_at <= now()
    order by d.severity, d.next_send_at
    limit p_limit
    for update skip locked)
  returning a.*;
$$;
grant execute on function public.claim_alerts(int) to service_role;

-- P0 repeats every 5 minutes until acknowledged, 12 sends in all. A warning is
-- sent once. A send that reached nobody is retried.
create function public.record_alert_send(p_id uuid, p_delivered boolean) returns void
language sql security definer set search_path = '' as $$
  update public.ops_alerts a set
    sent_count = a.sent_count + case when p_delivered then 1 else 0 end,
    next_send_at = case
      when a.acked_at is not null or a.resolved_at is not null then null
      when not p_delivered then date_trunc('minute', now())
        + case a.severity when 'p0' then interval '1 minute' else interval '5 minutes' end
      when a.severity = 'p0' and a.sent_count + 1 < 12
        then date_trunc('minute', now()) + interval '5 minutes'
    end
  where a.id = p_id;
$$;
grant execute on function public.record_alert_send(uuid, boolean) to service_role;

create function public.admin_ack_alert(alert_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v_staff uuid := public.require_staff(null);
begin
  update public.ops_alerts a
  set acked_by = v_staff, acked_at = now(), next_send_at = null
  where a.id = admin_ack_alert.alert_id and a.acked_at is null;
  if found then
    perform public.audit('staff', 'alert_acked', 'ops_alert', alert_id::text);
  elsif not exists (select 1 from public.ops_alerts a where a.id = admin_ack_alert.alert_id) then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such alert.';
  end if;
end $$;
grant execute on function public.admin_ack_alert(uuid) to authenticated;

---------------------------------------------------------------------------
-- Staff: suspension and recent runs
---------------------------------------------------------------------------
create function public.admin_suspend(user_id uuid, reason text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_uid uuid := admin_suspend.user_id;
  v_reason text := nullif(btrim(coalesce(admin_suspend.reason, '')), '');
begin
  if v_reason is null or char_length(v_reason) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 500 characters.';
  end if;
  update public.profiles p
  set suspended_at = coalesce(p.suspended_at, now()), suspend_reason = v_reason,
      suspended_by = v_staff
  where p.id = v_uid;
  if not found then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  end if;
  perform public.audit('staff', 'member_suspended', 'profile', v_uid::text,
    jsonb_build_object('reason', v_reason));
  return jsonb_build_object('suspended', true);
end $$;
grant execute on function public.admin_suspend(uuid, text) to authenticated;

create function public.admin_unsuspend(user_id uuid, note text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_uid uuid := admin_unsuspend.user_id;
  v_note text := nullif(btrim(coalesce(admin_unsuspend.note, '')), '');
begin
  if v_uid = v_staff then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Someone else has to lift your own suspension.';
  end if;
  if v_note is null or char_length(v_note) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 500 characters.';
  end if;
  update public.profiles p
  set suspended_at = null, suspend_reason = null, suspended_by = null
  where p.id = v_uid;
  if not found then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  end if;
  perform public.audit('staff', 'member_unsuspended', 'profile', v_uid::text,
    jsonb_build_object('note', v_note));
  return jsonb_build_object('suspended', false);
end $$;
grant execute on function public.admin_unsuspend(uuid, text) to authenticated;

create function public.admin_runs(city_code text default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(item order by started_at desc)
    from (
      select r.started_at, jsonb_build_object(
        'id', r.id, 'city_code', r.city_code, 'kind', r.kind, 'week_start', r.week_start,
        'status', r.status, 'pool_size', r.pool_size, 'pairs_proposed', r.pairs_proposed,
        'approved', (select count(*) from public.introductions i where i.run_id = r.id
                     and i.status in ('approved', 'sent', 'mutual', 'closed', 'expired')),
        'held', (select count(*) from public.introductions i
                 where i.run_id = r.id and i.status = 'held'),
        'error', r.error, 'started_at', r.started_at) as item
      from public.match_runs r
      where admin_runs.city_code is null or r.city_code = admin_runs.city_code
      order by r.started_at desc
      limit 20
    ) recent), '[]'::jsonb);
end $$;
grant execute on function public.admin_runs(text) to authenticated;

---------------------------------------------------------------------------
-- Scheduled jobs. Each works from what is due, so running twice does no harm
-- and a machine that was off catches up.
---------------------------------------------------------------------------
-- Due from Wednesday 23:00 IST until unreviewed pairs are held on Thursday
-- 19:30, for each open city without a run that hasn't failed. A second call
-- while the engine is still working is harmless: the engine locks the city.
create function public.start_weekly_runs(p_now timestamptz default now()) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_local timestamp := p_now at time zone 'Asia/Kolkata';
  v_day int := extract(isodow from v_local);
  v_week date;
  v_city record;
  v_count int := 0;
begin
  if v_day = 3 and v_local::time >= time '23:00' then
    v_week := v_local::date + 1;
  elsif v_day = 4 and v_local::time < time '19:30' then
    v_week := v_local::date;
  else
    return 0;
  end if;

  for v_city in
    select c.code from public.cities c
    where c.weekly_matching_open and not exists (
      select 1 from public.match_runs r
      where r.city_code = c.code and r.kind = 'weekly' and r.week_start = v_week
        and r.status <> 'failed')
    order by c.code
  loop
    if public.invoke_edge_function('engine-trigger',
         jsonb_build_object('kind', 'weekly', 'city_code', v_city.code)) is not null then
      v_count := v_count + 1;
    end if;
  end loop;
  return v_count;
end $$;

-- Drop day: before 20:00 IST, a run that is missing or has pairs nobody has
-- looked at; after it, a drop that did not go out. Test runs are ignored.
create function public.drop_watch(p_now timestamptz default now()) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_local timestamp := p_now at time zone 'Asia/Kolkata';
  v_today date := v_local::date;
  v_late boolean := v_local::time >= time '20:00';
  v_city record;
  v_runs int;
  v_unsent int;
  v_unreviewed int;
begin
  if extract(isodow from v_local) <> 4 then
    return;
  end if;
  for v_city in
    select c.code, c.name, c.require_pair_review from public.cities c
    where c.weekly_matching_open order by c.code
  loop
    select count(*) filter (where r.status <> 'failed'),
           count(*) filter (where r.status in ('running', 'proposed', 'approved'))
      into v_runs, v_unsent
    from public.match_runs r
    where r.city_code = v_city.code and r.kind in ('weekly', 'manual') and r.week_start = v_today
      and coalesce(r.params ->> 'test', '') <> 'true';

    if v_runs = 0 then
      perform public.raise_alert('drop_run_missing', 'warn',
        format('drop_run_missing:%s:%s', v_city.code, v_today),
        format('No matching run for %s today. The drop is due at 20:00 IST.', v_city.name),
        jsonb_build_object('city_code', v_city.code, 'week_start', v_today));
    elsif v_late and v_unsent > 0 then
      perform public.raise_alert('drop_not_sent', 'warn',
        format('drop_not_sent:%s:%s', v_city.code, v_today),
        format('The %s drop has not been sent. Send it from the matching page.', v_city.name),
        jsonb_build_object('city_code', v_city.code, 'week_start', v_today));
    elsif not v_late and v_city.require_pair_review then
      select count(*) into v_unreviewed
      from public.introductions i join public.match_runs r on r.id = i.run_id
      where r.city_code = v_city.code and r.week_start = v_today and i.status = 'proposed'
        and coalesce(r.params ->> 'test', '') <> 'true';
      if v_unreviewed > 0 then
        perform public.raise_alert('drop_unreviewed', 'warn',
          format('drop_unreviewed:%s:%s', v_city.code, v_today),
          format('%s pairs in %s are not reviewed. They are held at 19:30 IST.',
                 v_unreviewed, v_city.name),
          jsonb_build_object('city_code', v_city.code, 'week_start', v_today,
                             'pairs', v_unreviewed));
      end if;
    end if;
  end loop;
end $$;

-- pg_cron is in UTC. :30 is the full hour in India, so the weekly run starts
-- at Wednesday 23:00 IST and is retried each hour while it is still due.
select cron.schedule('weekly-runs', '30 * * * *', 'select public.start_weekly_runs()');
select cron.schedule('drop-watch-review', '30 13 * * 4', 'select public.drop_watch()');
select cron.schedule('drop-watch-sent', '40 14 * * 4', 'select public.drop_watch()');
select cron.schedule('ops-alert', '* * * * *', $$
  select public.invoke_edge_function('ops-alert')
  where exists (select 1 from public.ops_alerts
                where resolved_at is null and acked_at is null and next_send_at <= now())
$$);
select cron.schedule('prune-cron-history', '41 3 * * *', $$
  delete from cron.job_run_details where coalesce(end_time, start_time) < now() - interval '7 days'
$$);

---------------------------------------------------------------------------
-- The matching engine's role: the tables it reads, the four it writes and the
-- functions it calls. Its password is set when the server is set up.
---------------------------------------------------------------------------
do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'mila_engine') then
    -- bypassrls because no policy is written for it; the grants are the limit.
    create role mila_engine login bypassrls;
  end if;
end $$;

grant usage on schema public, extensions to mila_engine;

grant select (key, value) on public.app_config to mila_engine;
grant select (id, kind, question, options, is_active) on public.interview_questions to mila_engine;
grant select (id, city_code, is_test, gender, interested_in, birth_date, area_id, intent,
  height_cm, languages, religion, diet, smoking, drinking, has_children, wants_children,
  reliability, last_intro_at, profile_submitted_at, created_at) on public.profiles to mila_engine;
grant select (user_id, question_id, choice_ids, scale_value, written, embedding)
  on public.interview_answers to mila_engine;
grant select (user_id, attribute, importance, value) on public.preferences to mila_engine;
grant select (user_id, prompt_id, answer, position, moderation)
  on public.profile_prompts to mila_engine;
grant select (id, question) on public.prompts to mila_engine;
grant select (intro_id, user_id, kind, pass_reason) on public.intro_responses to mila_engine;
grant select (user_id, date_id, meet_again) on public.feedback to mila_engine;
grant select (id, intro_id) on public.dates to mila_engine;
grant select (key, city_code, enabled) on public.feature_flags to mila_engine;
grant select (code, require_pair_review, weekly_matching_open) on public.cities to mila_engine;
grant select on public.areas, public.area_travel_minutes to mila_engine;
grant select (id, city_code, title, picks_close_at, is_test) on public.events to mila_engine;
grant select (event_id, picker_id, picked_id) on public.event_picks to mila_engine;
grant select, insert, update on public.match_runs, public.match_run_pool, public.pair_scores,
  public.introductions to mila_engine;

grant execute on function
  public.has_upcoming_date(uuid),
  public.in_matching_pool(uuid),
  public.week_load(uuid, date),
  public.matching_excluded_pairs(text, date),
  public.member_is_safe(uuid),
  public.cancel_stale_intros(text, date, boolean),
  -- Event introductions are sent by the run itself, and narrow musts are told.
  public.send_drop(uuid),
  public.enqueue_notification(uuid, text, jsonb, public.notif_channel, timestamptz, boolean)
  to mila_engine;
