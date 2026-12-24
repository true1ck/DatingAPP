-- Profile review and identity checks: what a reviewer needs to see, a refusal
-- that is final, a way to hand someone to the safety team, and staff not working
-- on the same thing without knowing it.

---------------------------------------------------------------------------
-- Who is on it
---------------------------------------------------------------------------
create table public.staff_claims (
  kind text not null check (kind in ('review', 'verification', 'support')),
  item_id uuid not null,
  staff_id uuid not null references auth.users(id) on delete cascade,
  claimed_at timestamptz not null default now(),
  primary key (kind, item_id)
);
alter table public.staff_claims enable row level security;

-- A claim lapses after half an hour, so that nothing stays stuck.
create function public.claim_json(p_kind text, p_item_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('by', u.email, 'mine', c.staff_id = auth.uid(), 'at', c.claimed_at)
  from public.staff_claims c left join auth.users u on u.id = c.staff_id
  where c.kind = p_kind and c.item_id = p_item_id
    and c.claimed_at > now() - interval '30 minutes';
$$;

create function public.claimed_by_another(p_kind text, p_item_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.staff_claims c
                 where c.kind = p_kind and c.item_id = p_item_id and c.staff_id <> auth.uid()
                   and c.claimed_at > now() - interval '30 minutes');
$$;

---------------------------------------------------------------------------
-- A final refusal
---------------------------------------------------------------------------
alter table public.profiles add column rejected_final_at timestamptz;
comment on column public.profiles.rejected_final_at is
  'The profile was refused for good: it can''t be sent in again unless staff reopen it.';
grant select (rejected_final_at) on public.profiles to authenticated;

-- What a member writes after their first message, in the same thread.
create table public.support_followups (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.support_requests(id) on delete cascade,
  text text not null check (char_length(text) between 1 and 2000),
  created_at timestamptz not null default now()
);
create index support_followups_request_idx on public.support_followups (request_id, created_at);
alter table public.support_followups enable row level security;

-- What safety staff may open in the support inbox: anything about safety, and
-- what a member who is held back has written since (that is where appeals go).
create function public.support_is_safety_matter(p_request_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.support_requests q
    left join public.profiles p on p.id = q.user_id and p.onboarding_state <> 'deleted'
    where q.id = p_request_id
      and (q.topic = 'safety'
           or q.created_at >= p.suspended_at
           or q.created_at >= p.rejected_final_at
           or exists (select 1 from public.support_followups f
                      where f.request_id = q.id
                        and (f.created_at >= p.suspended_at
                             or f.created_at >= p.rejected_final_at))));
$$;

create function public.admin_claim(kind text, item_id uuid, take_over boolean default false)
returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_kind text := admin_claim.kind;
  v_item uuid := admin_claim.item_id;
  v_staff uuid;
  v_open boolean;
begin
  v_staff := public.require_staff(case v_kind
    when 'review' then array['owner', 'reviewer']
    when 'verification' then array['owner', 'safety']
    else array['owner', 'support', 'safety'] end::public.staff_role[]);
  v_open := case v_kind
    when 'review' then exists (select 1 from public.profiles p
      where p.id = v_item and p.onboarding_state = 'profile_submitted')
    when 'verification' then exists (select 1 from public.verifications v
      where v.id = v_item and v.status = 'pending' and v.step = 'call')
    when 'support' then exists (select 1 from public.support_requests q
      where q.id = v_item and q.status = 'open'
        and (public.is_staff(array['owner', 'support']::public.staff_role[])
             or public.support_is_safety_matter(q.id)))
    else false end;
  if not v_open then
    raise exception using errcode = 'P0001', message = 'not_pending',
      detail = 'This is no longer waiting.';
  end if;
  insert into public.staff_claims as c (kind, item_id, staff_id)
  values (v_kind, v_item, v_staff)
  on conflict (kind, item_id) do update set staff_id = v_staff, claimed_at = now()
  where c.staff_id = v_staff or c.claimed_at <= now() - interval '30 minutes'
    or coalesce(admin_claim.take_over, false);
  return public.claim_json(v_kind, v_item);
end $$;
grant execute on function public.admin_claim(text, uuid, boolean) to authenticated;

---------------------------------------------------------------------------
-- The review queue
---------------------------------------------------------------------------
create or replace function public.admin_review_queue() returns jsonb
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
        'intent', p.intent,
        'height_cm', p.height_cm,
        'languages', p.languages,
        'submitted_at', p.profile_submitted_at,
        'legal_initial', (select left(d.legal_name, 1) from public.private_details d
                          where d.user_id = p.id),
        'verification', (
          select jsonb_build_object('status', v.status, 'liveness_passed', v.liveness_passed,
            -- A check by video call records no comparison: the names are compared
            -- here, and the face was confirmed by whoever made the call.
            'name_match', coalesce(v.name_match, (
              select starts_with(lower(btrim(d.legal_name)), lower(btrim(p.first_name)))
              from public.private_details d
              where d.user_id = p.id and v.status = 'passed')),
            'face_match_score', v.face_match_score,
            'checked_by_call', v.reviewed_by is not null,
            'checked_by', (select u.email from auth.users u where u.id = v.reviewed_by),
            'selfie', v.selfie_at is not null and v.selfie_deleted_at is null)
          from public.verifications v where v.user_id = p.id
          order by v.created_at desc limit 1),
        'interview', coalesce((
          select jsonb_agg(jsonb_build_object('question', q.question, 'answer', a.written)
                 order by q.sort, q.id)
          from public.interview_answers a
          join public.interview_questions q on q.id = a.question_id
          where a.user_id = p.id and a.written is not null), '[]'::jsonb),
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
          where m.user_id = p.id and m.status = 'pending'), '[]'::jsonb),
        'with_safety', public.profile_is_with_safety(p.id),
        'claim', public.claim_json('review', p.id)
      ) as item
      from public.profiles p
      where p.onboarding_state = 'profile_submitted' and p.id <> auth.uid()
      order by p.profile_submitted_at
      limit 50
    ) queue), '[]'::jsonb);
end $$;

-- A reviewer has passed this person to the safety team and they haven't finished.
create function public.profile_is_with_safety(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.reports r
                 where r.reported_id = p_user_id and r.reporter_id is null
                   and r.context_type = 'profile' and r.status in ('open', 'in_review'));
$$;

---------------------------------------------------------------------------
-- The selfie, beside the photos
---------------------------------------------------------------------------
-- Whether this object is the selfie of someone whose profile is being read now.
create function public.selfie_under_review(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.is_staff(array['owner', 'reviewer']::public.staff_role[]) and exists (
    select 1 from public.verifications v
    join public.profiles p on p.id = v.user_id
    where p.onboarding_state = 'profile_submitted' and p.id <> auth.uid()
      and v.selfie_at is not null and v.selfie_deleted_at is null
      and p_name = v.user_id::text || '/' || v.id::text || '.jpg');
$$;
grant execute on function public.selfie_under_review(text) to authenticated;
create policy selfies_review_read on storage.objects for select to authenticated
  using (bucket_id = 'selfies' and public.selfie_under_review(name));

-- Where the selfie is, and a record that it was looked at.
create function public.admin_review_selfie(user_id uuid) returns text
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  v_uid uuid := admin_review_selfie.user_id;
  v_path text;
begin
  select v.user_id::text || '/' || v.id::text || '.jpg' into v_path
  from public.verifications v join public.profiles p on p.id = v.user_id
  where v.user_id = v_uid and v.user_id <> v_staff
    and p.onboarding_state = 'profile_submitted'
    and v.selfie_at is not null and v.selfie_deleted_at is null
  order by v.created_at desc limit 1;
  if v_path is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No selfie to show.';
  end if;
  perform public.audit('staff', 'selfie_viewed', 'profile', v_uid::text);
  return v_path;
end $$;
grant execute on function public.admin_review_selfie(uuid) to authenticated;

---------------------------------------------------------------------------
-- Decisions
---------------------------------------------------------------------------
-- Who decided a profile, for the reviewer who was about to.
create function public.admin_review_decided(user_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare v_uid uuid := admin_review_decided.user_id;
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  return (
    select jsonb_build_object('first_name', p.first_name,
      'decision', substr(a.action, length('profile_') + 1),
      'by', u.email, 'mine', a.actor_id = auth.uid(), 'at', a.created_at)
    from public.profiles p
    join public.audit_log a on a.target_id = p.id::text
      and a.action in ('profile_approve', 'profile_reject', 'profile_request_changes')
    left join auth.users u on u.id = a.actor_id
    where p.id = v_uid
    order by a.id desc limit 1);
end $$;
grant execute on function public.admin_review_decided(uuid) to authenticated;

-- "Request changes" lets the person send their profile in again. "Reject" is
-- final: only a reopening, after they write in, lets them.
create or replace function public.admin_review_profile(
  user_id uuid, decision text, reason text default null
) returns jsonb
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
    if public.profile_is_with_safety(v_uid) then
      raise exception using errcode = 'P0001', message = 'with_safety',
        detail = 'The safety team is looking at this person. Approve after they have finished.';
    end if;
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
    update public.profiles set onboarding_state = v_state, review_note = v_reason,
      rejected_final_at = case when v_decision = 'reject' then now() end
    where id = v_uid;
    if v_decision = 'reject' then
      perform public.enqueue_notification(v_uid, 'staff_message', jsonb_build_object('text',
        'We can''t accept your profile. If you think we''ve got this wrong, write to us '
        || 'from the app.'), 'push');
    else
      perform public.enqueue_notification(v_uid, 'profile_changes', '{}'::jsonb, 'push');
    end if;
  else
    raise exception using errcode = 'P0001', message = 'invalid_decision',
      detail = 'Approve, reject or request changes.';
  end if;

  delete from public.staff_claims c where c.kind = 'review' and c.item_id = v_uid;
  perform public.audit('staff', 'profile_' || v_decision, 'profile', v_uid::text,
    jsonb_build_object('before', v_p.onboarding_state, 'after', v_state, 'reason', v_reason));
  return jsonb_build_object('state', v_state);
end $$;

create or replace function public.submit_profile() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_consented_member();
  v_state public.onboarding_state;
  v_final timestamptz;
  v_auto boolean := public.cfg('photo_auto_moderation') = 'true'::jsonb;
  v_usable int;
  v_approved int;
begin
  select onboarding_state, rejected_final_at into v_state, v_final
  from public.profiles where id = v_uid for update;
  if v_state in ('phone_verified', 'id_verified') then
    raise exception using errcode = 'P0001', message = 'wrong_step',
      detail = 'Finish the earlier steps first.';
  elsif v_state not in ('interview_done', 'rejected') then
    return jsonb_build_object('state', v_state);
  elsif v_final is not null then
    raise exception using errcode = 'P0001', message = 'profile_refused',
      detail = 'We can''t accept this profile. If you think that''s wrong, write to us.';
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

create function public.admin_reopen_profile(user_id uuid, note text) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_uid uuid := admin_reopen_profile.user_id;
  v_note text := nullif(btrim(coalesce(admin_reopen_profile.note, '')), '');
begin
  if v_uid = v_staff then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Someone else has to reopen your own profile.';
  elsif v_note is null or char_length(v_note) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 500 characters.';
  end if;
  update public.profiles p set rejected_final_at = null
  where p.id = v_uid and p.rejected_final_at is not null;
  if not found then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'This profile hasn''t been refused.';
  end if;
  perform public.enqueue_notification(v_uid, 'staff_message', jsonb_build_object('text',
    'We''ve looked again. You can change your profile and send it in once more.'), 'push');
  perform public.audit('staff', 'profile_reopened', 'profile', v_uid::text,
    jsonb_build_object('note', v_note));
end $$;
grant execute on function public.admin_reopen_profile(uuid, text) to authenticated;

-- A reviewer's concern goes to the safety queue, which decides about the person.
create function public.admin_review_flag(user_id uuid, category text, note text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  v_uid uuid := admin_review_flag.user_id;
  v_category text := admin_review_flag.category;
  v_note text := nullif(btrim(coalesce(admin_review_flag.note, '')), '');
  v_id uuid;
begin
  if v_uid = v_staff then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Someone else has to report you.';
  elsif v_category is null or v_category not in ('fake', 'underage', 'harassment', 'scam',
       'safety', 'inappropriate', 'other') then
    raise exception using errcode = 'P0001', message = 'invalid_category',
      detail = 'Choose what worries you.';
  elsif v_note is null or char_length(v_note) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 500 characters.';
  end if;
  perform 1 from public.profiles p
  where p.id = v_uid and p.onboarding_state not in ('banned', 'deleted') for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  elsif public.profile_is_with_safety(v_uid) then
    raise exception using errcode = 'P0001', message = 'already_sent',
      detail = 'The safety team already has this one.';
  end if;
  v_id := public.file_report(null, v_uid, 'profile', v_uid, v_category, v_note,
    case when v_category = 'underage' then 'p0'
         when v_category in ('safety', 'harassment', 'scam', 'fake') then 'p1'
         else 'p2' end::public.report_priority);
  perform public.audit('staff', 'profile_sent_to_safety', 'profile', v_uid::text,
    jsonb_build_object('report_id', v_id, 'category', v_category, 'note', v_note));
  return jsonb_build_object('report_id', v_id);
end $$;
grant execute on function public.admin_review_flag(uuid, text, text) to authenticated;

-- Refused profiles are listed with the suspended and banned, where their
-- appeals arrive.
create or replace function public.admin_restricted_members() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_out jsonb;
begin
  perform public.require_staff(array['owner', 'safety']::public.staff_role[]);
  select jsonb_agg(jsonb_build_object(
      'user_id', p.id,
      'first_name', nullif(btrim(p.first_name), ''),
      'phone_e164', d.phone_e164,
      'status', case when p.onboarding_state = 'banned' then 'banned'
                     when p.suspended_at is not null then 'suspended'
                     else 'rejected' end,
      'since', coalesce(p.suspended_at, p.rejected_final_at),
      'reason', coalesce(p.suspend_reason, p.review_note),
      'by', (select jsonb_build_object('id', u.id, 'email', u.email)
             from auth.users u
             where u.id = coalesce(p.suspended_by, (
               select a.actor_id from public.audit_log a
               where a.target_id = p.id::text and a.action = 'profile_reject'
               order by a.id desc limit 1))),
      'history', coalesce((
        select jsonb_agg(jsonb_build_object('action', a.action, 'at', a.created_at,
                 'by', u.email,
                 'reason', coalesce(a.meta ->> 'reason', a.meta ->> 'note')) order by a.id desc)
        from public.audit_log a
        left join auth.users u on u.id = a.actor_id
        where a.target_id = p.id::text
          and a.action in ('member_banned', 'member_unbanned', 'member_suspended',
                           'member_unsuspended', 'profile_reject', 'profile_reopened')),
        '[]'::jsonb),
      -- What they have written to support since: that is where appeals arrive.
      'appeals', coalesce((
        select jsonb_agg(jsonb_build_object('request_id', s.id, 'reference', s.reference,
                 'topic', s.topic, 'message', s.message, 'status', s.status,
                 'created_at', s.created_at,
                 'replies', coalesce((
                   select jsonb_agg(jsonb_build_object('from', r.sender, 'text', r.text,
                            'at', r.created_at) order by r.created_at)
                   from (select 'mila' as sender, a.text, a.created_at
                         from public.support_replies a where a.request_id = s.id
                         union all
                         select 'member', f.text, f.created_at
                         from public.support_followups f where f.request_id = s.id) r),
                   '[]'::jsonb))
               order by s.created_at desc)
        from public.support_requests s
        where s.user_id = p.id
          and (s.created_at >= coalesce(p.suspended_at, p.rejected_final_at)
               or exists (select 1 from public.support_followups f where f.request_id = s.id
                          and f.created_at >= coalesce(p.suspended_at, p.rejected_final_at)))),
        '[]'::jsonb))
    order by coalesce(p.suspended_at, p.rejected_final_at) desc, p.id)
  into v_out
  from public.profiles p
  left join public.private_details d on d.user_id = p.id
  where (p.onboarding_state = 'banned' or p.suspended_at is not null
         or (p.rejected_final_at is not null and p.onboarding_state = 'rejected'))
    and p.onboarding_state <> 'deleted';
  perform public.audit('staff', 'restricted_list_viewed', 'profile', null);
  return coalesce(v_out, '[]'::jsonb);
end $$;

---------------------------------------------------------------------------
-- Identity checks by video call
---------------------------------------------------------------------------
alter table public.verifications
  add column call_note_by uuid references auth.users(id) on delete set null,
  add column doc_gender text check (doc_gender in ('woman', 'man'));

create or replace function public.admin_verification_queue() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_queue jsonb;
begin
  select jsonb_agg(jsonb_build_object(
           'verification_id', v.id, 'user_id', v.user_id,
           'first_name', nullif(btrim(p.first_name), ''),
           'phone_e164', d.phone_e164, 'provider', v.provider, 'step', v.step,
           'selfie_path', case when v.selfie_at is not null and v.selfie_deleted_at is null
                               then v.user_id::text || '/' || v.id::text || '.jpg' end,
           'attempts', v.attempts, 'failure_reason', v.failure_reason,
           'waiting_since', coalesce(v.selfie_at, v.created_at),
           'missed_calls', v.missed_calls, 'last_call_at', v.last_call_at,
           'call_note', v.call_note,
           'call_note_by', (select u.email from auth.users u where u.id = v.call_note_by),
           'claim', public.claim_json('verification', v.id),
           'call_window', public.cfg('verification_call_window'))
         order by coalesce(v.selfie_at, v.created_at), v.id)
  into v_queue
  from public.verifications v
  join public.profiles p on p.id = v.user_id
    and p.onboarding_state not in ('banned', 'deleted')
  left join public.private_details d on d.user_id = v.user_id
  where v.status = 'pending' and v.step = 'call' and v.user_id <> v_staff;
  if v_queue is not null then
    perform public.audit('staff', 'verification_queue_read', 'verification', null,
      jsonb_build_object(
        'checks', (select jsonb_agg(x -> 'verification_id')
                   from jsonb_array_elements(v_queue) x),
        'selfies', (select count(*) from jsonb_array_elements(v_queue) x
                    where x ->> 'selfie_path' is not null)));
  end if;
  return coalesce(v_queue, '[]'::jsonb);
end $$;

create or replace function public.admin_verification_missed(
  verification_id uuid, note text default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_note text := nullif(btrim(coalesce(admin_verification_missed.note, '')), '');
  v_v public.verifications;
begin
  select * into v_v from public.verifications v
  where v.id = admin_verification_missed.verification_id for update;
  if v_v.id is null or v_v.status <> 'pending' or v_v.step <> 'call' then
    raise exception using errcode = 'P0001', message = 'not_pending',
      detail = 'This check isn''t waiting for a call.';
  elsif v_v.user_id = v_staff then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Someone else has to check you.';
  elsif char_length(v_note) > 500 then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = 'Keep it under 500 characters.';
  elsif public.claimed_by_another('verification', v_v.id) then
    raise exception using errcode = 'P0001', message = 'already_claimed',
      detail = 'A colleague is calling this person. Take it over only if they aren''t.';
  elsif v_v.last_call_at > now() - interval '3 minutes' then
    raise exception using errcode = 'P0001', message = 'just_recorded',
      detail = 'A missed call was recorded a moment ago.';
  end if;
  update public.verifications v
  set missed_calls = v.missed_calls + 1, last_call_at = now(),
      call_note = coalesce(v_note, v.call_note),
      call_note_by = case when v_note is null then v.call_note_by else v_staff end
  where v.id = v_v.id
  returning * into v_v;
  -- The call is over: a colleague may try later.
  delete from public.staff_claims c where c.kind = 'verification' and c.item_id = v_v.id;
  perform public.audit('staff', 'verification_call_missed', 'profile', v_v.user_id::text,
    jsonb_build_object('verification_id', v_v.id));
  return jsonb_build_object('missed_calls', v_v.missed_calls, 'last_call_at', v_v.last_call_at);
end $$;

drop function public.admin_verify_member(uuid, text, date, text, text, text, boolean, text);
create function public.admin_verify_member(
  verification_id uuid, decision text, dob date default null, legal_name text default null,
  doc_kind text default null, doc_last4 text default null, face_matches boolean default null,
  reason text default null, doc_gender text default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_decision text := admin_verify_member.decision;
  v_dob date := admin_verify_member.dob;
  v_name text := nullif(btrim(coalesce(admin_verify_member.legal_name, '')), '');
  v_last4 text := nullif(btrim(coalesce(admin_verify_member.doc_last4, '')), '');
  v_kind text := admin_verify_member.doc_kind;
  v_gender text := nullif(admin_verify_member.doc_gender, '');
  v_reason text := nullif(btrim(coalesce(admin_verify_member.reason, '')), '');
  v_underage boolean;
  v_pass boolean;
  v_v public.verifications;
  v_first text;
  v_result jsonb;
begin
  if v_decision is null or v_decision not in ('pass', 'fail') then
    raise exception using errcode = 'P0001', message = 'invalid_decision',
      detail = 'Pass or fail.';
  end if;
  select * into v_v from public.verifications v
  where v.id = admin_verify_member.verification_id for update;
  if v_v.id is null or v_v.status <> 'pending' or v_v.step <> 'call' then
    raise exception using errcode = 'P0001', message = 'not_pending',
      detail = 'This check isn''t waiting for a call.';
  elsif v_v.user_id = v_staff then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Someone else has to check you.';
  elsif public.claimed_by_another('verification', v_v.id) then
    raise exception using errcode = 'P0001', message = 'already_claimed',
      detail = 'A colleague is calling this person. Take it over only if they aren''t.';
  end if;

  if v_dob > (now() at time zone 'Asia/Kolkata')::date or v_dob < date '1900-01-01' then
    raise exception using errcode = 'P0001', message = 'dob_required',
      detail = 'Enter the date of birth on the ID.';
  end if;
  -- Under age whichever button was pressed.
  v_underage := v_dob is not null and v_dob > ((now() at time zone 'Asia/Kolkata')::date
    - make_interval(years => (public.cfg('min_join_age') #>> '{}')::int))::date;

  if v_decision = 'pass' and not v_underage then
    if v_dob is null then
      raise exception using errcode = 'P0001', message = 'dob_required',
        detail = 'Enter the date of birth on the ID.';
    elsif v_kind is null
          or v_kind not in ('aadhaar', 'pan', 'passport', 'driving_licence', 'voter_id') then
      raise exception using errcode = 'P0001', message = 'doc_required',
        detail = 'Choose the kind of ID.';
    elsif v_last4 is null or v_last4 !~ '^[A-Za-z0-9]{4}$' then
      raise exception using errcode = 'P0001', message = 'last4_only',
        detail = 'Enter only the last four characters of the ID number.';
    elsif admin_verify_member.face_matches is not true then
      raise exception using errcode = 'P0001', message = 'face_required',
        detail = 'Confirm that the face matches, or fail the check.';
    end if;
  elsif not v_underage and (v_reason is null or char_length(v_reason) not between 5 and 500) then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 500 characters.';
  end if;
  -- An ID that says neither, or nothing, is left blank and compared with nothing.
  if v_gender not in ('woman', 'man') then
    v_gender := null;
  end if;

  v_pass := v_decision = 'pass' or v_underage;
  -- Not asked for yet on a first check: then there is nothing to compare.
  select nullif(btrim(p.first_name), '') into v_first from public.profiles p
  where p.id = v_v.user_id;
  update public.verifications v set reviewed_by = v_staff, review_note = v_reason,
    doc_kind = case when v_pass and not v_underage then v_kind end,
    doc_gender = case when v_pass and not v_underage then v_gender end
  where v.id = v_v.id;

  v_result := public.apply_verification_result(
    v_v.provider_ref, v_pass, v_pass, null,
    case when v_pass and v_name is not null and v_first is not null
         then starts_with(lower(v_name), lower(v_first)) end,
    v_dob, case when v_pass then v_last4 end, case when v_pass then v_name end,
    case when v_pass then v_gender end,
    case when not v_pass
         then case when admin_verify_member.face_matches is false then 'face_mismatch'
                   else 'other' end end);

  delete from public.staff_claims c where c.kind = 'verification' and c.item_id = v_v.id;
  perform public.audit('staff',
    case v_result ->> 'outcome' when 'passed' then 'member_verified'
                                else 'verification_refused' end,
    'profile', v_v.user_id::text,
    jsonb_build_object('verification_id', v_v.id, 'outcome', v_result ->> 'outcome'));

  if v_result ->> 'outcome' = 'underage' then
    -- Closed now; member-access blocks the number and erases the account.
    update public.profiles p set onboarding_state = 'deleted' where p.id = v_v.user_id;
    delete from auth.sessions s where s.user_id = v_v.user_id;
    perform public.queue_access_change(v_v.user_id, 'erase_underage');
    return jsonb_build_object('status', 'failed', 'state', 'removed');
  end if;
  return jsonb_build_object('status', v_result ->> 'outcome',
    'state', (select p.onboarding_state from public.profiles p where p.id = v_v.user_id));
end $$;
grant execute on function public.admin_verify_member(
  uuid, text, date, text, text, text, boolean, text, text) to authenticated;

-- Gender is asked for after the check, so it is compared when the profile is
-- sent in.
create function public.flag_gender_mismatch() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.gender::text in ('woman', 'man') and exists (
      select 1 from (
        select v.doc_gender from public.verifications v
        where v.user_id = new.id and v.status = 'passed'
        order by v.created_at desc limit 1) latest
      where latest.doc_gender <> new.gender::text) then
    perform public.queue_for_review('profile', new.id, new.id, 'gender_mismatch');
  end if;
  return null;
end $$;
create trigger profiles_gender_check after update of onboarding_state on public.profiles
  for each row when (new.onboarding_state = 'profile_submitted'
                     and old.onboarding_state is distinct from new.onboarding_state)
  execute function public.flag_gender_mismatch();

---------------------------------------------------------------------------
-- Edits and flags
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
        'age', date_part('year', age(p.birth_date))::int,
        'city_code', p.city_code,
        'main_photo_path', (select ph.storage_path from public.photos ph
                            where ph.user_id = m.user_id and ph.moderation <> 'rejected'
                            order by ph.position limit 1),
        'other_first_name', (
          select o.first_name from public.messages x
          join public.conversations c on c.id = x.conversation_id
          join public.profiles o
            on o.id = case when c.a_id = x.sender_id then c.b_id else c.a_id end
          where m.item_type = 'message' and x.id = m.item_id),
        -- What count_chat_strikes counts.
        'refused_30d', (
          select count(*) from public.moderation_queue q
          where q.item_type = 'message' and q.user_id = m.user_id and q.status = 'rejected'
            and q.decided_by is not null and q.decided_at > now() - interval '30 days'),
        'photo_path', (select ph.storage_path from public.photos ph
                       where m.item_type = 'photo' and ph.id = m.item_id),
        'photos', (select jsonb_agg(jsonb_build_object('photo_id', ph.id,
                            'storage_path', ph.storage_path, 'position', ph.position,
                            'moderation', ph.moderation) order by ph.position)
                   from public.photos ph
                   where m.item_type = 'profile' and ph.user_id = m.user_id),
        'prompt_answer', (select pp.answer from public.profile_prompts pp
                          where m.item_type = 'prompt' and pp.id = m.item_id),
        'note_text', (select r.note from public.intro_responses r
                      where m.item_type = 'note' and r.id = m.item_id),
        'message_text', (select x.body from public.messages x
                         where m.item_type = 'message' and x.id = m.item_id),
        -- The few messages before it, so it can be judged fairly.
        'message_context', (
          select jsonb_agg(jsonb_build_object(
              'from', case when c.sender_id = t.sender_id then 'sender' else 'other' end,
              'body', c.body, 'created_at', c.created_at, 'held', c.held)
            order by c.created_at)
          from public.messages t
          cross join lateral (
            select y.sender_id, y.body, y.created_at, y.held from public.messages y
            where y.conversation_id = t.conversation_id and y.created_at < t.created_at
              and y.deleted_at is null
            order by y.created_at desc limit 5) c
          where m.item_type = 'message' and t.id = m.item_id)
      ) as item
      from public.moderation_queue m
      join public.profiles p on p.id = m.user_id
      where m.status = 'pending' and p.onboarding_state <> 'profile_submitted'
        and m.user_id <> auth.uid()
      order by m.created_at
      limit 100
    ) queue), '[]'::jsonb);
end $$;

---------------------------------------------------------------------------
-- A member's copy of their data says what was recorded from the ID, and
-- holds everything they wrote to support
---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.export_data(p_user_id uuid)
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
      'submitted_at', v_p.profile_submitted_at, 'note_from_our_reviewers', v_p.review_note),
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
               'you_cancelled', coalesce(d.cancelled_by = p_user_id, false),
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
