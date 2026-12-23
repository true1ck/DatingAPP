-- What the staff and partner pages found missing: recording a call nobody
-- answered, telling members the outcome of an identity check, deciding a
-- disputed no-show, the list of banned and suspended members, claiming a
-- check-in, resetting a lost authenticator, changing and cancelling events that
-- are already live, telling hosts what was decided, and the partner accounts.

---------------------------------------------------------------------------
-- Identity checks by call
---------------------------------------------------------------------------
alter table public.verifications
  add column missed_calls smallint not null default 0,
  add column last_call_at timestamptz,
  add column call_note text check (char_length(call_note) <= 500);

-- A call that wasn't answered is not a try: the member keeps their place.
create function public.admin_verification_missed(verification_id uuid, note text default null)
returns jsonb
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
  end if;
  update public.verifications v
  set missed_calls = v.missed_calls + 1, last_call_at = now(),
      call_note = coalesce(v_note, v.call_note)
  where v.id = v_v.id
  returning * into v_v;
  perform public.audit('staff', 'verification_call_missed', 'profile', v_v.user_id::text,
    jsonb_build_object('verification_id', v_v.id));
  return jsonb_build_object('missed_calls', v_v.missed_calls, 'last_call_at', v_v.last_call_at);
end $$;
grant execute on function public.admin_verification_missed(uuid, text) to authenticated;

-- Reading the queue is what hands out phone numbers and where the selfies are,
-- so it is what goes in the audit log.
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

-- Someone waiting for a call may not allow pushes yet: these two go by text
-- when a push can't be delivered.
update public.notification_templates set critical = true
where channel = 'push' and kind in ('verified', 'verification_failed');
update public.notification_templates
set title = 'Your ID check', body = 'We couldn''t verify you. Open Mila to try again.'
where channel = 'push' and kind = 'verification_failed';
insert into public.notification_templates (kind, channel, title, body, route, category, critical)
values
  ('verified', 'sms', 'Mila',
   'Mila: Your ID check passed. Finish your profile next.', '/onboarding/basics',
   'general', true),
  ('verification_failed', 'sms', 'Mila',
   'Mila: We couldn''t verify you. Open Mila to try again.', '/onboarding/verify',
   'general', true);

---------------------------------------------------------------------------
-- Flagged profiles come with their photos ("they don't look like that")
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
-- Disputed no-shows
---------------------------------------------------------------------------
alter table public.feedback drop constraint feedback_no_show_outcome_check;
alter table public.feedback add constraint feedback_no_show_outcome_check
  check (no_show_outcome in ('penalty', 'disputed', 'upheld', 'lifted'));

-- Whose "they didn't turn up" a report is about: the reporter's own, or, when
-- the reporter is the one penalised, the other's.
create function public.no_show_claimant(p_report public.reports) returns uuid
language sql stable security definer set search_path = '' as $$
  select f.user_id from public.feedback f
  where (p_report).category = 'no_show' and (p_report).context_type in ('feedback', 'date')
    and f.date_id = (p_report).context_id and not f.showed_up
    and f.user_id in ((p_report).reporter_id, (p_report).reported_id)
  order by (f.user_id = (p_report).reporter_id) desc
  limit 1;
$$;

create function public.admin_no_show_decide(report_id uuid, decision text, note text)
returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_decision text := admin_no_show_decide.decision;
  v_note text := nullif(btrim(coalesce(admin_no_show_decide.note, '')), '');
  v_report public.reports;
  v_date public.dates;
  v_intro public.introductions;
  v_claimant uuid;
  v_other uuid;
  v_outcome text;
  v_refund bigint := 0;
  v_penalised_at timestamptz;
  v_status public.report_status;
begin
  if v_decision is null or v_decision not in ('uphold', 'lift') then
    raise exception using errcode = 'P0001', message = 'invalid_decision',
      detail = 'Uphold it or lift it.';
  end if;
  select * into v_report from public.reports r
  where r.id = admin_no_show_decide.report_id;
  if v_report.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such report.';
  end if;
  v_claimant := public.no_show_claimant(v_report);
  if v_claimant is null then
    raise exception using errcode = 'P0001', message = 'no_claim',
      detail = 'There is no no-show claim to decide here. Use the report''s other actions.';
  end if;
  select * into v_date from public.dates d where d.id = v_report.context_id;
  -- The same order everything else locks in: introduction, date.
  select * into v_intro from public.introductions i where i.id = v_date.intro_id for update;
  select * into v_date from public.dates d where d.id = v_date.id for update;
  select * into v_report from public.reports r where r.id = v_report.id for update;
  select f.no_show_outcome into v_outcome from public.feedback f
  where f.date_id = v_date.id and f.user_id = v_claimant for update;
  v_other := case when v_intro.a_id = v_claimant then v_intro.b_id else v_intro.a_id end;

  if v_report.status in ('actioned', 'dismissed') or v_outcome in ('upheld', 'lifted') then
    raise exception using errcode = 'P0001', message = 'already_closed',
      detail = 'Someone has already decided this.';
  elsif v_staff in (v_claimant, v_other) then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Someone else has to decide a claim about your own date.';
  elsif v_note is null or char_length(v_note) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'note_required',
      detail = 'Say why, in 5 to 500 characters.';
  end if;

  if v_decision = 'uphold' then
    if v_outcome is distinct from 'penalty' then
      update public.profiles p set
        cooldown_until = greatest(coalesce(p.cooldown_until, now()), now() + interval '14 days'),
        reliability = greatest(0.5, p.reliability - 0.2)
      where p.id = v_other;
      with due as (
        insert into public.refunds (payment_id, amount_paise, reason, created_by)
        select y.id, y.amount_paise, 'no_show', v_staff from public.payments y
        where y.date_id = v_date.id and y.user_id = v_claimant and y.purpose = 'date_pass'
          and y.status = 'captured' and y.amount_paise > 0
          and not exists (select 1 from public.refunds r
                          where r.payment_id = y.id and r.status <> 'failed')
        returning amount_paise)
      select coalesce(sum(amount_paise), 0) into v_refund from due;
    end if;
  elsif v_outcome = 'penalty' then
    select max(a.created_at) into v_penalised_at from public.audit_log a
    where a.action = 'no_show_penalty' and a.target_id = v_other::text
      and a.meta ->> 'date_id' = v_date.id::text;
    -- A pause that runs longer than this penalty's was earned elsewhere.
    update public.profiles p set
      reliability = least(1, p.reliability + 0.2),
      cooldown_until = case
        when p.cooldown_until <= v_penalised_at + interval '14 days' then null
        else p.cooldown_until end
    where p.id = v_other;
  end if;

  -- Both sides' claims about this date are settled now, so the clock does not
  -- act on one later.
  update public.feedback f set no_show_outcome =
    case when v_decision = 'uphold' and f.user_id = v_claimant then 'upheld' else 'lifted' end
  where f.date_id = v_date.id and not f.showed_up;
  update public.dates d set
    a_showed = case when v_intro.a_id = v_other then v_decision = 'lift' else true end,
    b_showed = case when v_intro.b_id = v_other then v_decision = 'lift' else true end
  where d.id = v_date.id;

  v_status := case v_decision when 'uphold' then 'actioned' else 'dismissed'
              end::public.report_status;
  update public.reports r set status = v_status,
    resolution = 'no_show ' || v_decision || ': ' || v_note, resolved_at = now(),
    resolved_by = v_staff, assigned_to = coalesce(r.assigned_to, v_staff)
  where r.id = v_report.id
     or (r.category = 'no_show' and r.context_id = v_date.id
         and r.context_type in ('feedback', 'date') and r.status in ('open', 'in_review'));
  perform public.tell_reporter(v_report,
    'We''ve looked into the date you told us about and made a decision.');
  -- The other one hears too, without being told anyone wrote in.
  perform public.enqueue_notification(
    case when v_report.reporter_id = v_claimant then v_other else v_claimant end,
    'staff_message', jsonb_build_object('text', case
      when v_decision = 'lift' then
        'We looked into your recent date. No penalty applies to anyone.'
      when v_report.reporter_id = v_claimant then
        'We looked into your recent date and recorded that you didn''t make it. '
        || 'New introductions pause for two weeks.'
      else 'We looked into your recent date and recorded that the other person didn''t make it.'
      end, 'dedupe', 'no_show:' || v_report.id::text));
  perform public.resolve_alert('report:' || v_report.id);
  perform public.audit('staff', 'no_show_' || v_decision, 'report', v_report.id::text,
    jsonb_build_object('date_id', v_date.id, 'claimant_id', v_claimant, 'other_id', v_other,
                       'refunded_paise', v_refund, 'note', v_note));
  return jsonb_build_object('outcome', case v_decision when 'uphold' then 'upheld'
    else 'lifted' end, 'refunded_paise', v_refund);
end $$;
grant execute on function public.admin_no_show_decide(uuid, text, text) to authenticated;

---------------------------------------------------------------------------
-- A report names its event, and its no-show claim
---------------------------------------------------------------------------
create or replace function public.admin_report(report_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_report public.reports;
  v_claimant uuid;
begin
  perform public.require_staff(array['owner', 'safety']::public.staff_role[]);
  select * into v_report from public.reports r where r.id = admin_report.report_id;
  if v_report.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such report.';
  end if;
  v_claimant := public.no_show_claimant(v_report);
  perform public.audit('staff', 'report_viewed', 'report', v_report.id::text);
  return public.safety_report_item(v_report) || jsonb_build_object(
    'resolution', v_report.resolution,
    'event', case when v_report.context_type = 'event' then (
      select jsonb_build_object('event_id', e.id, 'title', e.title, 'starts_at', e.starts_at,
        'ends_at', e.ends_at, 'city_code', e.city_code,
        'venue_name', (select v.name from public.venues v where v.id = e.venue_id),
        'host', (select jsonb_build_object('id', pt.id, 'name', pt.name)
                 from public.partners pt where pt.id = e.partner_id),
        'status', case when e.cancelled_at is not null then 'cancelled'
                       when e.approved_at is null then 'not_approved'
                       when e.ends_at <= now() then 'past' else 'live' end,
        'going', (select count(*) from public.event_rsvps r
                  where r.event_id = e.id and r.status = 'going'))
      from public.events e where e.id = v_report.context_id) end,
    'no_show', case when v_claimant is not null then (
      select jsonb_build_object('date_id', f.date_id, 'claimant_id', f.user_id,
        'outcome', f.no_show_outcome)
      from public.feedback f
      where f.date_id = v_report.context_id and f.user_id = v_claimant) end,
    'claimant_payment', case when v_report.category = 'no_show' then (
      select jsonb_build_object('payment_id', p.id, 'amount_paise', p.amount_paise,
        'status', p.status, 'refundable_paise',
        public.admin_payment_json(p.id) -> 'refundable_paise')
      from public.payments p
      where p.date_id = v_report.context_id and p.user_id = v_report.reporter_id
        and p.status in ('captured', 'partially_refunded', 'refunded')
      order by p.created_at desc limit 1) end,
    'evidence', coalesce((
      select jsonb_build_object('messages', e.messages, 'profile', e.profile)
      from public.report_evidence e where e.report_id = v_report.id),
      jsonb_build_object('messages', '[]'::jsonb, 'profile', '{}'::jsonb)),
    'history', coalesce((
      select jsonb_agg(jsonb_build_object('id', r.id, 'category', r.category,
               'priority', r.priority, 'status', r.status, 'created_at', r.created_at,
               'resolution', r.resolution) order by r.created_at desc)
      from public.reports r
      where r.reported_id = v_report.reported_id and r.id <> v_report.id), '[]'::jsonb),
    'other_dates', coalesce((
      select jsonb_agg(jsonb_build_object('date_id', d.id, 'starts_at', s.starts_at,
               'venue_name', v.name, 'status', d.status,
               'with', jsonb_build_object('id', o.id, 'first_name', o.first_name))
               order by s.starts_at)
      from public.introductions i
      join public.dates d on d.intro_id = i.id and d.status in ('pending_payment', 'booked')
      join public.venue_slots s on s.id = d.slot_id and s.starts_at > now()
      join public.venues v on v.id = s.venue_id
      join public.profiles o
        on o.id = case when i.a_id = v_report.reported_id then i.b_id else i.a_id end
      where v_report.reported_id in (i.a_id, i.b_id)), '[]'::jsonb));
end $$;

---------------------------------------------------------------------------
-- Who is banned or on hold, and what they have said about it
---------------------------------------------------------------------------
create function public.admin_restricted_members() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_out jsonb;
begin
  perform public.require_staff(array['owner', 'safety']::public.staff_role[]);
  select jsonb_agg(jsonb_build_object(
      'user_id', p.id,
      'first_name', nullif(btrim(p.first_name), ''),
      'phone_e164', d.phone_e164,
      'status', case when p.onboarding_state = 'banned' then 'banned' else 'suspended' end,
      'since', p.suspended_at,
      'reason', p.suspend_reason,
      'by', (select jsonb_build_object('id', u.id, 'email', u.email)
             from auth.users u where u.id = p.suspended_by),
      'history', coalesce((
        select jsonb_agg(jsonb_build_object('action', a.action, 'at', a.created_at,
                 'by', u.email, 'reason', a.meta ->> 'reason') order by a.id desc)
        from public.audit_log a
        left join auth.users u on u.id = a.actor_id
        where a.target_id = p.id::text
          and a.action in ('member_banned', 'member_unbanned', 'member_suspended',
                           'member_unsuspended')), '[]'::jsonb),
      -- What they have written to support since: that is where appeals arrive.
      'appeals', coalesce((
        select jsonb_agg(jsonb_build_object('request_id', s.id, 'reference', s.reference,
                 'topic', s.topic, 'message', s.message, 'status', s.status,
                 'created_at', s.created_at,
                 'replies', coalesce((
                   select jsonb_agg(jsonb_build_object('text', r.text, 'at', r.created_at)
                                    order by r.created_at)
                   from public.support_replies r where r.request_id = s.id), '[]'::jsonb))
               order by s.created_at desc)
        from public.support_requests s
        where s.user_id = p.id and s.created_at >= p.suspended_at), '[]'::jsonb))
    order by p.suspended_at desc, p.id)
  into v_out
  from public.profiles p
  left join public.private_details d on d.user_id = p.id
  where (p.onboarding_state = 'banned' or p.suspended_at is not null)
    and p.onboarding_state <> 'deleted';
  perform public.audit('staff', 'restricted_list_viewed', 'profile', null);
  return coalesce(v_out, '[]'::jsonb);
end $$;
grant execute on function public.admin_restricted_members() to authenticated;

---------------------------------------------------------------------------
-- Taking on a check-in
---------------------------------------------------------------------------
alter table public.date_checkins
  add column claimed_by uuid references auth.users(id) on delete set null,
  add column claimed_at timestamptz;

create or replace function public.safety_checkin_item(p_row public.date_checkins)
returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'item', 'checkin', 'id', p_row.id, 'priority', p_row.priority,
    'category', p_row.reason, 'opened_at', p_row.escalated_at, 'respond_by', p_row.respond_by,
    'overdue', p_row.resolved_at is null and now() > p_row.respond_by,
    'status', case when p_row.resolved_at is null then 'open' else 'resolved' end,
    'assigned_to', coalesce(p_row.resolved_by, p_row.claimed_by),
    'reporter', (
      select jsonb_build_object('id', p.id, 'first_name', p.first_name,
                                'phone_e164', d.phone_e164)
      from public.profiles p left join public.private_details d on d.user_id = p.id
      where p.id = p_row.user_id),
    'reported', null,
    'date', public.venue_brief(p_row.date_id, p_row.user_id,
              public.other_of_date(p_row.date_id, p_row.user_id)),
    'details', case
      when p_row.answer in ('all_good', 'left') and p_row.answered_at >= p_row.escalated_at
      then 'Answered "' || p_row.answer || '" after this was opened.' end);
$$;

create function public.admin_checkin_claim(checkin_id uuid, take_over boolean default false)
returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_row public.date_checkins;
begin
  select * into v_row from public.date_checkins c
  where c.id = admin_checkin_claim.checkin_id and c.escalated_at is not null for update;
  if v_row.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such item.';
  elsif v_row.resolved_at is not null and v_row.outcome is not null then
    raise exception using errcode = 'P0001', message = 'already_closed',
      detail = 'Someone has already closed this.';
  elsif v_row.claimed_by <> v_staff and not coalesce(admin_checkin_claim.take_over, false) then
    raise exception using errcode = 'P0001', message = 'already_claimed',
      detail = 'Someone else is on this. Take it over only if they can''t be reached.';
  end if;
  update public.date_checkins c set claimed_by = v_staff, claimed_at = now()
  where c.id = v_row.id;
  perform public.resolve_alert('checkin:' || v_row.id);
  perform public.resolve_alert('help:' || v_row.id);
  perform public.audit('staff', 'checkin_claim', 'checkin', v_row.id::text,
    jsonb_build_object('from', v_row.claimed_by));
  return jsonb_build_object('assigned_to', v_staff);
end $$;
grant execute on function public.admin_checkin_claim(uuid, boolean) to authenticated;

---------------------------------------------------------------------------
-- A colleague who lost their authenticator
---------------------------------------------------------------------------
-- Removes their factors and signs them out; they sign in again and set up a new
-- one. Never your own, so an owner can't remove the last working factor.
create function public.admin_staff_mfa_reset(user_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner']::public.staff_role[]);
  v_user uuid := admin_staff_mfa_reset.user_id;
  v_removed int;
begin
  if v_user = v_staff then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Change your own from your account. Another owner can reset it if it is lost.';
  elsif not exists (select 1 from public.staff_roles s
                    where s.user_id = v_user and s.revoked_at is null) then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'No such member of staff.';
  end if;
  delete from auth.mfa_factors f where f.user_id = v_user;
  get diagnostics v_removed = row_count;
  delete from auth.sessions s where s.user_id = v_user;
  perform public.audit('staff', 'staff_mfa_reset', 'account', v_user::text,
    jsonb_build_object('factors', v_removed));
  return jsonb_build_object('removed', v_removed);
end $$;
grant execute on function public.admin_staff_mfa_reset(uuid) to authenticated;

---------------------------------------------------------------------------
-- Telling hosts
---------------------------------------------------------------------------
-- Hosts are not members, so an email to them names its address itself.
alter table public.notifications alter column user_id drop not null;
alter table public.notifications add constraint notifications_recipient_check
  check (user_id is not null or (channel = 'email' and payload ? 'to_email'));

create or replace function public.claim_emails(p_limit int default 20) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_claimed jsonb;
begin
  with due as (
    select n.id from public.notifications n
    where n.channel = 'email' and n.sent_at is null and n.scheduled_for <= now()
      and (n.next_attempt_at is null or n.next_attempt_at <= now())
      and (n.claimed_at is null or n.claimed_at < now() - interval '3 minutes')
    order by n.scheduled_for
    limit least(greatest(coalesce(p_limit, 20), 1), 100)
    for update skip locked
  ), claimed as (
    update public.notifications n set claimed_at = now(), attempts = n.attempts + 1
    from due where n.id = due.id
    returning n.*
  )
  select jsonb_agg(jsonb_build_object(
    'id', c.id, 'kind', c.kind, 'subject', c.title, 'text', c.body,
    'email', case when c.user_id is null then c.payload ->> 'to_email' else coalesce(
      (select pd.email::text from public.private_details pd where pd.user_id = c.user_id),
      (select u.email::text from auth.users u where u.id = c.user_id)) end)
    order by c.scheduled_for, c.id)
  into v_claimed
  from claimed c;
  return coalesce(v_claimed, '[]'::jsonb);
end $$;

insert into public.notification_templates (kind, channel, title, body, route, category, critical)
values
  ('event_approved', 'email', 'Your event is approved',
   '"{title}" is approved. Members in your city can see it now. {url}', null, 'events', false),
  ('event_changes_needed', 'email', 'Your event needs a change',
   'A reviewer asked for a change to "{title}": {note} Make it and send it again. {url}',
   null, 'events', false),
  ('event_change_approved', 'email', 'Your changes are live',
   'The changes to "{title}" are approved and showing to members. {url}', null, 'events',
   false),
  ('event_change_refused', 'email', 'Your changes were not approved',
   'A reviewer didn''t approve the changes to "{title}": {note} It stays as it was. {url}',
   null, 'events', false),
  ('event_cancelled_by_staff', 'email', 'Your event was cancelled',
   'We cancelled "{title}": {note} Guests have been told. {url}', null, 'events', false),
  ('event_changed', 'push', '{title} has changed', 'Check the time and place before you go.',
   '/events/{event_id}', 'events', false);

-- To the host's contact address and everyone with their dashboard.
create function public.notify_host(p_event_id uuid, p_kind text, p_note text default null)
returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_event public.events;
  v_template public.notification_templates;
  v_payload jsonb;
  v_site text := public.cfg('site_url') #>> '{}';
  v_count int;
begin
  select * into v_event from public.events e where e.id = p_event_id;
  select * into v_template from public.notification_templates t
  where t.kind = p_kind and t.channel = 'email';
  if v_event.partner_id is null or v_template.kind is null then
    return 0;
  end if;
  v_payload := jsonb_build_object('event_id', v_event.id, 'title', v_event.title,
    'note', coalesce(p_note, ''),
    'url', case when coalesce(v_site, '') = '' then ''
                else v_site || '/partner/events/' || v_event.id::text end);
  insert into public.notifications (user_id, kind, channel, payload, scheduled_for, title,
    body, dedupe_key)
  select null, p_kind, 'email', v_payload || jsonb_build_object('to_email', x.email), now(),
    public.render_text(v_template.title, v_payload),
    btrim(public.render_text(v_template.body, v_payload)),
    'host:' || gen_random_uuid()::text
  from (select lower(p.contact_email::text) as email from public.partners p
        where p.id = v_event.partner_id
        union
        select lower(u.email::text) from public.partner_users pu
        join auth.users u on u.id = pu.user_id
        where pu.partner_id = v_event.partner_id) x
  where x.email is not null;
  get diagnostics v_count = row_count;
  return v_count;
end $$;

---------------------------------------------------------------------------
-- Changing an event that is already live
---------------------------------------------------------------------------
-- Members keep seeing what was approved until a reviewer approves the change.
-- Only more places need no approval.
alter table public.events
  add column pending_change jsonb check (jsonb_typeof(pending_change) = 'object'),
  add column pending_submitted_at timestamptz;

create or replace function public.partner_event_save(event jsonb, submit boolean default false)
returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_partner uuid := public.require_partner();
  v_form jsonb := case when jsonb_typeof(partner_event_save.event) = 'object'
                       then partner_event_save.event else '{}'::jsonb end;
  v_submit boolean := coalesce(partner_event_save.submit, false);
  v_old public.events;
  v_new public.events;
  v_current public.events;
  v_live boolean := false;
  v_venue public.venues;
  v_city text;
  v_bad text[] := array[]::text[];
  v_field record;
  v_id uuid;
begin
  select p.city_code into v_city from public.partners p where p.id = v_partner;
  if nullif(v_form ->> 'event_id', '') is not null then
    begin
      v_id := (v_form ->> 'event_id')::uuid;
    exception when others then v_id := null;
    end;
    select * into v_old from public.events e
    where e.id = v_id and e.partner_id = v_partner for update;
    if v_old.id is null or v_old.cancelled_at is not null
       or (v_old.approved_at is not null and v_old.starts_at <= now()) then
      raise exception using errcode = 'P0001', message = 'not_editable',
        detail = 'This event can''t be changed. Cancel it and make a new one.';
    end if;
    if v_old.approved_at is not null then
      v_live := true;
      v_current := v_old;
      -- Editing carries on from the change already being written.
      v_old := jsonb_populate_record(v_old, coalesce(v_old.pending_change, '{}'::jsonb));
    end if;
  end if;

  v_new := v_old;
  v_field := public.event_field(v_form, 'title', v_old.title, 'text', v_bad);
  v_new.title := v_field.value; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'description', v_old.description, 'text', v_bad);
  v_new.description := v_field.value; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'starts_at', v_old.starts_at::text, 'time', v_bad);
  v_new.starts_at := v_field.value::timestamptz; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'ends_at', v_old.ends_at::text, 'time', v_bad);
  v_new.ends_at := v_field.value::timestamptz; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'venue_id', v_old.venue_id::text, 'uuid', v_bad);
  v_new.venue_id := v_field.value::uuid; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'capacity', v_old.capacity::text, 'int', v_bad);
  v_new.capacity := v_field.value::int; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'age_min', v_old.age_min::text, 'int', v_bad);
  v_new.age_min := v_field.value::int; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'age_max', v_old.age_max::text, 'int', v_bad);
  v_new.age_max := v_field.value::int; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'target_women_share',
    case when v_old.id is null then '0.5' else v_old.target_women_share::text end, 'num', v_bad);
  v_new.target_women_share := v_field.value::numeric; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'price_paise',
    coalesce(v_old.price_paise, 0)::text, 'int', v_bad);
  v_new.price_paise := coalesce(v_field.value::int, 0); v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'image_path', v_old.image_path, 'text', v_bad);
  v_new.image_path := v_field.value; v_bad := v_field.bad;

  if coalesce(char_length(v_new.title), 0) not between 3 and 80 then
    v_bad := v_bad || 'title'::text;
  end if;
  if char_length(v_new.description) > 2000 then
    v_bad := v_bad || 'description'::text;
  end if;
  if v_new.starts_at is null or v_new.starts_at <= now()
     or v_new.starts_at > now() + interval '180 days' then
    v_bad := v_bad || 'starts_at'::text;
  end if;
  if v_new.ends_at is null or v_new.ends_at <= v_new.starts_at
     or v_new.ends_at > v_new.starts_at + interval '24 hours' then
    v_bad := v_bad || 'ends_at'::text;
  end if;
  if coalesce(v_new.capacity, 0) not between 2 and 1000
     or (v_live and v_new.capacity < (select count(*) from public.event_rsvps r
                                      where r.event_id = v_old.id and r.status = 'going')) then
    v_bad := v_bad || 'capacity'::text;
  end if;
  if v_new.age_min not between 18 and 99 then
    v_bad := v_bad || 'age_min'::text;
  end if;
  if v_new.age_max not between 18 and 99 or v_new.age_max < v_new.age_min then
    v_bad := v_bad || 'age_max'::text;
  end if;
  if v_new.target_women_share not between 0 and 1 then
    v_bad := v_bad || 'target_women_share'::text;
  end if;
  if v_new.price_paise not between 0 and 1000000 then
    v_bad := v_bad || 'price_paise'::text;
  end if;
  if v_new.venue_id is not null then
    select * into v_venue from public.venues v where v.id = v_new.venue_id;
    if v_venue.id is null or not v_venue.is_active or v_venue.city_code <> v_city then
      v_bad := v_bad || 'venue_id'::text;
    end if;
  elsif v_submit or v_live then
    v_bad := v_bad || 'venue_id'::text;
  end if;
  if v_new.image_path is distinct from v_old.image_path and v_new.image_path is not null
     and not exists (
       select 1 from storage.objects o
       where o.bucket_id = 'event-assets' and o.name = v_new.image_path
         and (storage.foldername(o.name))[1] = v_old.id::text) then
    v_bad := v_bad || 'image_path'::text;
  end if;
  if cardinality(v_bad) > 0 then
    raise exception using errcode = 'P0001', message = 'invalid_event',
      detail = 'Check the marked fields.',
      hint = (select jsonb_agg(distinct f) from unnest(v_bad) as f)::text;
  end if;
  if public.has_contact_details(v_new.title)
     or coalesce(public.has_contact_details(v_new.description), false) then
    raise exception using errcode = 'P0001', message = 'contains_contact_details',
      detail = 'Leave out phone numbers, links and handles.';
  end if;

  if v_live then
    if (v_new.title, v_new.description, v_new.venue_id, v_new.starts_at, v_new.ends_at,
        v_new.age_min, v_new.age_max, v_new.target_women_share, v_new.price_paise,
        v_new.image_path)
       is not distinct from
       (v_current.title, v_current.description, v_current.venue_id, v_current.starts_at,
        v_current.ends_at, v_current.age_min, v_current.age_max, v_current.target_women_share,
        v_current.price_paise, v_current.image_path)
       and v_new.capacity >= v_current.capacity then
      update public.events e set capacity = v_new.capacity, pending_change = null,
        pending_submitted_at = null, review_note = null
      where e.id = v_current.id;
      if v_new.capacity > v_current.capacity then
        perform public.promote_waitlist(v_current.id);
      end if;
    else
      update public.events e set
        pending_change = jsonb_build_object('title', v_new.title,
          'description', v_new.description, 'venue_id', v_new.venue_id,
          'starts_at', v_new.starts_at, 'ends_at', v_new.ends_at, 'capacity', v_new.capacity,
          'age_min', v_new.age_min, 'age_max', v_new.age_max,
          'target_women_share', v_new.target_women_share, 'price_paise', v_new.price_paise,
          'image_path', v_new.image_path),
        pending_submitted_at = case when v_submit then now() end,
        review_note = case when v_submit then null else e.review_note end
      where e.id = v_current.id;
    end if;
    v_id := v_current.id;
  elsif v_old.id is null then
    if (select count(*) from public.events e
        where e.partner_id = v_partner and e.approved_at is null and e.cancelled_at is null
          and e.starts_at > now()) >= 20 then
      raise exception using errcode = 'P0001', message = 'invalid_event',
        detail = 'You have 20 events waiting. Finish or cancel one first.', hint = '[]';
    end if;
    insert into public.events (partner_id, city_code, venue_id, title, description, starts_at,
      ends_at, capacity, age_min, age_max, target_women_share, price_paise, is_test,
      submitted_at)
    values (v_partner, v_city, v_new.venue_id, v_new.title, v_new.description, v_new.starts_at,
      v_new.ends_at, v_new.capacity, v_new.age_min, v_new.age_max, v_new.target_women_share,
      v_new.price_paise, coalesce(v_venue.is_test, false),
      case when v_submit then now() end)
    returning id into v_id;
  else
    update public.events e
    set venue_id = v_new.venue_id, title = v_new.title, description = v_new.description,
        starts_at = v_new.starts_at, ends_at = v_new.ends_at, capacity = v_new.capacity,
        age_min = v_new.age_min, age_max = v_new.age_max,
        target_women_share = v_new.target_women_share, price_paise = v_new.price_paise,
        image_path = v_new.image_path, is_test = coalesce(v_venue.is_test, false),
        submitted_at = case when v_submit then coalesce(e.submitted_at, now()) end,
        review_note = case when v_submit then null else e.review_note end
    where e.id = v_old.id;
    v_id := v_old.id;
  end if;
  return public.partner_event_json(v_id);
end $$;

-- A host may add a picture for a change to a live event too; nothing shows it
-- until the change is approved.
drop policy event_assets_partner_insert on storage.objects;
create policy event_assets_partner_insert on storage.objects for insert to authenticated
  with check (
    bucket_id = 'event-assets'
    and cardinality(storage.foldername(name)) = 1
    and name ~ '/[A-Za-z0-9_-]{1,80}\.(jpg|jpeg|png|webp)$'
    and exists (select 1 from public.events e
                where e.id::text = (storage.foldername(objects.name))[1]
                  and e.partner_id = (select public.current_partner_id())
                  and e.cancelled_at is null
                  and (e.approved_at is null or e.starts_at > now())));

-- "change" on a live event: what is waiting, or being written.
create or replace function public.partner_event_json(p_event_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'event_id', e.id,
    'title', e.title,
    'description', e.description,
    'image_path', e.image_path,
    'starts_at', e.starts_at,
    'ends_at', e.ends_at,
    'venue_id', e.venue_id,
    'venue_name', (select v.name from public.venues v where v.id = e.venue_id),
    'capacity', e.capacity,
    'age_min', e.age_min,
    'age_max', e.age_max,
    'target_women_share', e.target_women_share,
    'price_paise', e.price_paise,
    'status', case
      when e.cancelled_at is not null then 'cancelled'
      when e.approved_at is not null then
        case when e.ends_at <= now() then 'past' else 'live' end
      when e.submitted_at is not null and e.starts_at > now() then 'waiting_approval'
      else 'draft' end,
    'review_note', e.review_note,
    'change', case when e.pending_change is not null and e.cancelled_at is null
                    and e.starts_at > now() then
      e.pending_change || jsonb_build_object(
        'status', case when e.pending_submitted_at is not null then 'waiting_approval'
                       else 'draft' end,
        'venue_name', (select v.name from public.venues v
                       where v.id = (e.pending_change ->> 'venue_id')::uuid)) end,
    'counts', jsonb_build_object(
      'going', g.going,
      'waitlisted', g.waitlisted,
      'checked_in', g.checked_in,
      -- Below five guests a split would say who is what.
      'women', case when g.going >= 5 then g.women end,
      'men', case when g.going >= 5 then g.men end,
      'nonbinary', case when g.going >= 5 then g.nonbinary end),
    'picks', case when e.approved_at is not null and e.cancelled_at is null
                   and e.picks_close_at <= now() then jsonb_build_object(
      'made', (select count(distinct k.picker_id) from public.event_picks k
               where k.event_id = e.id),
      'mutual', case when g.checked_in >= 5 then (
        select count(*) from public.event_picks k
        join public.event_picks o on o.event_id = k.event_id and o.picker_id = k.picked_id
          and o.picked_id = k.picker_id
        where k.event_id = e.id and k.picker_id < k.picked_id) end) end)
  from public.events e
  cross join lateral (
    select count(*) filter (where r.status = 'going')::int as going,
           count(*) filter (where r.status = 'waitlisted')::int as waitlisted,
           count(*) filter (where r.checked_in_at is not null)::int as checked_in,
           count(*) filter (where r.status = 'going' and p.gender = 'woman')::int as women,
           count(*) filter (where r.status = 'going' and p.gender = 'man')::int as men,
           count(*) filter (where r.status = 'going' and p.gender = 'nonbinary')::int as nonbinary
    from public.event_rsvps r join public.profiles p on p.id = r.user_id
    where r.event_id = e.id) g
  where e.id = p_event_id;
$$;

-- A waiting change is shown as it would be, with what differs named.
create or replace function public.admin_events_queue() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'event_id', e.id, 'title', s.title, 'description', s.description,
             'image_url', public.public_file_url('event-assets', s.image_path),
             'partner', jsonb_build_object('id', p.id, 'name', p.name, 'kind', p.kind,
               'live', public.partner_is_live(p.id),
               'vetted', p.vetted_at is not null and public.vetting_complete(p.vetting)),
             'city_code', e.city_code, 'venue', public.venue_json(s.venue_id),
             'starts_at', s.starts_at, 'ends_at', s.ends_at, 'capacity', s.capacity,
             'age_min', s.age_min, 'age_max', s.age_max,
             'target_women_share', s.target_women_share, 'price_paise', s.price_paise,
             'is_test', e.is_test,
             'submitted_at', coalesce(e.pending_submitted_at, e.submitted_at),
             'change_of_live', e.approved_at is not null,
             'changed', case when e.approved_at is not null then (
               select coalesce(jsonb_agg(c.key order by c.key), '[]'::jsonb)
               from jsonb_each(to_jsonb(s)) c
               where c.value is distinct from to_jsonb(e) -> c.key) end)
             order by coalesce(e.pending_submitted_at, e.submitted_at), e.id)
    from public.events e
    join public.partners p on p.id = e.partner_id
    cross join lateral jsonb_populate_record(e, coalesce(e.pending_change, '{}'::jsonb)) s
    where e.cancelled_at is null and e.starts_at > now()
      and case when e.approved_at is null then e.submitted_at is not null
               else e.pending_submitted_at is not null end), '[]'::jsonb);
end $$;

create or replace function public.admin_event_decide(
  event_id uuid, decision text, note text default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_note text := nullif(btrim(coalesce(admin_event_decide.note, '')), '');
  v_decision text := admin_event_decide.decision;
  v_event public.events;
  v_next public.events;
  v_change boolean;
  v_guest record;
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  if v_decision is null or v_decision not in ('approve', 'request_changes') then
    raise exception using errcode = 'P0001', message = 'invalid_decision',
      detail = 'Approve it or ask for changes.';
  end if;
  select * into v_event from public.events e
  where e.id = admin_event_decide.event_id for update;
  v_change := v_event.approved_at is not null and v_event.pending_submitted_at is not null;
  if v_event.id is null or v_event.cancelled_at is not null or v_event.starts_at <= now()
     or not (v_change or (v_event.approved_at is null and v_event.submitted_at is not null)) then
    raise exception using errcode = 'P0001', message = 'not_pending',
      detail = 'This event isn''t waiting for a decision.';
  end if;
  if v_decision = 'approve' then
    if not exists (select 1 from public.partners p
                   where p.id = v_event.partner_id and p.is_active and p.vetted_at is not null
                     and public.vetting_complete(p.vetting)) then
      raise exception using errcode = 'P0001', message = 'partner_not_vetted',
        detail = 'Finish vetting this host before approving their events.';
    end if;
  elsif coalesce(char_length(v_note), 0) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'note_required',
      detail = 'Say what needs to change.';
  end if;

  if v_change then
    if v_decision = 'approve' then
      v_next := jsonb_populate_record(v_event, v_event.pending_change);
      if v_next.starts_at <= now() then
        raise exception using errcode = 'P0001', message = 'not_pending',
          detail = 'The new time has already passed.';
      end if;
      update public.events e set title = v_next.title, description = v_next.description,
        venue_id = v_next.venue_id, starts_at = v_next.starts_at, ends_at = v_next.ends_at,
        -- Places taken since the change was written stay taken.
        capacity = greatest(v_next.capacity, (select count(*) from public.event_rsvps r
                              where r.event_id = e.id and r.status = 'going'))::int,
        age_min = v_next.age_min, age_max = v_next.age_max,
        target_women_share = v_next.target_women_share, price_paise = v_next.price_paise,
        image_path = v_next.image_path, pending_change = null, pending_submitted_at = null,
        review_note = null,
        is_test = coalesce((select v.is_test from public.venues v where v.id = v_next.venue_id),
                           false)
      where e.id = v_event.id;
      if (v_next.venue_id, v_next.starts_at, v_next.ends_at, v_next.price_paise)
         is distinct from
         (v_event.venue_id, v_event.starts_at, v_event.ends_at, v_event.price_paise) then
        if v_next.starts_at is distinct from v_event.starts_at then
          -- The reminder for the old time is dropped, or set aside if it went.
          delete from public.notifications n
          where n.kind = 'event_reminder' and n.sent_at is null
            and n.payload ->> 'event_id' = v_event.id::text;
          update public.notifications n set dedupe_key = n.dedupe_key || ':moved:' || n.id
          where n.kind = 'event_reminder' and n.payload ->> 'event_id' = v_event.id::text;
        end if;
        for v_guest in
          select r.user_id from public.event_rsvps r
          where r.event_id = v_event.id and r.status in ('going', 'waitlisted')
        loop
          perform public.enqueue_notification(v_guest.user_id, 'event_changed',
            jsonb_build_object('event_id', v_event.id, 'title', v_next.title,
              'dedupe', v_event.id::text || ':' || extract(epoch from clock_timestamp())),
            p_urgent => least(v_event.starts_at, v_next.starts_at)
                        < now() + interval '12 hours');
        end loop;
      end if;
      perform public.promote_waitlist(v_event.id);
      perform public.notify_host(v_event.id, 'event_change_approved');
    else
      update public.events e set pending_submitted_at = null, review_note = v_note
      where e.id = v_event.id;
      perform public.notify_host(v_event.id, 'event_change_refused', v_note);
    end if;
    perform public.audit('staff', 'event_change_' || v_decision, 'event', v_event.id::text,
      jsonb_build_object('note', v_note));
    return jsonb_build_object('event_id', v_event.id, 'status', 'live');
  end if;

  if v_decision = 'approve' then
    update public.events e set approved_at = now(), review_note = null where e.id = v_event.id;
    perform public.notify_host(v_event.id, 'event_approved');
  else
    update public.events e set submitted_at = null, review_note = v_note
    where e.id = v_event.id;
    perform public.notify_host(v_event.id, 'event_changes_needed', v_note);
  end if;
  perform public.audit('staff', 'event_' || v_decision, 'event', v_event.id::text,
    jsonb_build_object('note', v_note));
  return jsonb_build_object('event_id', v_event.id,
    'status', case when v_decision = 'approve' then 'live' else 'draft' end);
end $$;

-- Live events, so staff can find one to cancel.
create function public.admin_events(city_code text default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.require_staff(array['owner', 'reviewer', 'safety']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'event_id', e.id, 'title', e.title, 'city_code', e.city_code,
             'host', (select jsonb_build_object('id', p.id, 'name', p.name)
                      from public.partners p where p.id = e.partner_id),
             'venue_name', (select v.name from public.venues v where v.id = e.venue_id),
             'starts_at', e.starts_at, 'ends_at', e.ends_at, 'capacity', e.capacity,
             'going', (select count(*) from public.event_rsvps r
                       where r.event_id = e.id and r.status = 'going'),
             'waitlisted', (select count(*) from public.event_rsvps r
                            where r.event_id = e.id and r.status = 'waitlisted'),
             'change_waiting', e.pending_submitted_at is not null,
             'is_test', e.is_test)
           order by e.starts_at, e.id)
    from public.events e
    where e.approved_at is not null and e.cancelled_at is null and e.ends_at > now()
      and (admin_events.city_code is null or e.city_code = admin_events.city_code)),
    '[]'::jsonb);
end $$;
grant execute on function public.admin_events(text) to authenticated;

create function public.admin_event_cancel(event_id uuid, reason text) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_reason text := btrim(coalesce(admin_event_cancel.reason, ''));
  v_event public.events;
begin
  perform public.require_staff(array['owner', 'reviewer', 'safety']::public.staff_role[]);
  select * into v_event from public.events e
  where e.id = admin_event_cancel.event_id for update;
  if v_event.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such event.';
  elsif v_event.approved_at is null or v_event.cancelled_at is not null
        or v_event.ends_at <= now() then
    raise exception using errcode = 'P0001', message = 'not_editable',
      detail = 'Only a live event can be cancelled.';
  elsif char_length(v_reason) not between 3 and 300 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 3 to 300 characters. The host reads it.';
  end if;
  perform public.cancel_event(v_event.id, v_reason);
  update public.events e set pending_change = null, pending_submitted_at = null
  where e.id = v_event.id;
  perform public.notify_host(v_event.id, 'event_cancelled_by_staff', v_reason);
  perform public.audit('staff', 'event_cancelled', 'event', v_event.id::text,
    jsonb_build_object('reason', v_reason));
end $$;
grant execute on function public.admin_event_cancel(uuid, text) to authenticated;

-- Pictures no event shows or is waiting to show, a day after they arrived.
create function public.orphan_event_assets(p_limit int default 500)
returns setof text
language sql stable security definer set search_path = '' as $$
  select o.name from storage.objects o
  where o.bucket_id = 'event-assets' and o.created_at < now() - interval '1 day'
    and not exists (select 1 from public.events e
                    where e.image_path = o.name
                       or e.pending_change ->> 'image_path' = o.name)
  order by o.created_at limit p_limit;
$$;
grant execute on function public.orphan_event_assets(int) to service_role;

---------------------------------------------------------------------------
-- Partner accounts
---------------------------------------------------------------------------
-- One address opens one host's pages. Moving it takes removing it first.
create or replace function public.grant_access(
  p_user_id uuid, p_kind text, p_role public.staff_role, p_partner_id uuid, p_by uuid
) returns text
language plpgsql security definer set search_path = '' as $$
declare v_rows int;
begin
  if p_kind = 'staff' then
    insert into public.staff_roles as s (user_id, role, granted_by)
    values (p_user_id, p_role, p_by)
    on conflict (user_id, role) do update
      set revoked_at = null, granted_by = excluded.granted_by, granted_at = now()
      where s.revoked_at is not null;
  elsif p_kind = 'partner' then
    if not exists (select 1 from public.partners p where p.id = p_partner_id and p.is_active) then
      raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such partner.';
    end if;
    if exists (select 1 from public.partner_users u
               where u.user_id = p_user_id and u.partner_id <> p_partner_id) then
      raise exception using errcode = 'P0001', message = 'other_partner',
        detail = 'That address already opens another partner''s pages.';
    end if;
    insert into public.partner_users (user_id, partner_id) values (p_user_id, p_partner_id)
    on conflict (user_id) do nothing;
  else
    raise exception 'grant_access: unknown kind %', p_kind;
  end if;
  get diagnostics v_rows = row_count;
  if v_rows = 0 then
    return 'already';
  end if;
  insert into public.audit_log (actor_id, actor_kind, action, target_type, target_id, meta)
  values (p_by, 'staff', p_kind || '_added', 'account', p_user_id::text,
    case p_kind when 'staff' then jsonb_build_object('role', p_role)
                else jsonb_build_object('partner_id', p_partner_id) end);
  return 'granted';
end $$;

create or replace function public.account_by_email(p_email text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', u.id, 'has_phone', coalesce(u.phone, '') <> '',
    'signed_in', u.last_sign_in_at is not null)
    || coalesce((select jsonb_build_object('partner_id', pu.partner_id)
                 from public.partner_users pu where pu.user_id = u.id), '{}'::jsonb)
  from auth.users u where lower(u.email) = lower(p_email)
  order by u.created_at limit 1;
$$;

create function public.note_sign_in_link(p_user_id uuid, p_by uuid) returns void
language sql security definer set search_path = '' as $$
  insert into public.audit_log (actor_id, actor_kind, action, target_type, target_id)
  values (p_by, 'staff', 'sign_in_link_sent', 'account', p_user_id::text);
$$;
grant execute on function public.note_sign_in_link(uuid, uuid) to service_role;

-- For a phone that is flat or left at home: the host picks the guest off their
-- own list. Same rules as a ticket, and noted.
create function public.partner_check_in_guest(event_id uuid, guest_ref text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_partner uuid := public.require_partner();
  v_code text;
  v_out jsonb;
begin
  select r.ticket_code into v_code
  from public.event_rsvps r
  join public.events e on e.id = r.event_id and e.partner_id = v_partner
  where e.id = partner_check_in_guest.event_id
    and r.guest_ref = partner_check_in_guest.guest_ref;
  if v_code is null then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'Nobody like that is on this list.';
  end if;
  v_out := public.partner_check_in(partner_check_in_guest.event_id, v_code);
  if not (v_out ->> 'already')::boolean then
    perform public.audit('partner', 'event_check_in_by_list', 'event',
      partner_check_in_guest.event_id::text,
      jsonb_build_object('guest_ref', partner_check_in_guest.guest_ref));
  end if;
  return v_out;
end $$;
grant execute on function public.partner_check_in_guest(uuid, text) to authenticated;

-- Says when the host's events are not being shown: not yet vetted, or on hold.
-- It never says why something is on hold.
create or replace function public.partner_dashboard() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_partner uuid := public.require_partner();
  v_month timestamptz := public.ist_month(now())::timestamp at time zone 'Asia/Kolkata';
begin
  return jsonb_build_object(
    'partner', (select jsonb_build_object('id', p.id, 'name', p.name, 'kind', p.kind,
                  'city_code', p.city_code, 'share_bps', p.share_bps,
                  'share_months', p.share_months,
                  'vetted', p.vetted_at is not null and public.vetting_complete(p.vetting),
                  'on_hold', public.partner_is_held(p.id),
                  'events_visible', public.partner_is_live(p.id))
                from public.partners p where p.id = v_partner),
    'month', public.partner_figures(v_partner, v_month),
    'all_time', public.partner_figures(v_partner, '-infinity'),
    'referral', (select jsonb_build_object('code', c.code,
                   'url', public.partner_code_json(c.code) ->> 'url')
                 from public.partner_codes c
                 where c.partner_id = v_partner and c.event_id is null and c.is_active
                   and (c.max_uses is null or c.uses < c.max_uses)
                 order by c.created_at, c.code limit 1),
    'upcoming', coalesce((
      select jsonb_agg(public.partner_event_json(e.id) order by e.starts_at, e.id)
      from public.events e
      where e.partner_id = v_partner and e.cancelled_at is null and e.ends_at > now()),
      '[]'::jsonb));
end $$;

---------------------------------------------------------------------------
-- After a restore
---------------------------------------------------------------------------
-- `mila restore` reads public.erasures (user_id_hash, erased_at) from the
-- database it is about to replace and hands the rows back afterwards, so nobody
-- erased since the backup returns with it. The nightly erasure does the rest.
create function public.replay_erasures(p_erasures jsonb) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_row record;
  v_count int := 0;
begin
  insert into public.erasures (user_id_hash, erased_at)
  select x.user_id_hash, coalesce(x.erased_at, now())
  from jsonb_to_recordset(coalesce(p_erasures, '[]'::jsonb))
    as x(user_id_hash text, erased_at timestamptz)
  where x.user_id_hash ~ '^[0-9a-f]{64}$'
  on conflict (user_id_hash) do nothing;

  for v_row in
    select p.id from public.profiles p
    where exists (select 1 from public.erasures e
                  where e.user_id_hash
                        = encode(sha256(convert_to(p.id::text, 'utf8')), 'hex'))
      and not public.is_staff_account(p.id)
  loop
    perform public.schedule_erasure(v_row.id, now());
    -- Marked as already under way: the member can't take this one back.
    update public.profiles p set erasing_at = 'epoch' where p.id = v_row.id;
    v_count := v_count + 1;
  end loop;
  return v_count;
end $$;
grant execute on function public.replay_erasures(jsonb) to service_role;
