-- Support answers members but does not open reports: nothing it reads says when
-- one was made. And "safety" as the reason of a refund is for those who work
-- safety: not for support, and not for the member.

---------------------------------------------------------------------------
-- What support reads
---------------------------------------------------------------------------

-- As before (0222), without the time of a report, or of a cancellation for
-- safety, for staff who don't work safety.
create or replace function public.admin_member(user_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := admin_member.user_id;
  v_p public.profiles;
  v_safety boolean;
  v_all_support boolean;
begin
  perform public.require_staff(array['owner', 'support', 'safety']::public.staff_role[]);
  select * into v_p from public.profiles p where p.id = v_uid;
  if v_p.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  end if;
  v_safety := public.is_staff(array['owner', 'safety']::public.staff_role[]);
  v_all_support := public.is_staff(array['owner', 'support']::public.staff_role[]);
  perform public.audit('staff', 'member_viewed', 'profile', v_uid::text);
  return jsonb_build_object(
    'profile', jsonb_build_object(
      'id', v_p.id, 'first_name', nullif(btrim(v_p.first_name), ''),
      'age', date_part('year', age(v_p.birth_date))::int, 'gender', v_p.gender,
      'city_code', v_p.city_code,
      'area', (select a.name from public.areas a where a.id = v_p.area_id),
      'intent', v_p.intent, 'job_title', v_p.job_title, 'company', v_p.company,
      'education', v_p.education,
      'photos', coalesce((select jsonb_agg(jsonb_build_object('path', ph.storage_path,
                    'moderation', ph.moderation) order by ph.position)
                  from public.photos ph where ph.user_id = v_uid), '[]'::jsonb),
      'prompts', coalesce((select jsonb_agg(jsonb_build_object('question', q.question,
                     'answer', pp.answer) order by pp.position)
                   from public.profile_prompts pp join public.prompts q on q.id = pp.prompt_id
                   where pp.user_id = v_uid), '[]'::jsonb)),
    'account', (
      select jsonb_build_object('phone_e164', d.phone_e164, 'email', d.email,
        'created_at', v_p.created_at, 'last_active_at', v_p.last_active_at,
        'state', v_p.onboarding_state, 'suspended_at', v_p.suspended_at,
        -- Safety's own words.
        'suspend_reason', case when v_safety then v_p.suspend_reason end,
        'reliability', v_p.reliability,
        'cooldown_until', v_p.cooldown_until, 'is_test', v_p.is_test,
        'rejected_final_at', v_p.rejected_final_at, 'review_note', v_p.review_note,
        'erase_after', v_p.erase_after,
        -- Under way: nothing the member does stops it.
        'erasing', v_p.erasing_at is not null,
        -- Waiting on a safety case, or a date of theirs under way.
        'erasure_held', v_p.erase_after is not null and public.erasure_is_held(v_uid),
        'closed_underage', v_p.onboarding_state = 'deleted' and exists (
          select 1 from public.audit_log l where l.target_id = v_uid::text
            and (l.action in ('closed_as_underage', 'underage_refused')
              or (l.action = 'verification_refused' and l.meta ->> 'outcome' = 'underage'))),
        'deletion_days', (public.cfg('hard_delete_after_days') #>> '{}')::int)
      from (select 1) one left join public.private_details d on d.user_id = v_uid),
    'verification', (
      select jsonb_build_object('status', v.status, 'provider', v.provider,
        'completed_at', v.completed_at,
        'doc_last4', (select d.doc_last4 from public.private_details d where d.user_id = v_uid))
      from public.verifications v where v.user_id = v_uid
      order by v.created_at desc limit 1),
    'intros', coalesce((
      select jsonb_agg(x.item order by x.at desc) from (
        select coalesce(i.sent_at, i.created_at) as at, jsonb_build_object(
          'intro_id', i.id, 'status', i.status, 'sent_at', i.sent_at,
          'with', jsonb_build_object('id', o.id,
            'first_name', nullif(btrim(o.first_name), ''))) as item
        from public.introductions i
        join public.profiles o on o.id = case when i.a_id = v_uid then i.b_id else i.a_id end
        where v_uid in (i.a_id, i.b_id)
        order by 1 desc limit 50) x), '[]'::jsonb),
    'dates', coalesce((
      select jsonb_agg(x.item order by x.at desc) from (
        select d.created_at as at, jsonb_build_object(
          'date_id', d.id, 'status', d.status, 'starts_at', s.starts_at, 'venue_name', v.name,
          -- "Safety" beside a name, and a report about them, is the reporter.
          'cancel_kind', case when v_safety or d.cancel_kind is distinct from 'safety'
                              then d.cancel_kind end,
          'cancelled_at', case when v_safety or d.cancel_kind is distinct from 'safety'
                               then d.cancelled_at end,
          -- Whose account was closed, where that is why.
          'closed_account', case when d.cancel_kind = 'account' then
              case when d.account_closed_by = v_uid then 'theirs' else 'other' end end,
          -- The member who cancelled it, or what staff wrote when they did.
          'cancelled_by', (select jsonb_build_object('id', c.id,
                             'first_name', nullif(btrim(c.first_name), ''))
                           from public.profiles c where c.id = d.cancelled_by),
          'cancel_note', case when v_safety or not exists (
                             select 1 from public.reports r
                             where r.reported_id in (i.a_id, i.b_id)) then
                           (select l.meta ->> 'note' from public.audit_log l
                            where l.target_id = d.id::text and l.action = 'date_cancelled'
                            order by l.id desc limit 1) end,
          'with', jsonb_build_object('id', o.id,
            'first_name', nullif(btrim(o.first_name), ''))) as item
        from public.introductions i
        join public.dates d on d.intro_id = i.id
        join public.profiles o on o.id = case when i.a_id = v_uid then i.b_id else i.a_id end
        left join public.venue_slots s on s.id = d.slot_id
        left join public.venues v on v.id = s.venue_id
        where v_uid in (i.a_id, i.b_id)
        order by d.created_at desc limit 50) x), '[]'::jsonb),
    'payments', coalesce((
      select jsonb_agg(jsonb_build_object('payment_id', y.id, 'date_id', y.date_id,
               'purpose', y.purpose, 'amount_paise', y.amount_paise, 'status', y.status,
               'created_at', y.created_at) order by y.created_at desc)
      from public.payments y where y.user_id = v_uid), '[]'::jsonb),
    'reports_by', coalesce((
      select jsonb_agg(jsonb_build_object('id', r.id, 'reported_id', r.reported_id,
               'category', r.category, 'priority', r.priority, 'status', r.status,
               'created_at', r.created_at) order by r.created_at desc)
      from public.reports r where r.reporter_id = v_uid and v_safety), '[]'::jsonb),
    'reports_about', coalesce((
      select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', r.id,
               'reporter_id', case when v_safety then r.reporter_id end,
               'category', r.category, 'priority', r.priority, 'status', r.status,
               'created_at', case when v_safety then r.created_at end,
               -- The decision alone, without the note.
               'resolution', case when v_safety then r.resolution
                                  else split_part(r.resolution, ':', 1) end))
               order by r.created_at desc)
      from public.reports r where r.reported_id = v_uid), '[]'::jsonb),
    -- Missed check-ins and calls for help on their dates, theirs or the other's.
    'incidents', coalesce((
      select jsonb_agg(
               case when v_safety then public.incident_record(c.id)
                    else public.incident_record(c.id) - 'note' end
               order by c.escalated_at desc)
      from public.date_checkins c
      join public.dates d on d.id = c.date_id
      join public.introductions i on i.id = d.intro_id
      where v_uid in (i.a_id, i.b_id) and c.escalated_at is not null
        -- That the other person asked for help is for safety.
        and (v_safety or c.user_id = v_uid)), '[]'::jsonb),
    -- What the other person on a date said about them not turning up.
    'no_shows', coalesce((
      select jsonb_agg(jsonb_build_object('date_id', f.date_id,
               'outcome', f.no_show_outcome, 'at', f.created_at,
               'by', jsonb_build_object('id', o.id,
                 'first_name', nullif(btrim(o.first_name), '')))
               order by f.created_at desc)
      from public.feedback f
      join public.dates d on d.id = f.date_id
      join public.introductions i on i.id = d.intro_id
      join public.profiles o on o.id = f.user_id
      where v_uid in (i.a_id, i.b_id) and f.user_id <> v_uid
        and f.no_show_outcome is not null), '[]'::jsonb),
    'support', coalesce((
      select jsonb_agg(public.support_item(q.id) order by q.created_at desc)
      from public.support_requests q
      where q.user_id = v_uid
        and (v_all_support or public.support_is_safety_matter(q.id))), '[]'::jsonb),
    'audit', coalesce((
      select jsonb_agg(x.item order by x.at desc, x.id desc) from (
        select e.at, e.id, jsonb_strip_nulls(jsonb_build_object('at', e.at, 'action', e.action,
          'actor_kind', e.actor_kind, 'actor_id', e.actor_id,
          -- What was written goes only to those who work safety, except where
          -- it was written by support, for the member, or about a plain
          -- cancellation.
          'meta', case
            when v_safety or e.open_text then e.meta
            else e.meta - array['reason', 'note', 'text', 'cancel_kind'] end,
          -- Who did the things someone may have to answer for, by name.
          'by', case when e.actor_kind = 'staff' and e.action in ('export_requested',
                    'export_downloaded', 'member_deletion_ordered', 'member_erasure_ordered',
                    'date_cancelled', 'closed_as_underage')
                  then (select u.email from auth.users u where u.id = e.actor_id) end,
          'date', e.date)) as item
        from (
          -- About them. Of the views of this page, this one alone; other looks
          -- are in the log and would bury what happened.
          select l.created_at as at, l.id, l.action, l.actor_kind, l.actor_id, l.meta,
            case when l.action = 'date_with_closed_account' then jsonb_build_object(
              'starts_at', l.meta -> 'starts_at', 'venue_name', l.meta -> 'venue_name') end as date,
            l.action in ('member_messaged', 'export_requested', 'member_deletion_ordered',
                         'profile_approve', 'profile_reject', 'profile_request_changes')
              or (l.action = 'date_with_closed_account'
                  and l.meta ->> 'cancel_kind' is distinct from 'safety') as open_text
          from public.audit_log l
          where l.target_id = v_uid::text
            and l.action not in ('match_member_viewed', 'match_suggestions_viewed',
                                 'selfie_viewed')
            and (l.action <> 'member_viewed' or l.id = (
              select max(v.id) from public.audit_log v
              where v.target_id = v_uid::text and v.action = 'member_viewed'))
          union all
          -- A date of theirs that staff cancelled.
          select l.created_at, l.id, l.action, l.actor_kind, l.actor_id, l.meta,
            jsonb_build_object('starts_at', s.starts_at, 'venue_name', c.name,
              'with', jsonb_build_object('id', o.id,
                'first_name', nullif(btrim(o.first_name), ''))),
            not exists (select 1 from public.reports r where r.reported_id in (i.a_id, i.b_id))
          from public.introductions i
          join public.dates d on d.intro_id = i.id
          join public.profiles o on o.id = case when i.a_id = v_uid then i.b_id else i.a_id end
          join public.audit_log l on l.target_id = d.id::text and l.action = 'date_cancelled'
          left join public.venue_slots s on s.id = d.slot_id
          left join public.venues c on c.id = s.venue_id
          where v_uid in (i.a_id, i.b_id)
          union all
          -- A time of theirs that the café or staff took off sale.
          select w.withdrawn_at, 0, 'date_time_closed', coalesce(x.actor_kind, 'staff'),
            case when x.actor_kind = 'staff' then x.actor_id end,
            jsonb_build_object('by_kind', x.actor_kind, 'reason', x.meta ->> 'reason'),
            jsonb_build_object('starts_at', s.starts_at, 'venue_name', c.name,
              'with', jsonb_build_object('id', o.id,
                'first_name', nullif(btrim(o.first_name), ''))),
            -- The café's reason is about the café.
            x.actor_kind = 'partner'
          from public.introductions i
          join public.dates d on d.intro_id = i.id
          join public.slot_withdrawals w on w.date_id = d.id
          join public.venue_slots s on s.id = w.slot_id
          join public.venues c on c.id = s.venue_id
          join public.profiles o on o.id = case when i.a_id = v_uid then i.b_id else i.a_id end
          left join lateral (
            select l.actor_kind, l.actor_id, l.meta from public.audit_log l
            where l.action = 'slot_cancelled' and l.target_type = 'venue_slot'
              and l.target_id = s.id::text
            order by l.id desc limit 1) x on true
          where v_uid in (i.a_id, i.b_id)
          union all
          -- A copy of their data: asked for and fetched.
          select l.created_at, l.id, l.action, l.actor_kind, l.actor_id, l.meta, null,
            l.action = 'export_requested'
          from public.data_requests q
          join public.audit_log l on l.target_id = q.id::text
          where q.user_id = v_uid and q.kind = 'export'
          union all
          -- And made, which the server does without a line in the log.
          select q.completed_at, 0,
            case q.status when 'done' then 'export_made' else 'export_failed' end,
            'system', null, null, null, false
          from public.data_requests q
          where q.user_id = v_uid and q.kind = 'export' and q.completed_at is not null
            and q.status in ('done', 'failed')
        ) e
        order by e.at desc, e.id desc limit 100) x), '[]'::jsonb));
end $$;

-- The alerts a report raises are raised as it is made.
drop policy ops_alerts_staff_read on public.ops_alerts;
create policy ops_alerts_staff_read on public.ops_alerts for select to authenticated
  using (public.is_staff() and (
    kind not in ('report_p0', 'report_p1', 'reported_has_dates', 'late_refund', 'partner_held')
    or public.is_staff(array['owner', 'safety']::public.staff_role[])));

---------------------------------------------------------------------------
-- The reason of a refund
---------------------------------------------------------------------------

-- Read only through the functions that word it for who is asking.
revoke select (reason) on public.refunds from authenticated;

-- As before (0201), with the reason worded as above.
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
               'at', n.scheduled_for, 'read_at', n.read_at)
               -- A text names nobody, so its words can be given.
               || case when n.channel = 'sms' then jsonb_build_object('words', n.body)
                       else '{}'::jsonb end order by n.scheduled_for)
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
