-- A report a reviewer sent to safety read as raised automatically, and the
-- person the messages were written to was "Someone". A report closed by mistake
-- could not be opened again, and the reviewer never heard what became of theirs.

-- Who sent this report to safety, when a member of staff did. A report a reviewer
-- only added to, raised by a member or by the server, is not theirs.
create function public.report_raised_by_staff(p_report public.reports) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('by', u.email, 'at', x.at)
  from (
    -- A held item sent on: written in the same moment as its report (0106).
    select e.staff_id, e.created_at as at from public.moderation_escalations e
    where e.report_id = (p_report).id and e.created_at = (p_report).created_at
    union all
    -- A profile sent on from the review queue (0034).
    select a.actor_id, a.created_at from public.audit_log a
    where a.action = 'profile_sent_to_safety' and a.target_id = (p_report).reported_id::text
      and a.meta ->> 'report_id' = (p_report).id::text
  ) x
  left join auth.users u on u.id = x.staff_id
  where (p_report).reporter_id is null
  limit 1;
$$;

-- For a report nobody made about a chat or a note: the one it was written to.
create function public.report_other_person(p_report public.reports) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', p.id, 'first_name', nullif(btrim(p.first_name), ''),
    'phone_e164', d.phone_e164)
  from public.profiles p
  left join public.private_details d on d.user_id = p.id
  where (p_report).reporter_id is null and p.id = case (p_report).context_type
    when 'chat' then (
      select case when c.a_id = (p_report).reported_id then c.b_id else c.a_id end
      from public.conversations c
      where c.id = (p_report).context_id and (p_report).reported_id in (c.a_id, c.b_id))
    when 'intro' then (
      select case when i.a_id = (p_report).reported_id then i.b_id else i.a_id end
      from public.introductions i
      where i.id = (p_report).context_id and (p_report).reported_id in (i.a_id, i.b_id))
  end;
$$;

-- As before (0036), saying when staff raised it.
create or replace function public.safety_report_item(p_report public.reports) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_date uuid;
begin
  -- The date the report points at, or else the latest one between the two.
  select d.id into v_date
  from public.dates d
  join public.introductions i on i.id = d.intro_id
  left join public.conversations c on c.date_id = d.id
  where d.slot_id is not null
    and i.a_id = least(p_report.reporter_id, p_report.reported_id)
    and i.b_id = greatest(p_report.reporter_id, p_report.reported_id)
  order by coalesce(d.id = p_report.context_id or c.id = p_report.context_id, false) desc,
           d.created_at desc
  limit 1;

  return jsonb_build_object(
    'item', 'report', 'id', p_report.id, 'priority', p_report.priority,
    'category', p_report.category, 'opened_at', p_report.created_at,
    'respond_by', p_report.respond_by,
    'overdue', p_report.status in ('open', 'in_review') and now() > p_report.respond_by,
    'status', p_report.status, 'assigned_to', p_report.assigned_to,
    'waiting_since', p_report.waiting_since,
    'raised_by_staff', public.report_raised_by_staff(p_report),
    'reporter', (
      select jsonb_build_object('id', p.id, 'first_name', p.first_name,
                                'phone_e164', d.phone_e164)
      from public.profiles p left join public.private_details d on d.user_id = p.id
      where p.id = p_report.reporter_id),
    'reported', (
      select jsonb_build_object('id', p.id, 'first_name', p.first_name,
        'open_reports', (select count(*) from public.reports r
                         where r.reported_id = p.id and r.status in ('open', 'in_review')))
      from public.profiles p where p.id = p_report.reported_id),
    'date', public.venue_brief(v_date, p_report.reporter_id, p_report.reported_id),
    'details', p_report.details);
end $$;

-- As before (0036), naming the other person where nobody raised it.
create or replace function public.admin_report(report_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_report public.reports;
  v_claimant uuid;
  v_item jsonb;
  v_date uuid;
begin
  perform public.require_staff(array['owner', 'safety']::public.staff_role[]);
  select * into v_report from public.reports r where r.id = admin_report.report_id;
  if v_report.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such report.';
  end if;
  v_claimant := public.no_show_claimant(v_report);
  v_item := public.safety_report_item(v_report);
  v_date := (v_item -> 'date' ->> 'date_id')::uuid;
  perform public.audit('staff', 'report_viewed', 'report', v_report.id::text);
  return v_item || jsonb_build_object(
    'other_person', public.report_other_person(v_report),
    'resolution', v_report.resolution,
    'closed', case when v_report.resolved_at is not null then jsonb_build_object(
      'at', v_report.resolved_at,
      'by', (select u.email from auth.users u where u.id = v_report.resolved_by)) end,
    'notes', coalesce((
      select jsonb_agg(jsonb_build_object('text', n.text, 'at', n.created_at,
               'by', (select u.email from auth.users u where u.id = n.staff_id))
             order by n.created_at, n.id)
      from public.report_notes n where n.report_id = v_report.id), '[]'::jsonb),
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
    -- What each of the two paid for the date in question.
    'date_payments', coalesce((
      select jsonb_agg(jsonb_build_object('user_id', p.user_id, 'payment_id', p.id,
               'amount_paise', p.amount_paise, 'status', p.status, 'refundable_paise',
               public.admin_payment_json(p.id) -> 'refundable_paise') order by p.created_at)
      from public.payments p
      where p.date_id = v_date and p.purpose = 'date_pass'
        and p.user_id in (v_report.reporter_id, v_report.reported_id)
        and p.status in ('captured', 'partially_refunded', 'refunded')), '[]'::jsonb),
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

-- A decision made by mistake can be taken up again. What was done to the member
-- (a warning, a suspension, a ban) stays until staff undo it on their page.
create function public.admin_report_reopen(report_id uuid, note text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_note text := nullif(btrim(coalesce(admin_report_reopen.note, ''), E' \t\r\n'), '');
  v_report public.reports;
begin
  select * into v_report from public.reports r
  where r.id = admin_report_reopen.report_id for update;
  if v_report.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such report.';
  elsif v_report.status in ('open', 'in_review') then
    raise exception using errcode = 'P0001', message = 'not_closed',
      detail = 'This report is open.';
  elsif v_report.reported_id is null then
    raise exception using errcode = 'P0001', message = 'account_gone',
      detail = 'That account no longer exists.';
  elsif v_report.reported_id = v_staff then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Someone else has to handle a report about you.';
  -- Money and a penalty followed these.
  elsif v_report.resolution like 'no_show %' or v_report.resolution like 'underage: %' then
    raise exception using errcode = 'P0001', message = 'final_decision',
      detail = 'This decision can''t be opened again.';
  elsif v_note is null or char_length(v_note) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'note_required',
      detail = 'Say why, in 5 to 500 characters.';
  end if;
  insert into public.report_notes (report_id, staff_id, text)
  values (v_report.id, v_staff, left('Reopened: ' || v_note
    || coalesce(E'\nIt had been closed as ' || v_report.resolution, ''), 1000));
  update public.reports r set status = 'in_review', assigned_to = v_staff, resolution = null,
    resolved_at = null, resolved_by = null, waiting_since = null,
    respond_by = public.report_deadline(r.priority, now())
  where r.id = v_report.id;
  perform public.audit('staff', 'report_reopened', 'report', v_report.id::text,
    jsonb_build_object('note', v_note, 'was', v_report.resolution));
  return jsonb_build_object('status', 'in_review');
end $$;
grant execute on function public.admin_report_reopen(uuid, text) to authenticated;

-- What reviewers sent to safety, and what safety decided: open ones, and those
-- closed in the last 30 days. The decision, not safety's note.
create index audit_log_sent_to_safety_idx on public.audit_log (created_at)
  where action = 'profile_sent_to_safety';

create function public.admin_sent_to_safety() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(x.item order by x.at desc) from (
      select s.at, jsonb_build_object(
        'report_id', r.id, 'user_id', r.reported_id,
        -- The held items the decision is about, for the page that lists them.
        'queue_ids', (select coalesce(jsonb_agg(e.queue_id), '[]'::jsonb)
                      from public.moderation_escalations e where e.report_id = r.id),
        'first_name', nullif(btrim(p.first_name), ''), 'category', r.category,
        'sent_at', s.at,
        'sent_by', (select u.email from auth.users u where u.id = s.staff_id),
        'mine', coalesce(s.staff_id = auth.uid(), false),
        'open', r.status in ('open', 'in_review'),
        'decision', case when r.status in ('actioned', 'dismissed')
                         then split_part(r.resolution, ':', 1) end,
        'decided_at', r.resolved_at,
        'decided_by', (select u.email from auth.users u where u.id = r.resolved_by)) as item
      from (
        -- The latest time each report was sent.
        select distinct on (y.report_id) y.report_id, y.staff_id, y.at from (
          select e.report_id, e.staff_id, e.created_at as at
          from public.moderation_escalations e
          union all
          select (a.meta ->> 'report_id')::uuid, a.actor_id, a.created_at
          from public.audit_log a
          where a.action = 'profile_sent_to_safety' and a.created_at > now() - interval '90 days'
        ) y
        order by y.report_id, y.at desc
      ) s
      join public.reports r on r.id = s.report_id
      left join public.profiles p on p.id = r.reported_id
      where r.status in ('open', 'in_review') or r.resolved_at > now() - interval '30 days'
      order by s.at desc limit 50
    ) x), '[]'::jsonb);
end $$;
grant execute on function public.admin_sent_to_safety() to authenticated;
