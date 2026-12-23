-- WP1, introductions: what members see of each other, how they answer, the
-- reminder, and hand-picked first introductions.

-- Members can answer now, so an introduction left unanswered counts (0015).
update public.app_config set value = 'true' where key = 'count_ignored_intros';

-- A note with one of these words waits for a person before the other member
-- sees it. A short starter list; the owner can extend it in app_config.
insert into public.app_config (key, value) values
  ('note_review_terms',
   '["fuck","fucking","fucker","bitch","slut","whore","cunt","dick","pussy","boobs","nude","nudes",
     "horny","sex","sexy","hookup","blowjob","chutiya","chutiye","bhenchod","behenchod",
     "madarchod","randi","gaandu","harami","kutiya"]')
on conflict (key) do nothing;

---------------------------------------------------------------------------
-- Schema
---------------------------------------------------------------------------
-- A note sent to review needs an id of its own: one introduction has two.
alter table public.intro_responses
  add column id uuid not null default gen_random_uuid() unique,
  -- The prompt as it read when they liked it; the answer can be changed later.
  add column target_question text;

-- When a run's introductions went out, for "your last drop".
alter table public.match_runs add column sent_at timestamptz;
update public.match_runs r set sent_at = coalesce(
  (select min(i.sent_at) from public.introductions i where i.run_id = r.id),
  r.finished_at, r.started_at)
where r.status = 'sent';

create function public.match_runs_stamp_sent() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.status = 'sent' and new.sent_at is null then
    new.sent_at := now();
  end if;
  return new;
end $$;
create trigger match_runs_sent_at before insert or update of status
  on public.match_runs for each row execute function public.match_runs_stamp_sent();

-- Which drops a member has already opened, so the reveal shows once.
create table public.drop_views (
  user_id uuid not null references public.profiles(id) on delete cascade,
  run_id uuid not null references public.match_runs(id) on delete cascade,
  seen_at timestamptz not null default now(),
  primary key (user_id, run_id)
);
alter table public.drop_views enable row level security;  -- functions only

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
-- Whether an introduction with this member may still go anywhere. Pausing does
-- not count: a paused member can still answer what they already have.
create function public.member_can_meet(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.profiles p
    where p.id = p_user_id
      and p.onboarding_state not in ('banned', 'deleted')
      and p.deleted_at is null
      and p.suspended_at is null
      and not exists (
        select 1 from public.reports r
        where r.reported_id = p.id and r.status in ('open', 'in_review')
          and r.priority in ('p0', 'p1')));
$$;

create function public.pair_is_blocked(p_one uuid, p_two uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.blocks k
    where (k.blocker_id = p_one and k.blocked_id = p_two)
       or (k.blocker_id = p_two and k.blocked_id = p_one));
$$;

-- Banned and deleted members, and blocked pairs, vanish from lists.
create function public.intro_is_listed(p_intro public.introductions, p_viewer uuid)
returns boolean
language sql stable security definer set search_path = '' as $$
  select p_intro.sent_at is not null
    and p_intro.status in ('sent', 'mutual', 'closed', 'expired')
    and p_viewer in (p_intro.a_id, p_intro.b_id)
    and not public.pair_is_blocked(p_intro.a_id, p_intro.b_id)
    and exists (
      select 1 from public.profiles p
      where p.id = case when p_intro.a_id = p_viewer then p_intro.b_id else p_intro.a_id end
        and p.deleted_at is null and p.onboarding_state not in ('banned', 'deleted'));
$$;

-- "Saturday 8 PM" or "Saturday 8:30 PM", in India.
create function public.format_when(p_at timestamptz) returns text
language sql stable set search_path = '' as $$
  select replace(to_char(p_at at time zone 'Asia/Kolkata', 'FMDay FMHH12:MI AM'), ':00 ', ' ');
$$;

create function public.next_drop_at(p_now timestamptz default now()) returns timestamptz
language plpgsql stable security definer set search_path = '' as $$
declare
  v_local timestamp := p_now at time zone 'Asia/Kolkata';
  v_day int := (public.cfg('drop_weekday') #>> '{}')::int;
  v_time time := (public.cfg('drop_time') #>> '{}')::time;
  v_date date := v_local::date + ((v_day - extract(isodow from v_local)::int + 7) % 7);
begin
  if v_date + v_time <= v_local then
    v_date := v_date + 7;
  end if;
  return (v_date + v_time) at time zone 'Asia/Kolkata';
end $$;

create function public.note_needs_review(p_note text) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(lower(p_note) ~ (
    select '\m(' || string_agg(regexp_replace(t, '[^a-z0-9 ]', '', 'g'), '|') || ')\M'
    from jsonb_array_elements_text(public.cfg('note_review_terms')) as t
    where t ~ '[a-z0-9]'), false);
$$;

---------------------------------------------------------------------------
-- What one member sees of another
---------------------------------------------------------------------------
create function public.photo_json(p_photo public.photos, p_visible boolean) returns jsonb
language sql immutable set search_path = '' as $$
  select case when p_visible
    then jsonb_build_object('id', p_photo.id, 'path', p_photo.storage_path, 'locked', false,
                            'width', p_photo.width, 'height', p_photo.height)
    else jsonb_build_object('id', null, 'path', null, 'locked', true,
                            'width', null, 'height', null)
  end;
$$;

-- The "Person" shape. Callers have already decided that the viewer may see them.
create function public.member_card(p_user_id uuid, p_with_photo boolean default true)
returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', p.id,
    'first_name', p.first_name,
    'age', date_part('year', age(p.birth_date))::int,
    'area', (select a.name from public.areas a where a.id = p.area_id),
    'verified', p.onboarding_state in ('approved', 'active', 'paused'),
    'private_photos', p.private_photos,
    'photo', case when p_with_photo then (
      select public.photo_json(ph, p.id = auth.uid() or public.can_see_photos(p.id))
      from public.photos ph
      where ph.user_id = p.id and ph.moderation = 'approved'
      order by ph.position limit 1) end)
  from public.profiles p where p.id = p_user_id;
$$;

-- "verified" means the identity check passed, which includes members who are
-- approved while their city has no weekly matching yet.
create or replace view public.public_profiles with (security_barrier = true) as
  select p.id, p.first_name,
         date_part('year', age(p.birth_date))::int as age,
         a.name as area, p.intent, p.job_title, p.company, p.education, p.height_cm,
         p.languages, p.religion, p.diet, p.smoking, p.drinking, p.wants_children,
         p.private_photos,
         (p.onboarding_state in ('approved', 'active', 'paused')) as verified
  from public.profiles p
  left join public.areas a on a.id = p.area_id
  where p.deleted_at is null
    and (p.id = auth.uid() or public.can_see_profile(p.id));

-- The "Intro" shape, from the viewer's side. It never says who passed.
create function public.intro_card(p_intro public.introductions, p_viewer uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_other uuid :=
    case when p_intro.a_id = p_viewer then p_intro.b_id else p_intro.a_id end;
  v_mine public.intro_responses;
  v_theirs public.intro_responses;
  v_status text;
  v_hint jsonb;
begin
  select * into v_mine from public.intro_responses r
  where r.intro_id = p_intro.id and r.user_id = p_viewer;

  v_status := case
    when p_intro.status in ('mutual', 'closed') then p_intro.status::text
    when p_intro.status = 'expired' or p_intro.expires_at <= now() then 'expired'
    -- Someone on hold looks the same as someone who passed.
    when not public.member_can_meet(v_other) then 'closed'
    when v_mine.kind = 'yes' then 'waiting'
    else 'open'
  end;

  if v_status = 'open' and public.flag('show_first_yes_to_other', p_intro.city_code) then
    select * into v_theirs from public.intro_responses r
    where r.intro_id = p_intro.id and r.user_id = v_other and r.kind = 'yes';
    if found then
      -- target_id points into the viewer's own profile; null once that changed.
      v_hint := jsonb_build_object(
        'target_type', v_theirs.target_type,
        'target_id', case v_theirs.target_type
          when 'photo' then (
            select ph.id from public.photos ph
            where ph.id = v_theirs.target_id and ph.user_id = p_viewer
              and ph.moderation = 'approved')
          when 'prompt' then (
            select pp.id from public.profile_prompts pp
            join public.prompts q on q.id = pp.prompt_id
            where pp.id = v_theirs.target_id and pp.user_id = p_viewer
              and pp.moderation = 'approved' and q.question = v_theirs.target_question)
        end,
        'prompt_question', v_theirs.target_question,
        'note', case when v_theirs.note_moderation = 'approved' then v_theirs.note end);
    end if;
  end if;

  return jsonb_build_object(
    'intro_id', p_intro.id,
    'source', p_intro.source,
    'status', v_status,
    'sent_at', p_intro.sent_at,
    'expires_at', p_intro.expires_at,
    -- An expired introduction no longer opens their pictures.
    'other', public.member_card(v_other, v_status <> 'expired'),
    'note', case when p_intro.a_id = p_viewer then p_intro.note_for_a else p_intro.note_for_b end,
    'my_response', case when v_mine.intro_id is not null then jsonb_build_object(
      'kind', v_mine.kind, 'target_type', v_mine.target_type, 'target_id', v_mine.target_id,
      'note', v_mine.note, 'pass_reason', v_mine.pass_reason,
      'responded_at', v_mine.responded_at) end,
    'their_yes_hint', v_hint,
    'date_id', (select d.id from public.dates d where d.intro_id = p_intro.id));
end $$;

---------------------------------------------------------------------------
-- Member RPCs
---------------------------------------------------------------------------
create function public.get_week_intros() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_state(
    array['approved', 'active', 'paused']::public.onboarding_state[]);
  v_me public.profiles;
  v_open boolean;
  v_last_drop jsonb;
  v_reveal jsonb;
begin
  select * into v_me from public.profiles p where p.id = v_uid;
  select c.weekly_matching_open into v_open from public.cities c where c.code = v_me.city_code;

  -- The last week whose drop went out, in the caller's own world. Null until
  -- the caller has been part of one.
  with runs as (
    select r.id, r.week_start, r.sent_at from public.match_runs r
    where r.city_code = v_me.city_code and r.kind in ('weekly', 'manual') and r.status = 'sent'
      and (coalesce(r.params ->> 'test', '') = 'true') = v_me.is_test
  ),
  week as (
    select runs.week_start, min(runs.sent_at) as at from runs
    where runs.week_start = (select max(week_start) from runs)
    group by runs.week_start
  )
  select jsonb_build_object('at', w.at, 'outcome', case
    when exists (
      select 1 from public.introductions i join runs r on r.id = i.run_id
      where r.week_start = w.week_start and v_uid in (i.a_id, i.b_id) and i.sent_at is not null)
      then 'introduced'
    when exists (
      select 1 from public.match_run_pool q join runs r on r.id = q.run_id
      where r.week_start = w.week_start and q.user_id = v_uid)
      -- A pair nobody looked at is not "no strong match".
      and not exists (
        select 1 from public.introductions i join runs r on r.id = i.run_id
        where r.week_start = w.week_start and v_uid in (i.a_id, i.b_id)
          and i.reviewed_by is null and i.status in ('proposed', 'held'))
      then 'no_strong_match'
    else 'not_in_pool' end)
  into v_last_drop
  from week w
  where exists (select 1 from public.match_run_pool q where q.user_id = v_uid)
     or exists (select 1 from public.introductions i
                where v_uid in (i.a_id, i.b_id) and i.sent_at is not null);

  -- Unopened drops with something still to answer. One screen covers them all.
  with fresh as (
    select i.id, r.id as run_id, r.sent_at
    from public.introductions i
    join public.match_runs r on r.id = i.run_id
    where v_uid in (i.a_id, i.b_id) and r.kind in ('weekly', 'manual')
      and i.status = 'sent' and i.expires_at > now()
      and public.intro_is_listed(i, v_uid)
      and public.member_can_meet(case when i.a_id = v_uid then i.b_id else i.a_id end)
      and not exists (select 1 from public.drop_views v
                      where v.user_id = v_uid and v.run_id = r.id)
  )
  select jsonb_build_object(
    'run_id', (select f.run_id from fresh f order by f.sent_at desc limit 1),
    'intro_ids', (select jsonb_agg(f.id order by f.sent_at desc, f.id) from fresh f))
  into v_reveal
  where exists (select 1 from fresh);

  return jsonb_build_object(
    'intros', coalesce((
      select jsonb_agg(public.intro_card(i, v_uid) order by i.sent_at desc, i.id)
      from public.introductions i
      where v_uid in (i.a_id, i.b_id) and i.sent_at > now() - interval '7 days'
        and public.intro_is_listed(i, v_uid)), '[]'::jsonb),
    'next_drop_at', case when v_open then public.next_drop_at() end,
    'matching_open', coalesce(v_open, false),
    'paused', v_me.onboarding_state = 'paused',
    'suspended', not public.member_can_meet(v_uid),
    'last_drop', v_last_drop,
    'reveal', v_reveal);
end $$;
grant execute on function public.get_week_intros() to authenticated;

create function public.mark_drop_seen(run_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_member();
  v_sent_at timestamptz;
begin
  select r.sent_at into v_sent_at from public.match_runs r
  where r.id = mark_drop_seen.run_id
    and exists (select 1 from public.introductions i
                where i.run_id = r.id and v_uid in (i.a_id, i.b_id) and i.sent_at is not null);
  if v_sent_at is null then
    return;
  end if;
  -- Earlier unopened drops were on the same screen.
  insert into public.drop_views (user_id, run_id)
  select v_uid, r.id from public.match_runs r
  where r.sent_at <= v_sent_at and r.sent_at > v_sent_at - interval '14 days'
    and exists (select 1 from public.introductions i
                where i.run_id = r.id and v_uid in (i.a_id, i.b_id) and i.sent_at is not null)
  on conflict do nothing;
end $$;
grant execute on function public.mark_drop_seen(uuid) to authenticated;

-- Another member's profile, or the caller's own as others see it: only what has
-- passed moderation.
create function public.get_profile(user_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_consented_member();
  v_other uuid := get_profile.user_id;
  v_own boolean;
  v_visible boolean;
  v_p public.profiles;
begin
  v_own := coalesce(v_other = v_uid, false);
  if not v_own and not coalesce(public.can_see_profile(v_other), false) then
    raise exception using errcode = 'P0001', message = 'not_visible',
      detail = 'This profile isn''t available.';
  end if;
  v_visible := v_own or public.can_see_photos(v_other);
  select * into v_p from public.profiles p where p.id = v_other;

  return jsonb_build_object(
    'person', public.member_card(v_other),
    'photos', coalesce((
      select jsonb_agg(public.photo_json(ph, v_visible) order by ph.position)
      from public.photos ph
      where ph.user_id = v_other and ph.moderation = 'approved'), '[]'::jsonb),
    'prompts', coalesce((
      select jsonb_agg(jsonb_build_object('id', pp.id, 'question', q.question, 'answer', pp.answer)
                       order by pp.position)
      from public.profile_prompts pp join public.prompts q on q.id = pp.prompt_id
      where pp.user_id = v_other and pp.moderation = 'approved'), '[]'::jsonb),
    'basics', jsonb_build_object(
      'intent', v_p.intent, 'job_title', v_p.job_title, 'company', v_p.company,
      'education', v_p.education, 'height_cm', v_p.height_cm, 'languages', v_p.languages,
      'religion', v_p.religion, 'diet', v_p.diet, 'smoking', v_p.smoking,
      'drinking', v_p.drinking, 'wants_children', v_p.wants_children),
    'intro', (
      select public.intro_card(i, v_uid)
      from public.introductions i
      where i.a_id = least(v_uid, v_other) and i.b_id = greatest(v_uid, v_other)
        and public.intro_is_listed(i, v_uid)
      order by i.sent_at desc limit 1));
end $$;
grant execute on function public.get_profile(uuid) to authenticated;

-- WP3 replaces this with one that also offers times; until then a new date has
-- none, which is its "no times yet" state.
create function public.create_date(p_intro_id uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  insert into public.dates (intro_id, offered_slot_ids) values (p_intro_id, '{}')
  on conflict (intro_id) do nothing
  returning id into v_id;
  if v_id is null then
    select d.id into v_id from public.dates d where d.intro_id = p_intro_id;
  end if;
  return v_id;
end $$;

-- One answer per member per introduction. The row lock makes two answers at the
-- same moment take turns, so exactly one of them sees the mutual yes.
create function public.respond_to_intro(
  intro_id uuid, kind text, target_type text default null, target_id uuid default null,
  note text default null, pass_reason text default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_state(
    array['approved', 'active', 'paused']::public.onboarding_state[]);
  v_kind text := respond_to_intro.kind;
  v_type text := respond_to_intro.target_type;
  v_target uuid := respond_to_intro.target_id;
  v_reason text := respond_to_intro.pass_reason;
  v_note text := nullif(regexp_replace(coalesce(respond_to_intro.note, ''),
                                       '^\s+|\s+$', '', 'g'), '');
  v_max int := (public.cfg('note_max_chars') #>> '{}')::int;
  v_intro public.introductions;
  v_other uuid;
  v_mine public.intro_responses;
  v_question text;
  v_moderation public.moderation_status;
  v_response uuid;
  v_status text;
  v_date uuid;
  v_names record;
begin
  if v_kind is null or v_kind not in ('yes', 'pass') then
    raise exception using errcode = 'P0001', message = 'invalid_response',
      detail = 'Say yes or pass.';
  end if;
  if v_kind = 'yes' then
    v_type := coalesce(v_type, 'profile');
    if v_reason is not null then
      raise exception using errcode = 'P0001', message = 'invalid_response',
        detail = 'A yes has no reason for passing.';
    elsif v_type not in ('profile', 'photo', 'prompt') then
      raise exception using errcode = 'P0001', message = 'invalid_target',
        detail = 'Choose their profile, a photo or an answer.';
    end if;
    -- "The whole profile" has no id of its own.
    if v_type = 'profile' and v_target is not null and exists (
        select 1 from public.introductions i
        where i.id = respond_to_intro.intro_id and v_target in (i.a_id, i.b_id)
          and v_target <> v_uid) then
      v_target := null;
    end if;
  else
    if v_reason is null then
      raise exception using errcode = 'P0001', message = 'pass_reason_required',
        detail = 'Choose a reason. They won''t see it.';
    elsif v_reason not in ('values', 'distance', 'attraction', 'timing', 'other', 'prefer_not')
       or v_type is not null or v_target is not null or v_note is not null then
      raise exception using errcode = 'P0001', message = 'invalid_response',
        detail = 'A pass carries only a reason.';
    end if;
  end if;
  if char_length(v_note) > v_max then
    raise exception using errcode = 'P0001', message = 'note_too_long',
      detail = format('Keep your note under %s characters.', v_max);
  end if;

  select * into v_intro from public.introductions i
  where i.id = respond_to_intro.intro_id and v_uid in (i.a_id, i.b_id) and i.sent_at is not null
    and i.status in ('sent', 'mutual', 'closed', 'expired')
  for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'No such introduction.';
  end if;
  v_other := case when v_intro.a_id = v_uid then v_intro.b_id else v_intro.a_id end;

  select * into v_mine from public.intro_responses r
  where r.intro_id = v_intro.id and r.user_id = v_uid;
  if found then
    -- A retry of the same answer gets the same result; anything else does not.
    if v_mine.kind::text <> v_kind
       or v_mine.target_type::text is distinct from v_type
       or v_mine.target_id is distinct from v_target
       or v_mine.note is distinct from v_note
       or v_mine.pass_reason::text is distinct from v_reason then
      raise exception using errcode = 'P0001', message = 'already_answered',
        detail = 'You''ve already answered this introduction.';
    end if;
    v_status := case
      when v_intro.status = 'mutual' then 'mutual'
      when v_mine.kind = 'yes' and v_intro.status = 'sent'
        and v_intro.expires_at > clock_timestamp()
        and public.member_can_meet(v_other)
        and not public.pair_is_blocked(v_uid, v_other) then 'waiting'
      else 'closed'
    end;
    return jsonb_build_object('status', v_status, 'date_id', case when v_status = 'mutual' then
      (select d.id from public.dates d where d.intro_id = v_intro.id) end);
  end if;

  if not public.member_can_meet(v_uid) then
    raise exception using errcode = 'P0001', message = 'suspended',
      detail = 'Your introductions are on hold. Contact support.';
  end if;
  -- The clock decides, not the job that marks introductions expired.
  if v_intro.status <> 'sent' or v_intro.expires_at <= clock_timestamp()
     or not public.member_can_meet(v_other) or public.pair_is_blocked(v_uid, v_other) then
    raise exception using errcode = 'P0001', message = 'intro_closed',
      detail = 'This introduction has closed.';
  end if;

  if v_type = 'photo' then
    if not exists (select 1 from public.photos ph
                   where ph.id = v_target and ph.user_id = v_other
                     and ph.moderation = 'approved')
       or not public.can_see_photos(v_other) then
      raise exception using errcode = 'P0001', message = 'invalid_target',
        detail = 'That photo isn''t there any more.';
    end if;
  elsif v_type = 'prompt' then
    select q.question into v_question
    from public.profile_prompts pp join public.prompts q on q.id = pp.prompt_id
    where pp.id = v_target and pp.user_id = v_other and pp.moderation = 'approved';
    if v_question is null then
      raise exception using errcode = 'P0001', message = 'invalid_target',
        detail = 'That answer isn''t there any more.';
    end if;
  elsif v_type = 'profile' and v_target is not null then
    raise exception using errcode = 'P0001', message = 'invalid_target',
      detail = 'Choose their profile, a photo or an answer.';
  end if;

  if v_note is not null then
    if public.has_contact_details(public.scrub_profile_text(v_note)) then
      raise exception using errcode = 'P0001', message = 'contains_contact_details',
        detail = 'Leave out phone numbers, handles and links.';
    end if;
    v_moderation := case when public.note_needs_review(v_note) then 'pending'
                         else 'approved' end::public.moderation_status;
  end if;

  insert into public.intro_responses
    (intro_id, user_id, kind, target_type, target_id, target_question, note, note_moderation,
     pass_reason)
  values (v_intro.id, v_uid, v_kind::public.response_kind, v_type::public.yes_target, v_target,
          v_question, v_note, v_moderation, v_reason::public.pass_reason)
  returning id into v_response;
  -- A held note never delays the yes: it just isn't shown until approved.
  if v_moderation = 'pending' then
    perform public.queue_for_review('note', v_response, v_uid, 'note_check');
  end if;

  if v_kind = 'pass' then
    update public.introductions set status = 'closed' where id = v_intro.id;
    return jsonb_build_object('status', 'closed', 'date_id', null);
  end if;

  if not exists (select 1 from public.intro_responses r
                 where r.intro_id = v_intro.id and r.user_id = v_other and r.kind = 'yes') then
    return jsonb_build_object('status', 'waiting', 'date_id', null);
  end if;

  update public.introductions set status = 'mutual', mutual_at = now() where id = v_intro.id;
  v_date := public.create_date(v_intro.id);
  select (select p.first_name from public.profiles p where p.id = v_uid) as mine,
         (select p.first_name from public.profiles p where p.id = v_other) as theirs
  into v_names;
  -- The one who answered first is away; the one answering now can see it.
  perform public.enqueue_notification(v_other, 'intro_mutual',
    jsonb_build_object('intro_id', v_intro.id, 'name', v_names.mine), 'push');
  perform public.enqueue_notification(v_uid, 'intro_mutual',
    jsonb_build_object('intro_id', v_intro.id, 'name', v_names.theirs), 'in_app');
  return jsonb_build_object('status', 'mutual', 'date_id', v_date);
end $$;
grant execute on function public.respond_to_intro(uuid, text, text, uuid, text, text)
  to authenticated;

---------------------------------------------------------------------------
-- Staff: hand-picked introductions, for before weekly matching opens
---------------------------------------------------------------------------
-- Why these two may not be introduced by hand, or null. The same hard rules the
-- engine keeps: who they want to meet, and each other's musts.
create function public.hand_pick_problem(p_one uuid, p_two uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
declare
  v_one public.profiles;
  v_two public.profiles;
begin
  select * into v_one from public.profiles where id = p_one;
  select * into v_two from public.profiles where id = p_two;
  if v_one.id is null or v_two.id is null or p_one = p_two then
    return 'Choose two different members.';
  elsif not public.member_is_safe(p_one) or not public.member_is_safe(p_two) then
    return 'Both need an approved profile that isn''t paused or on hold.';
  elsif v_one.city_code is distinct from v_two.city_code then
    return 'They are in different cities.';
  elsif public.pair_is_excluded(p_one, p_two) then
    return 'They have already been introduced, or one has blocked or reported the other.';
  elsif not coalesce(v_one.gender = any (v_two.interested_in)
                     and v_two.gender = any (v_one.interested_in), false) then
    return 'They aren''t looking to meet each other.';
  elsif exists (
      select 1
      from (values (v_one, v_two), (v_two, v_one)) as pair(me, them)
      join public.preferences pr on pr.user_id = (pair.me).id and pr.importance = 'must'
      where not public.meets_preference(pr.attribute, pr.value, pair.them,
        (select t.minutes from public.area_travel_minutes t
         where t.from_area = (pair.me).area_id and t.to_area = (pair.them).area_id))) then
    return 'One of them has a must-have the other doesn''t meet.';
  end if;
  return null;
end $$;

create function public.admin_create_intro(
  a_id uuid, b_id uuid, note_for_a text, note_for_b text
) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  v_a uuid := admin_create_intro.a_id;
  v_b uuid := admin_create_intro.b_id;
  v_note_a text := nullif(btrim(coalesce(admin_create_intro.note_for_a, '')), '');
  v_note_b text := nullif(btrim(coalesce(admin_create_intro.note_for_b, '')), '');
  v_max int := (public.cfg('intro_note_max_chars') #>> '{}')::int;
  v_problem text;
  v_city text;
  v_id uuid;
  v_member uuid;
begin
  if v_note_a is null or v_note_b is null then
    raise exception using errcode = 'P0001', message = 'note_required',
      detail = 'Write both notes.';
  elsif greatest(char_length(v_note_a), char_length(v_note_b)) > v_max then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = format('Keep a note under %s characters.', v_max);
  elsif public.has_contact_details(concat_ws(' ', v_note_a, v_note_b)) then
    raise exception using errcode = 'P0001', message = 'contains_contact_details',
      detail = 'Notes can''t carry contact details or links.';
  end if;
  -- Locked in one order, so two reviewers can't pair the same members twice.
  perform 1 from public.profiles p where p.id in (v_a, v_b) order by p.id for update;
  v_problem := public.hand_pick_problem(v_a, v_b);
  if v_problem is not null then
    raise exception using errcode = 'P0001', message = 'invalid_pair', detail = v_problem;
  end if;
  select p.city_code into v_city from public.profiles p where p.id = v_a;

  insert into public.introductions
    (city_code, a_id, b_id, source, status, note_for_a, note_for_b, reviewed_by, reviewed_at,
     sent_at, expires_at)
  values (v_city, least(v_a, v_b), greatest(v_a, v_b), 'manual', 'sent',
    case when v_a < v_b then v_note_a else v_note_b end,
    case when v_a < v_b then v_note_b else v_note_a end,
    v_staff, now(), now(),
    now() + make_interval(hours => (public.cfg('intro_window_hours') #>> '{}')::int))
  returning id into v_id;

  update public.profiles p set last_intro_at = now() where p.id in (v_a, v_b);
  foreach v_member in array array[v_a, v_b] loop
    perform public.enqueue_notification(v_member, 'weekly_drop',
      jsonb_build_object('intro_id', v_id), 'push');
  end loop;
  perform public.audit('staff', 'intro_created', 'introduction', v_id::text);
  return jsonb_build_object('intro_id', v_id, 'status', 'sent');
end $$;
grant execute on function public.admin_create_intro(uuid, uuid, text, text) to authenticated;

---------------------------------------------------------------------------
-- A hand-picked introduction counts toward the week's limit like any other.
---------------------------------------------------------------------------
create function public.in_drop_week(p_sent_at timestamptz, p_week_start date) returns boolean
language sql stable set search_path = '' as $$
  select coalesce((p_sent_at at time zone 'Asia/Kolkata')::date
                    between p_week_start - 6 and p_week_start, false);
$$;

create or replace function public.week_load(p_user_id uuid, p_week_start date) returns int
language sql stable security definer set search_path = '' as $$
  select count(*)::int from public.introductions i
  left join public.match_runs r on r.id = i.run_id
  where i.status <> 'cancelled' and p_user_id in (i.a_id, i.b_id)
    and (r.week_start = p_week_start
         or (i.run_id is null and public.in_drop_week(i.sent_at, p_week_start)));
$$;

create or replace function public.run_load(p_run_id uuid, p_user_id uuid) returns int
language sql stable security definer set search_path = '' as $$
  select count(*)::int
  from public.introductions i
  join public.match_runs this on this.id = p_run_id
  left join public.match_runs r on r.id = i.run_id
  where i.status <> 'cancelled' and p_user_id in (i.a_id, i.b_id)
    and (r.id = this.id or (r.city_code = this.city_code and r.week_start = this.week_start)
         or (i.run_id is null and public.in_drop_week(i.sent_at, this.week_start)));
$$;

---------------------------------------------------------------------------
-- Notes in the moderation queue
---------------------------------------------------------------------------
create or replace function public.admin_moderation_queue() returns jsonb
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
                          where m.item_type = 'prompt' and pp.id = m.item_id),
        'note_text', (select r.note from public.intro_responses r
                      where m.item_type = 'note' and r.id = m.item_id)
      ) as item
      from public.moderation_queue m
      join public.profiles p on p.id = m.user_id
      where m.status = 'pending' and p.onboarding_state <> 'profile_submitted'
        and m.user_id <> auth.uid()
      order by m.created_at
      limit 100
    ) queue), '[]'::jsonb);
end $$;

create or replace function public.admin_moderate(
  queue_id uuid, decision text, reason text default null
) returns void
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
  elsif v_item.item_type = 'note' then
    -- A refused note is simply never shown; the yes stands.
    update public.intro_responses set note_moderation = v_status where id = v_item.item_id;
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

---------------------------------------------------------------------------
-- Ignoring: someone on hold could not answer, so nobody is marked for it
---------------------------------------------------------------------------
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
  if not coalesce((public.cfg('count_ignored_intros') #>> '{}')::boolean, false) then
    update public.match_runs set settled_at = now() where id = any (v_runs);
    return;
  end if;

  for v_member in
    select m.id,
      bool_or(exists (
        select 1 from public.intro_responses r
        where r.intro_id = i.id and r.user_id = m.id)) as answered,
      coalesce(bool_or((i.status = 'expired'
          or (i.status = 'closed' and i.closed_at >= i.sent_at + interval '24 hours'))
        and not exists (select 1 from public.profiles held
                        where held.id in (i.a_id, i.b_id) and held.suspended_at is not null)),
        false) as had_chance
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

---------------------------------------------------------------------------
-- One reminder, a day before an unanswered introduction closes
---------------------------------------------------------------------------
create function public.send_intro_reminders() returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_row record;
  v_count int := 0;
begin
  if not pg_try_advisory_xact_lock(hashtext('mila-intro-reminders')) then
    return 0;
  end if;
  for v_row in
    select i.id as intro_id, m.id as user_id, p.first_name, i.expires_at
    from public.introductions i
    cross join lateral (values (i.a_id, i.b_id), (i.b_id, i.a_id)) as m(id, other)
    join public.profiles p on p.id = m.other
    where i.status = 'sent' and i.expires_at > now()
      and i.expires_at <= now() + interval '24 hours'
      and not exists (select 1 from public.intro_responses r
                      where r.intro_id = i.id and r.user_id = m.id)
      and public.member_can_meet(m.id) and public.member_can_meet(m.other)
      and not public.pair_is_blocked(i.a_id, i.b_id)
      and not exists (select 1 from public.notifications n
                      where n.user_id = m.id and n.kind = 'intro_reminder'
                        and n.payload ->> 'intro_id' = i.id::text)
  loop
    perform public.enqueue_notification(v_row.user_id, 'intro_reminder',
      jsonb_build_object('intro_id', v_row.intro_id, 'name', v_row.first_name,
                         'time', public.format_when(v_row.expires_at)), 'push');
    v_count := v_count + 1;
  end loop;
  return v_count;
end $$;

select cron.schedule('intro-reminders', '*/15 * * * *', 'select public.send_intro_reminders()');
