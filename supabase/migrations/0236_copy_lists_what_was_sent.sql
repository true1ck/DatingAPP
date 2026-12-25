-- The copy of one's data listed texts and emails that never went as sent.

-- As before (0233), listing under 'notifications' only what reached them.
create or replace function public.export_data(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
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
               'at', case when n.channel in ('sms', 'email') then n.sent_at
                          else coalesce(n.listed_at, n.scheduled_for) end,
               'read_at', n.read_at)
               -- A text names nobody, so its words can be given.
               || case when n.channel = 'sms' then jsonb_build_object('words', n.body)
                       else '{}'::jsonb end order by n.scheduled_for)
      from public.notifications n
      -- What reached them: a text or an email that went, and what the app lists.
      -- Not what is still waiting, or was dropped as overtaken or undelivered.
      where n.user_id = p_user_id
        and case when n.channel in ('sms', 'email')
                 then n.sent_at is not null and n.error is null
                 else coalesce(n.listed_at, n.scheduled_for) <= now() end), '[]'::jsonb));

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
               -- A block or a report ends a date without naming anyone on it:
               -- it is still the member's own doing, and their copy says so.
               'you_cancelled', coalesce(d.cancelled_by = p_user_id, false)
                 or coalesce(d.account_closed_by = p_user_id, false)
                 or (d.status = 'cancelled' and coalesce(d.cancel_kind = 'safety', false)
                     and d.cancel_reason is null
                     and (exists (select 1 from public.blocks b
                                  where b.blocker_id = p_user_id
                                    and b.blocked_id in (i.a_id, i.b_id)
                                    and b.created_at = d.cancelled_at)
                       or exists (select 1 from public.reports r
                                  where r.reporter_id = p_user_id
                                    and r.reported_id in (i.a_id, i.b_id)
                                    and r.created_at = d.cancelled_at))),
               'check_ins', (
                 select coalesce(jsonb_agg(jsonb_build_object('due_at', c.due_at,
                          'answered_at', c.answered_at, 'answer', c.answer)
                          order by c.due_at), '[]'::jsonb)
                 from public.date_checkins c
                 where c.date_id = d.id and c.user_id = p_user_id),
               'your_feedback', (
                 select case
                   -- An answer to "they didn't come".
                   when f.was_there is not null then jsonb_build_object('was_there', f.was_there,
                     'comment', f.comment, 'at', f.created_at)
                   else jsonb_build_object('showed_up', f.showed_up,
                     'meet_again', f.meet_again, 'matched_profile', f.matched_profile,
                     'felt_safe', f.felt_safe, 'comment', f.comment,
                     'no_show', f.no_show_outcome, 'at', f.created_at) end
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
      select jsonb_build_object(
               'city', (select c.name from public.cities c where c.code = w.city_code),
               'joined_at', w.created_at,
               'admitted_at', w.admitted_at, 'source', w.source)
      from public.waitlist w where w.phone_e164 = v_d.phone_e164),
    'payments', coalesce((
      select jsonb_agg(jsonb_build_object('for', y.purpose, 'amount_paise', y.amount_paise,
               'status', y.status, 'receipt_number', y.invoice_number, 'at', y.created_at,
               'refunds', (
                 select coalesce(jsonb_agg(jsonb_build_object('amount_paise', f.amount_paise,
                          -- The member may be the one it was done about.
                          'reason', case when f.reason = 'safety' then 'cancelled'
                                         else f.reason end,
                          'status', f.status, 'at', f.created_at)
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
      select jsonb_agg(jsonb_build_object('kind', x.kind,
               -- The request being answered is this file, not one still waiting.
               'status', case when x.kind = 'export' and x.status = 'processing'
                              then 'this_copy' else x.status end,
               'requested_at', x.requested_at) order by x.requested_at)
      from public.data_requests x where x.user_id = p_user_id), '[]'::jsonb));
  return v_out;
end $$;
