-- An approval releases only what the reviewer read. A change made while an item
-- waited kept its queue entry, so approving the old words released the new ones.

-- A safety team's claim on an entry follows it.
alter table public.moderation_escalations
  drop constraint moderation_escalations_queue_id_fkey,
  add constraint moderation_escalations_queue_id_fkey foreign key (queue_id)
    references public.moderation_queue(id) on update cascade on delete cascade;

-- A change gives the waiting entry a new number: it goes back to the queue, and
-- a decision on the old number is refused.
create function public.requeue_changed_content() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.moderation_queue m set id = gen_random_uuid()
  where m.status = 'pending' and m.item_id = new.id
    and ((tg_table_name = 'profile_prompts' and m.item_type = 'prompt')
      or (tg_table_name = 'profiles' and m.item_type = 'profile'
          and m.reason in ('edited_during_review', 'profile_text_edited')));
  return null;
end $$;

create trigger profile_prompts_requeue after update of prompt_id, answer
  on public.profile_prompts for each row
  when ((old.prompt_id, old.answer) is distinct from (new.prompt_id, new.answer))
  execute function public.requeue_changed_content();

create trigger profiles_requeue
  after update of first_name, job_title, company, education, religion, languages
  on public.profiles for each row
  when ((old.first_name, old.job_title, old.company, old.education, old.religion, old.languages)
        is distinct from
        (new.first_name, new.job_title, new.company, new.education, new.religion, new.languages))
  execute function public.requeue_changed_content();

-- The text changes of a profile that wait for someone, as one value.
create function public.profile_edit_mark(p_user_id uuid) returns text
language sql stable security definer set search_path = '' as $$
  select string_agg(m.id::text, ',' order by m.id) from public.moderation_queue m
  where m.item_type = 'profile' and m.item_id = p_user_id and m.status = 'pending'
    and m.reason in ('edited_during_review', 'profile_text_edited');
$$;

-- As before (0022).
CREATE OR REPLACE FUNCTION public.admin_moderate(queue_id uuid, decision text, reason text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_staff uuid := public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  v_item public.moderation_queue;
  v_status public.moderation_status;
  v_reason text := nullif(btrim(coalesce(admin_moderate.reason, '')), '');
  v_message public.messages;
  v_type text;
  v_item_id uuid;
begin
  if admin_moderate.decision is null or admin_moderate.decision not in ('approve', 'reject') then
    raise exception using errcode = 'P0001', message = 'invalid_decision',
      detail = 'Approve or reject.';
  end if;
  v_status := case admin_moderate.decision when 'approve' then 'approved' else 'rejected'
              end::public.moderation_status;

  -- The words before their queue entry, the order a change by the member takes
  -- them in. A change that got there first has given the entry a new number.
  select m.item_type, m.item_id into v_type, v_item_id from public.moderation_queue m
  where m.id = admin_moderate.queue_id;
  if v_type = 'prompt' then
    perform 1 from public.profile_prompts pp where pp.id = v_item_id for update;
  elsif v_type = 'profile' then
    perform 1 from public.profiles p where p.id = v_item_id for update;
  end if;
  select * into v_item from public.moderation_queue m
  where m.id = admin_moderate.queue_id for update;
  if v_item.id is null or v_item.status <> 'pending' then
    raise exception using errcode = 'P0001', message = 'not_pending',
      detail = 'This has been decided already, or changed since you read it.';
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
  elsif v_item.item_type = 'profile' and v_status = 'rejected' then
    -- An approved member goes back to "changes needed", and out of matching,
    -- until a reviewer approves them again. Dates already made stay.
    update public.profiles set onboarding_state = 'rejected', review_note = v_reason
    where id = v_item.user_id and onboarding_state in ('approved', 'active', 'paused');
    if found then
      perform public.enqueue_notification(v_item.user_id, 'profile_changes', '{}'::jsonb,
        'push');
    else
      update public.profiles set review_note = v_reason
      where id = v_item.user_id and onboarding_state not in ('banned', 'deleted');
    end if;
  elsif v_item.item_type = 'note' then
    -- A refused note is simply never shown; the yes stands.
    update public.intro_responses set note_moderation = v_status where id = v_item.item_id;
  elsif v_item.item_type = 'message' then
    if v_status = 'approved' then
      -- A held message is delivered now; the recipient hears it as an update.
      -- Not to someone who has blocked the sender in the meantime.
      update public.messages m set held = false, released_at = clock_timestamp()
      from public.conversations c
      where m.id = v_item.item_id and m.held and c.id = m.conversation_id
        and not public.pair_is_blocked(c.a_id, c.b_id)
      returning m.* into v_message;
      if v_message.id is not null and v_message.deleted_at is null
         and public.chat_is_open(v_message.conversation_id) then
        perform public.notify_new_message(v_message.conversation_id, v_message.id);
      end if;
    else
      -- Never delivered, or taken back out of the chat if it already was.
      update public.messages set held = true where id = v_item.item_id
      returning * into v_message;
    end if;
  end if;

  update public.moderation_queue
  set status = v_status, decided_by = v_staff, decided_at = now()
  where id = v_item.id;
  if v_status = 'rejected' and v_item.item_type in ('photo', 'prompt') then
    perform public.enqueue_notification(v_item.user_id, v_item.item_type || '_rejected',
      '{}'::jsonb, 'push');
  end if;
  if v_status = 'rejected' and v_message.id is not null then
    perform public.count_chat_strikes(v_message.sender_id, v_message.conversation_id);
  end if;
  perform public.audit('staff', 'moderation_' || admin_moderate.decision, v_item.item_type,
    v_item.item_id::text, jsonb_build_object('queue_id', v_item.id, 'reason', v_reason));
end $function$;

-- As before (0034), with the mark of what waits.
CREATE OR REPLACE FUNCTION public.admin_review_queue()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
        -- Sent back with the decision, so that an approval is of what was read.
        'edits', public.profile_edit_mark(p.id),
        'claim', public.claim_json('review', p.id)
      ) as item
      from public.profiles p
      where p.onboarding_state = 'profile_submitted' and p.id <> auth.uid()
      order by p.profile_submitted_at
      limit 50
    ) queue), '[]'::jsonb);
end $function$;

-- As before (0034). Approving says which text changes were read.
drop function public.admin_review_profile(uuid, text, text);

CREATE FUNCTION public.admin_review_profile(user_id uuid, decision text, reason text DEFAULT NULL::text, seen_edits text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
    if nullif(admin_review_profile.seen_edits, '')
         is distinct from public.profile_edit_mark(v_uid) then
      raise exception using errcode = 'P0001', message = 'changed',
        detail = 'They changed their profile while you were reading it. Read it again.';
    end if;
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
end $function$;
grant execute on function public.admin_review_profile(uuid, text, text, text) to authenticated;
