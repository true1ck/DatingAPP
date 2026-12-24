-- A change to an approved profile waits for a check. Until then others go on
-- seeing what was approved: nothing new, and nothing missing.

-- Work and education as others still see them while a change is waiting.
create table public.held_profile_text (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  job_title text,
  company text,
  education text
);
-- Read through the functions and the view below only.
alter table public.held_profile_text enable row level security;
revoke all on public.held_profile_text from anon, authenticated;

create function public.hold_profile_text() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() = new.id and new.is_reviewed
     and (new.job_title, new.company, new.education)
         is distinct from (old.job_title, old.company, old.education) then
    insert into public.held_profile_text (user_id, job_title, company, education)
    values (new.id, old.job_title, old.company, old.education)
    on conflict (user_id) do nothing;
  end if;
  -- The whole profile has just been approved.
  if old.onboarding_state = 'profile_submitted'
     and new.onboarding_state in ('approved', 'active', 'paused') then
    delete from public.held_profile_text h where h.user_id = new.id;
  end if;
  return null;
end $$;
create trigger profiles_hold_text
  after update of job_title, company, education, onboarding_state on public.profiles
  for each row execute function public.hold_profile_text();

create function public.release_profile_text() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.held_profile_text h where h.user_id = new.user_id;
  return null;
end $$;
create trigger moderation_release_text after update of status on public.moderation_queue
  for each row when (old.status = 'pending' and new.status = 'approved'
    and new.item_type = 'profile' and new.reason = 'profile_text_edited')
  execute function public.release_profile_text();

-- The approved answer, kept while the member's new one is being checked.
alter table public.profile_prompts
  add column shown_prompt_id text references public.prompts(id),
  add column shown_answer text;

create function public.hold_prompt() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.moderation <> 'pending' then
    new.shown_prompt_id := null;
    new.shown_answer := null;
  elsif old.moderation = 'approved' and auth.uid() = new.user_id
        and (new.prompt_id, new.answer) is distinct from (old.prompt_id, old.answer) then
    new.shown_prompt_id := old.prompt_id;
    new.shown_answer := old.answer;
  end if;
  return new;
end $$;
create trigger profile_prompts_hold before update on public.profile_prompts
  for each row execute function public.hold_prompt();

-- The answers other members see.
create function public.shown_prompts(p_user_id uuid)
returns table (id uuid, "position" smallint, prompt_id text, answer text)
language sql stable security definer set search_path = '' as $$
  select pp.id, pp.position,
    case when pp.moderation = 'approved' then pp.prompt_id else pp.shown_prompt_id end,
    case when pp.moderation = 'approved' then pp.answer else pp.shown_answer end
  from public.profile_prompts pp
  where pp.user_id = p_user_id
    and (pp.moderation = 'approved'
         or (pp.moderation = 'pending' and pp.shown_answer is not null));
$$;
revoke execute on function public.shown_prompts(uuid) from public, anon, authenticated;

create or replace view public.public_profiles with (security_barrier = true) as
  select p.id, p.first_name,
         date_part('year', age(p.birth_date))::int as age,
         a.name as area, p.intent,
         -- A value taken away is gone at once; a new one waits for its check.
         case when p.job_title is not null and h.user_id is not null
              then h.job_title else p.job_title end as job_title,
         case when p.company is not null and h.user_id is not null
              then h.company else p.company end as company,
         case when p.education is not null and h.user_id is not null
              then h.education else p.education end as education,
         p.height_cm, p.languages, p.religion, p.diet, p.smoking, p.drinking,
         p.wants_children, p.private_photos,
         (p.onboarding_state in ('approved', 'active', 'paused')) as verified
  from public.profiles p
  left join public.areas a on a.id = p.area_id
  left join public.held_profile_text h on h.user_id = p.id
  where p.deleted_at is null
    and (p.id = auth.uid() or public.can_see_profile(p.id));

-- Another member's profile, or the caller's own as others see it: only what has
-- passed moderation.
create or replace function public.get_profile(user_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_consented_member();
  v_other uuid := get_profile.user_id;
  v_own boolean;
  v_visible boolean;
  v_p public.profiles;
  v_held public.held_profile_text;
  v_waiting boolean;
begin
  v_own := coalesce(v_other = v_uid, false);
  if not v_own and not coalesce(public.can_see_profile(v_other), false) then
    raise exception using errcode = 'P0001', message = 'not_visible',
      detail = 'This profile isn''t available.';
  end if;
  v_visible := v_own or public.can_see_photos(v_other);
  select * into v_p from public.profiles p where p.id = v_other;
  select * into v_held from public.held_profile_text h where h.user_id = v_other;
  if v_held.user_id is not null then
    v_p.job_title := case when v_p.job_title is not null then v_held.job_title end;
    v_p.company := case when v_p.company is not null then v_held.company end;
    v_p.education := case when v_p.education is not null then v_held.education end;
  end if;
  -- Told to the member only, about their own.
  v_waiting := v_own and (v_held.user_id is not null or exists (
    select 1 from public.profile_prompts pp
    where pp.user_id = v_other and pp.moderation = 'pending' and pp.shown_answer is not null));

  return jsonb_build_object(
    'person', public.member_card(v_other),
    'photos', coalesce((
      select jsonb_agg(public.photo_json(ph, v_visible) order by ph.position)
      from public.photos ph
      where ph.user_id = v_other and ph.moderation = 'approved'), '[]'::jsonb),
    'prompts', coalesce((
      select jsonb_agg(jsonb_build_object('id', s.id, 'question', q.question, 'answer', s.answer)
                       order by s.position)
      from public.shown_prompts(v_other) s join public.prompts q on q.id = s.prompt_id),
      '[]'::jsonb),
    'changes_held', v_waiting,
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

-- One answer per member per introduction.
create or replace function public.respond_to_intro(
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
    from public.shown_prompts(v_other) s join public.prompts q on q.id = s.prompt_id
    where s.id = v_target;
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

-- The member's copy also says what others are shown meanwhile. It is otherwise
-- as in 0081, where closing an account counts as having cancelled its dates.
create or replace function public.export_data(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_p public.profiles;
  v_d public.private_details;
  v_out jsonb;
begin
  select * into v_p from public.profiles p where p.id = p_user_id;
  if v_p.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  end if;
  select * into v_d from public.private_details d where d.user_id = p_user_id;

  v_out := jsonb_build_object(
    'generated_at', now(),
    'about_this_file', 'What Mila holds about you: what you gave us and what we worked out '
      || 'from it. Other people appear only by the date you were introduced.',
    'account', jsonb_build_object(
      'id', v_p.id, 'phone', v_d.phone_e164, 'email', v_d.email,
      'legal_name', v_d.legal_name, 'identity_document_last_4', v_d.doc_last4,
      'marketing_messages', v_d.marketing_opt_in, 'joined_at', v_p.created_at,
      'state', v_p.onboarding_state, 'last_active_at', v_p.last_active_at,
      'paused_at', v_p.paused_at),
    'profile', jsonb_build_object(
      'first_name', v_p.first_name, 'gender', v_p.gender, 'interested_in', v_p.interested_in,
      'birth_date', v_p.birth_date,
      'city', (select c.name from public.cities c where c.code = v_p.city_code),
      'area', (select a.name from public.areas a where a.id = v_p.area_id),
      'intent', v_p.intent, 'job_title', v_p.job_title, 'company', v_p.company,
      'education', v_p.education, 'height_cm', v_p.height_cm, 'languages', v_p.languages,
      'religion', v_p.religion, 'diet', v_p.diet, 'smoking', v_p.smoking,
      'drinking', v_p.drinking, 'has_children', v_p.has_children,
      'wants_children', v_p.wants_children, 'photos_hidden_until_mutual', v_p.private_photos,
      'submitted_at', v_p.profile_submitted_at, 'note_from_our_reviewers', v_p.review_note,
      -- What others still see while a change is being checked.
      'shown_to_others_meanwhile', (
        select jsonb_build_object('job_title', h.job_title, 'company', h.company,
                 'education', h.education)
        from public.held_profile_text h where h.user_id = p_user_id)),
    'worked_out_about_you', jsonb_build_object(
      'reliability_score', v_p.reliability, 'unanswered_weeks', v_p.ignored_weeks,
      'paused_after_no_show_until', v_p.cooldown_until, 'invites_left', v_p.invites_left,
      'profile_checked_by_us', v_p.is_reviewed, 'on_hold_since', v_p.suspended_at,
      'matching', 'Your written answers are also stored as a list of numbers used to '
        || 'compare people. It holds nothing you did not write.'),
    'photos', coalesce((
      select jsonb_agg(jsonb_build_object('storage_path', ph.storage_path,
               'position', ph.position, 'added_at', ph.created_at, 'review', ph.moderation,
               'rejection_reason', ph.rejection_reason, 'face_found', ph.has_face,
               'matches_selfie', ph.matches_selfie) order by ph.position)
      from public.photos ph where ph.user_id = p_user_id), '[]'::jsonb),
    'prompt_answers', coalesce((
      select jsonb_agg(jsonb_build_object('question', q.question, 'answer', pp.answer,
               'written_at', pp.created_at, 'review', pp.moderation,
               'shown_to_others_meanwhile', pp.shown_answer,
               'rejection_reason', pp.rejection_reason) order by pp.position)
      from public.profile_prompts pp join public.prompts q on q.id = pp.prompt_id
      where pp.user_id = p_user_id), '[]'::jsonb));

  v_out := v_out || jsonb_build_object(
    'interview_answers', coalesce((
      select jsonb_agg(jsonb_build_object('question', q.question,
               'answer', case
                 when a.written is not null then to_jsonb(a.written)
                 when a.scale_value is not null then to_jsonb(a.scale_value)
                 else (select coalesce(jsonb_agg(o ->> 'label'), '[]'::jsonb)
                       from jsonb_array_elements(q.options) o
                       where o ->> 'id' = any (a.choice_ids))
               end,
               'answered_at', a.updated_at) order by q.sort, q.id)
      from public.interview_answers a
      join public.interview_questions q on q.id = a.question_id
      where a.user_id = p_user_id), '[]'::jsonb),
    'preferences', coalesce((
      select jsonb_agg(jsonb_build_object('about', x.attribute, 'importance', x.importance,
               'value', x.value) order by x.attribute)
      from public.preferences x where x.user_id = p_user_id), '[]'::jsonb),
    'consents', coalesce((
      select jsonb_agg(jsonb_build_object('purpose', c.purpose, 'granted', c.granted,
               'notice_version', c.notice_version, 'at', c.created_at) order by c.created_at)
      from public.consents c where c.user_id = p_user_id), '[]'::jsonb),
    'identity_checks', coalesce((
      select jsonb_agg(jsonb_build_object('provider', v.provider, 'result', v.status,
               'document', v.doc_kind, 'gender_on_document', v.doc_gender,
               'started_at', v.created_at,
               'completed_at', v.completed_at, 'liveness_passed', v.liveness_passed,
               'face_match_score', v.face_match_score, 'name_matched', v.name_match,
               'date_of_birth', v.dob, 'failure_reason', v.failure_reason,
               'selfie_deleted_at', v.selfie_deleted_at) order by v.created_at)
      from public.verifications v where v.user_id = p_user_id), '[]'::jsonb),
    'devices', coalesce((
      select jsonb_agg(jsonb_build_object('platform', x.platform, 'app_version', x.app_version,
               'last_seen_at', x.last_seen_at) order by x.last_seen_at)
      from public.devices x where x.user_id = p_user_id), '[]'::jsonb),
    'notification_settings', (
      select jsonb_build_object('reminders', s.reminders, 'events', s.events)
      from public.notification_settings s where s.user_id = p_user_id),
    -- Titles can name the other person, so only what was sent and when.
    'notifications', coalesce((
      select jsonb_agg(jsonb_build_object('kind', n.kind, 'channel', n.channel,
               'at', n.scheduled_for, 'read_at', n.read_at) order by n.scheduled_for)
      from public.notifications n where n.user_id = p_user_id), '[]'::jsonb));

  v_out := v_out || jsonb_build_object(
    'introductions', coalesce((
      select jsonb_agg(jsonb_build_object(
               'introduced_on', (i.sent_at at time zone 'Asia/Kolkata')::date,
               'both_said_yes_at', i.mutual_at,
               'your_answer', (
                 select jsonb_build_object('answer', r.kind, 'your_note', r.note,
                          'reason_for_passing', r.pass_reason, 'at', r.responded_at)
                 from public.intro_responses r
                 where r.intro_id = i.id and r.user_id = p_user_id)) order by i.sent_at)
      from public.introductions i
      where p_user_id in (i.a_id, i.b_id) and i.sent_at is not null), '[]'::jsonb),
    'dates', coalesce((
      select jsonb_agg(jsonb_build_object(
               'introduced_on', (i.sent_at at time zone 'Asia/Kolkata')::date,
               'at', s.starts_at, 'venue', w.name, 'status', d.status,
               'you_cancelled', coalesce(d.cancelled_by = p_user_id, false)
                 or coalesce(d.account_closed_by = p_user_id, false),
               'check_ins', (
                 select coalesce(jsonb_agg(jsonb_build_object('due_at', c.due_at,
                          'answered_at', c.answered_at, 'answer', c.answer)
                          order by c.due_at), '[]'::jsonb)
                 from public.date_checkins c
                 where c.date_id = d.id and c.user_id = p_user_id),
               'your_feedback', (
                 select jsonb_build_object('showed_up', f.showed_up,
                          'meet_again', f.meet_again, 'matched_profile', f.matched_profile,
                          'felt_safe', f.felt_safe, 'comment', f.comment,
                          'no_show', f.no_show_outcome, 'at', f.created_at)
                 from public.feedback f
                 where f.date_id = d.id and f.user_id = p_user_id),
               'shared_with_a_friend', (
                 select coalesce(jsonb_agg(jsonb_build_object('at', l.created_at,
                          'expires_at', l.expires_at) order by l.created_at), '[]'::jsonb)
                 from public.share_links l
                 where l.date_id = d.id and l.user_id = p_user_id)) order by d.created_at)
      from public.dates d
      join public.introductions i on i.id = d.intro_id
      left join public.venue_slots s on s.id = d.slot_id
      left join public.venues w on w.id = s.venue_id
      where p_user_id in (i.a_id, i.b_id)), '[]'::jsonb),
    'messages_you_sent', coalesce((
      select jsonb_agg(jsonb_build_object('at', m.created_at, 'text', m.body,
               'held_for_review', m.held) order by m.created_at)
      from public.messages m where m.sender_id = p_user_id), '[]'::jsonb),
    'people_you_blocked', coalesce((
      select jsonb_agg(jsonb_build_object('at', b.created_at) order by b.created_at)
      from public.blocks b where b.blocker_id = p_user_id), '[]'::jsonb),
    -- Yours only. Reports about you are never listed: they would show who made them.
    'reports_you_made', coalesce((
      select jsonb_agg(jsonb_build_object('at', r.created_at, 'about', r.context_type,
               'category', r.category, 'what_you_wrote', r.details, 'status', r.status)
               order by r.created_at)
      from public.reports r where r.reporter_id = p_user_id), '[]'::jsonb));

  v_out := v_out || jsonb_build_object(
    'events', coalesce((
      select jsonb_agg(jsonb_build_object('title', e.title, 'starts_at', e.starts_at,
               'status', r.status, 'ticket_code', r.ticket_code,
               'reserved_at', r.created_at, 'checked_in_at', r.checked_in_at,
               'people_you_picked', (select count(*) from public.event_picks k
                 where k.event_id = e.id and k.picker_id = p_user_id)) order by e.starts_at)
      from public.event_rsvps r join public.events e on e.id = r.event_id
      where r.user_id = p_user_id), '[]'::jsonb),
    'communities', coalesce((
      select jsonb_agg(jsonb_build_object('name', n.name, 'code', m.code,
               'joined_at', m.attributed_at) order by m.attributed_at)
      from public.partner_members m join public.partners n on n.id = m.partner_id
      where m.user_id = p_user_id), '[]'::jsonb),
    'invites_you_made', coalesce((
      select jsonb_agg(jsonb_build_object('code', v.code, 'made_at', v.created_at,
               'expires_at', v.expires_at, 'used', v.redeemed_at is not null)
               order by v.created_at)
      from public.invites v where v.inviter_id = p_user_id), '[]'::jsonb),
    'waiting_list', (
      select jsonb_build_object('city', w.city_code, 'joined_at', w.created_at,
               'admitted_at', w.admitted_at, 'source', w.source)
      from public.waitlist w where w.phone_e164 = v_d.phone_e164),
    'payments', coalesce((
      select jsonb_agg(jsonb_build_object('for', y.purpose, 'amount_paise', y.amount_paise,
               'status', y.status, 'receipt_number', y.invoice_number, 'at', y.created_at,
               'refunds', (
                 select coalesce(jsonb_agg(jsonb_build_object('amount_paise', f.amount_paise,
                          'reason', f.reason, 'status', f.status, 'at', f.created_at)
                          order by f.created_at), '[]'::jsonb)
                 from public.refunds f where f.payment_id = y.id)) order by y.created_at)
      from public.payments y where y.user_id = p_user_id), '[]'::jsonb),
    'messages_to_support', coalesce((
      select jsonb_agg(jsonb_build_object('reference', q.reference, 'topic', q.topic,
               'message', q.message, 'sent_at', q.created_at, 'status', q.status,
               'replies', (
                 select coalesce(jsonb_agg(jsonb_build_object('text', a.text,
                          'at', a.created_at) order by a.created_at), '[]'::jsonb)
                 from public.support_replies a where a.request_id = q.id),
               'your_later_messages', (
                 select coalesce(jsonb_agg(jsonb_build_object('text', f.text,
                          'at', f.created_at) order by f.created_at), '[]'::jsonb)
                 from public.support_followups f where f.request_id = q.id))
               order by q.created_at)
      from public.support_requests q where q.user_id = p_user_id), '[]'::jsonb),
    'data_requests', coalesce((
      select jsonb_agg(jsonb_build_object('kind', x.kind, 'status', x.status,
               'requested_at', x.requested_at) order by x.requested_at)
      from public.data_requests x where x.user_id = p_user_id), '[]'::jsonb));
  return v_out;
end $function$;
