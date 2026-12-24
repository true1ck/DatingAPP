-- The safety team's records: notes and priority on an open report, what became
-- of the date and the money, closed incidents that can be read again, and
-- penalties that can be taken back.

---------------------------------------------------------------------------
-- Notes, priority and waiting on an open report
---------------------------------------------------------------------------
create table public.report_notes (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references public.reports(id) on delete cascade,
  staff_id uuid references auth.users(id) on delete set null,
  text text not null check (char_length(text) between 1 and 1000),
  created_at timestamptz not null default now()
);
create index report_notes_report_idx on public.report_notes (report_id, created_at);
alter table public.report_notes enable row level security;

alter table public.reports add column waiting_since timestamptz;
comment on column public.reports.waiting_since is
  'Staff are waiting to hear back from someone before they can decide.';

create function public.admin_report_update(
  report_id uuid, note text default null, priority public.report_priority default null,
  waiting boolean default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_note text := nullif(btrim(coalesce(admin_report_update.note, ''), E' \t\r\n'), '');
  v_priority public.report_priority := admin_report_update.priority;
  v_waiting boolean := admin_report_update.waiting;
  v_report public.reports;
  v_moved boolean;
begin
  select * into v_report from public.reports r
  where r.id = admin_report_update.report_id for update;
  if v_report.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such report.';
  elsif v_report.status in ('actioned', 'dismissed') then
    raise exception using errcode = 'P0001', message = 'already_closed',
      detail = 'Someone has already closed this report.';
  elsif v_report.reported_id = v_staff then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Someone else has to handle a report about you.';
  elsif char_length(v_note) > 1000 then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = 'Keep it under 1000 characters.';
  end if;
  v_moved := v_priority is not null and v_priority <> v_report.priority;
  if v_moved and (v_note is null or char_length(v_note) < 5) then
    raise exception using errcode = 'P0001', message = 'note_required',
      detail = 'Say why the priority changes, in at least 5 characters.';
  elsif not v_moved and v_note is null
        and (v_waiting is null or v_waiting = (v_report.waiting_since is not null)) then
    raise exception using errcode = 'P0001', message = 'nothing_to_record',
      detail = 'Write a note, change the priority or mark it as waiting.';
  end if;

  if v_note is not null then
    insert into public.report_notes (report_id, staff_id, text)
    values (v_report.id, v_staff, v_note);
  end if;
  update public.reports r set
    priority = case when v_moved then v_priority else r.priority end,
    -- Raised: the shorter time runs from now. Lowered: from when it came in.
    respond_by = case
      when not v_moved then r.respond_by
      when v_priority < v_report.priority then public.report_deadline(v_priority, now())
      else public.report_deadline(v_priority, r.created_at) end,
    waiting_since = case
      when v_waiting is null then r.waiting_since
      when v_waiting then coalesce(r.waiting_since, now()) end
  where r.id = v_report.id
  returning * into v_report;

  if v_moved then
    perform public.resolve_alert('report:' || v_report.id);
    if v_priority = 'p0' then
      perform public.raise_alert('report_p0', 'p0', 'report:' || v_report.id,
        'A report was raised to P0: answer within 15 minutes. Open the safety queue.',
        jsonb_build_object('report_id', v_report.id));
    elsif v_priority = 'p1' and v_report.status = 'open' then
      perform public.raise_alert('report_p1', 'warn', 'report:' || v_report.id,
        'A P1 report is waiting in the safety queue.',
        jsonb_build_object('report_id', v_report.id));
    end if;
  end if;
  perform public.audit('staff', 'report_updated', 'report', v_report.id::text,
    jsonb_build_object('priority', case when v_moved then v_priority end,
                       'waiting', v_waiting, 'noted', v_note is not null));
  return jsonb_build_object('priority', v_report.priority, 'respond_by', v_report.respond_by,
    'waiting_since', v_report.waiting_since);
end $$;
grant execute on function public.admin_report_update(
  uuid, text, public.report_priority, boolean) to authenticated;

---------------------------------------------------------------------------
-- What became of the date
---------------------------------------------------------------------------
create or replace function public.venue_brief(p_date_id uuid, p_sharer uuid, p_other uuid default null)
returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'date_id', d.id, 'venue_name', v.name, 'venue_address', v.address,
    'starts_at', s.starts_at,
    'status', d.status, 'cancelled_at', d.cancelled_at, 'cancel_kind', d.cancel_kind,
    'share_link_active', exists (
      select 1 from public.share_links l
      where l.date_id = d.id and l.user_id = p_sharer and l.revoked_at is null
        and l.expires_at > now()),
    'other', (select jsonb_build_object('id', o.id, 'first_name', o.first_name)
              from public.profiles o where o.id = p_other))
  from public.dates d
  join public.venue_slots s on s.id = d.slot_id
  join public.venues v on v.id = s.venue_id
  where d.id = p_date_id;
$$;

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

---------------------------------------------------------------------------
-- Closed incidents
---------------------------------------------------------------------------
create function public.incident_record(p_checkin_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'checkin_id', c.id, 'date_id', c.date_id, 'reason', c.reason, 'priority', c.priority,
    'opened_at', c.escalated_at, 'resolved_at', c.resolved_at, 'outcome', c.outcome,
    'note', c.resolution_note,
    'handled_by', (select u.email from auth.users u
                   where u.id = coalesce(c.resolved_by, c.claimed_by)),
    'member', (select jsonb_build_object('id', p.id, 'first_name', p.first_name)
               from public.profiles p where p.id = c.user_id),
    'other', (select jsonb_build_object('id', p.id, 'first_name', p.first_name)
              from public.profiles p
              where p.id = public.other_of_date(c.date_id, c.user_id)),
    'venue_name', v.name, 'starts_at', s.starts_at)
  from public.date_checkins c
  join public.dates d on d.id = c.date_id
  left join public.venue_slots s on s.id = d.slot_id
  left join public.venues v on v.id = s.venue_id
  where c.id = p_checkin_id and c.escalated_at is not null;
$$;

create function public.admin_closed_incidents() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'safety']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(public.incident_record(x.id) order by x.resolved_at desc)
    from (
      select c.id, c.resolved_at from public.date_checkins c
      where c.escalated_at is not null and c.resolved_at is not null
      order by c.resolved_at desc limit 100
    ) x), '[]'::jsonb);
end $$;
grant execute on function public.admin_closed_incidents() to authenticated;

create function public.admin_incident(checkin_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_record jsonb;
begin
  perform public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_record := public.incident_record(admin_incident.checkin_id);
  if v_record is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such incident.';
  end if;
  perform public.audit('staff', 'incident_viewed', 'checkin', admin_incident.checkin_id::text);
  return v_record;
end $$;
grant execute on function public.admin_incident(uuid) to authenticated;

---------------------------------------------------------------------------
-- Taking back a no-show penalty
---------------------------------------------------------------------------
-- With `date_id`, the no-show recorded against the member on that date is
-- reversed; without it, only the pause on new introductions is ended.
create function public.admin_lift_penalty(user_id uuid, note text, date_id uuid default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_uid uuid := admin_lift_penalty.user_id;
  v_date uuid := admin_lift_penalty.date_id;
  v_note text := nullif(btrim(coalesce(admin_lift_penalty.note, '')), '');
  v_p public.profiles;
  v_claimant uuid;
begin
  if v_uid = v_staff then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Someone else has to lift your own penalty.';
  elsif v_note is null or char_length(v_note) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 500 characters.';
  end if;
  select * into v_p from public.profiles p where p.id = v_uid for update;
  if v_p.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  end if;

  if v_date is null then
    if v_p.cooldown_until is null or v_p.cooldown_until <= now() then
      raise exception using errcode = 'P0001', message = 'nothing_to_lift',
        detail = 'New introductions aren''t paused for this member.';
    end if;
    update public.profiles p set cooldown_until = null where p.id = v_uid;
  else
    select f.user_id into v_claimant from public.feedback f
    where f.date_id = v_date and f.user_id = public.other_of_date(v_date, v_uid)
      and not f.showed_up and f.no_show_outcome in ('penalty', 'upheld')
    for update;
    if v_claimant is null then
      raise exception using errcode = 'P0001', message = 'nothing_to_lift',
        detail = 'No no-show stands against this member for that date.';
    end if;
    update public.feedback f set no_show_outcome = 'lifted'
    where f.date_id = v_date and f.user_id = v_claimant;
    update public.dates d set
      a_showed = case when i.a_id = v_uid then true else d.a_showed end,
      b_showed = case when i.b_id = v_uid then true else d.b_showed end
    from public.introductions i where d.id = v_date and i.id = d.intro_id;
    update public.profiles p set
      reliability = least(1, p.reliability + 0.2), cooldown_until = null
    where p.id = v_uid;
  end if;
  perform public.enqueue_notification(v_uid, 'staff_message', jsonb_build_object('text',
    'We''ve looked again: new introductions are no longer paused.'), 'push');
  perform public.audit('staff', 'penalty_lifted', 'profile', v_uid::text,
    jsonb_build_object('note', v_note, 'date_id', v_date));
  return jsonb_build_object('cooldown_until', null);
end $$;
grant execute on function public.admin_lift_penalty(uuid, text, uuid) to authenticated;

---------------------------------------------------------------------------
-- Reporting someone after they have ended contact
---------------------------------------------------------------------------
-- `report_user` already allows it; the date it is done from has to be listed.
-- `member_card` gives that date the same blank card as a closed account.
CREATE OR REPLACE FUNCTION public.get_dates()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_uid uuid := public.require_member();
begin
  return (
    with mine as (
      select d.id, d.status, d.created_at, d.cancelled_at, s.starts_at,
        d.status in ('completed', 'no_show', 'cancelled')
          or (d.status = 'booked' and s.starts_at + interval '3 hours' <= now()
              and exists (select 1 from public.feedback f
                          where f.date_id = d.id and f.user_id = v_uid)) as done,
        case when i.a_id = v_uid then i.b_id else i.a_id end as other
      from public.dates d
      join public.introductions i on i.id = d.intro_id and v_uid in (i.a_id, i.b_id)
      left join public.venue_slots s on s.id = d.slot_id
    ),
    past as (
      select m.id, coalesce(m.starts_at, m.cancelled_at, m.created_at) as at from mine m
      where m.done
        -- A blocked person's old dates disappear, unless money was involved.
        and (not public.pair_is_blocked(v_uid, m.other) or exists (
          select 1 from public.payments p where p.date_id = m.id and p.user_id = v_uid)
          -- When it was the other one who ended contact, a date that was booked
          -- stays for a while as a blank card, so it can still be reported.
          or (not public.contact_ended_by(v_uid, m.other)
              and coalesce(m.starts_at, m.cancelled_at, m.created_at)
                  > now() - interval '90 days'
              and exists (select 1 from public.conversations c where c.date_id = m.id)))
      order by 2 desc limit 50
    )
    select jsonb_build_object(
      'upcoming', coalesce((
        select jsonb_agg(public.date_card(m.id, v_uid)
                         order by coalesce(m.starts_at, m.created_at), m.id)
        from mine m where not m.done), '[]'::jsonb),
      'past', coalesce((
        select jsonb_agg(public.date_card(p.id, v_uid) order by p.at desc, p.id)
        from past p), '[]'::jsonb)));
end $function$;

---------------------------------------------------------------------------
-- Asking for help, at any time
---------------------------------------------------------------------------
-- A request made outside the day's check-in window is kept apart from the
-- check-in itself, so the check-in on the day still runs.
alter table public.date_checkins add column outside_window boolean not null default false;
alter table public.date_checkins drop constraint date_checkins_date_id_user_id_key;
alter table public.date_checkins add constraint date_checkins_one_per_date
  unique (date_id, user_id, outside_window);
grant select (outside_window) on public.date_checkins to authenticated;

CREATE OR REPLACE FUNCTION public.checkin(date_id uuid, answer text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
declare
  v_uid uuid := public.require_member();
  v_answer text := checkin.answer;
  v_date record;
  v_row public.date_checkins;
  v_in_window boolean;
begin
  select d.id, d.status, s.starts_at into v_date
  from public.dates d
  join public.introductions i on i.id = d.intro_id
  left join public.venue_slots s on s.id = d.slot_id
  where d.id = checkin.date_id and v_uid in (i.a_id, i.b_id);
  if not found then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such date.';
  end if;
  if v_answer is null or v_answer not in ('all_good', 'left', 'need_help') then
    raise exception using errcode = 'P0001', message = 'invalid_answer',
      detail = 'Choose one of the answers.';
  end if;
  v_in_window := coalesce(now() between v_date.starts_at - interval '1 hour'
                              and v_date.starts_at + interval '12 hours', false);
  -- Help can be asked for at any time once there is a time and a place, also
  -- for a day or so after the date was called off.
  if v_date.starts_at is null
     or not (case
       when v_answer = 'need_help' then v_date.status in ('booked', 'completed')
         or (v_date.status = 'cancelled' and now() <= v_date.starts_at + interval '12 hours')
       else v_in_window and v_date.status in ('booked', 'completed') end) then
    raise exception using errcode = 'P0001', message = 'not_today',
      detail = 'Check-in opens an hour before your date. If you''re in danger, call 112.';
  end if;

  insert into public.date_checkins (date_id, user_id, due_at, outside_window)
  values (v_date.id, v_uid, v_date.starts_at + interval '45 minutes', not v_in_window)
  on conflict (date_id, user_id, outside_window) do nothing;
  select * into v_row from public.date_checkins c
  where c.date_id = v_date.id and c.user_id = v_uid and c.outside_window = not v_in_window
  for update;

  update public.date_checkins c set answer = v_answer, answered_at = now()
  where c.id = v_row.id;

  if v_answer = 'need_help' then
    if v_row.reason is distinct from 'need_help' or v_row.resolved_at is not null then
      update public.date_checkins c set reason = 'need_help', priority = 'p0',
        escalated_at = now(), respond_by = public.report_deadline('p0', now()),
        resolved_at = null, resolved_by = null, outcome = null, resolution_note = null
      where c.id = v_row.id;
      -- Its own key: an acknowledged "missed" alert must not silence this.
      perform public.resolve_alert('help:' || v_row.id);
      perform public.raise_alert('checkin_help', 'p0', 'help:' || v_row.id,
        'A member asked for help on a date. Call them now: open the safety queue.',
        jsonb_build_object('checkin_id', v_row.id));
    end if;
  elsif v_row.escalated_at is not null and v_row.resolved_at is null
        and v_row.reason <> 'need_help' then
    -- A missed check-in answered late. Someone who asked for help stays open
    -- until a person has spoken to them: a tap must not cancel that.
    update public.date_checkins c set resolved_at = now() where c.id = v_row.id;
    perform public.resolve_alert('checkin:' || v_row.id);
  end if;

  return jsonb_build_object(
    'checkin', (select jsonb_build_object('due_at', c.due_at, 'answered_at', c.answered_at,
                  'answer', c.answer)
                from public.date_checkins c where c.id = v_row.id),
    'emergency_number', public.cfg('emergency_number'));
end $function$;

CREATE OR REPLACE FUNCTION public.dates_sync_checkins()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_start timestamptz;
begin
  if tg_op = 'UPDATE' and new.status = old.status
     and new.slot_id is not distinct from old.slot_id then
    return null;
  end if;
  if new.status = 'booked' and new.slot_id is not null then
    select s.starts_at into v_start from public.venue_slots s where s.id = new.slot_id;
    insert into public.date_checkins as c (date_id, user_id, due_at)
    select new.id, m.user_id, v_start + interval '45 minutes'
    from public.introductions i
    cross join lateral (values (i.a_id), (i.b_id)) as m(user_id)
    where i.id = new.intro_id
    on conflict (date_id, user_id, outside_window) do update
      set due_at = excluded.due_at, reminded_at = null, followup_at = null
      where c.due_at <> excluded.due_at and c.answered_at is null and c.escalated_at is null;
    update public.share_links set expires_at = v_start + interval '12 hours'
    where date_id = new.id and revoked_at is null;
  elsif new.status <> 'completed' then
    delete from public.date_checkins c
    where c.date_id = new.id and c.answered_at is null and c.escalated_at is null;
  end if;
  return null;
end $function$;

-- An open request made outside the window is what the member sees until then.
CREATE OR REPLACE FUNCTION public.date_card(p_date_id uuid, p_viewer uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_date public.dates;
  v_intro public.introductions;
  v_other uuid;
  v_slot public.venue_slots;
  v_tz text;
  v_payment public.payments;
  v_live boolean;
  v_other_ok boolean;
  v_step text;
  v_payer text;
  v_chat record;
  v_paid boolean;
  v_can_cancel boolean;
  v_given boolean;
begin
  select * into v_date from public.dates d where d.id = p_date_id;
  select * into v_intro from public.introductions i where i.id = v_date.intro_id;
  v_other := case when v_intro.a_id = p_viewer then v_intro.b_id else v_intro.a_id end;
  select c.timezone into v_tz from public.cities c where c.code = v_intro.city_code;
  if v_date.slot_id is not null then
    select * into v_slot from public.venue_slots s where s.id = v_date.slot_id;
  end if;
  v_live := v_date.slot_id is not null and (v_date.status = 'pending_payment'
    or (v_date.status = 'pending_slot' and v_date.held_until > now()));
  v_live := coalesce(v_live, false);
  v_other_ok := public.member_can_meet(v_other)
    and not public.pair_is_blocked(p_viewer, v_other);
  v_given := exists (select 1 from public.feedback f
                     where f.date_id = v_date.id and f.user_id = p_viewer);

  v_step := case v_date.status
    when 'pending_payment' then
      case when v_date.payer_id = p_viewer then 'pay' else 'wait_for_payment' end
    when 'booked' then case
      when v_slot.starts_at + interval '3 hours' <= now() then
        case when v_given then 'completed' else 'feedback_due' end
      when (v_slot.starts_at at time zone v_tz)::date = (now() at time zone v_tz)::date
        or v_slot.starts_at - interval '3 hours' <= now() then 'today'
      else 'booked' end
    when 'pending_slot' then case
      when v_live then
        case when v_date.held_by = p_viewer then 'wait_for_other' else 'confirm_slot' end
      when v_other_ok and v_date.book_by > now() and exists (
          select 1 from unnest(v_date.offered_slot_ids) as o(id)
          where public.slot_bookable(o.id, v_intro.id)) then 'choose_slot'
      else 'no_slots_yet' end
    else v_date.status::text
  end;

  v_payer := case
    when v_date.payer_id is not null then
      case when v_date.payer_id = p_viewer then 'me' else 'other' end
    when v_date.status not in ('pending_slot', 'pending_payment') or not public.payments_on()
      then 'nobody'
    when public.owes_date_pass(p_viewer) and public.owes_date_pass(v_other) then
      case when not v_live then 'first_to_pick'
           when v_date.picked_by = p_viewer then 'me' else 'other' end
    when public.owes_date_pass(p_viewer) then 'me'
    when public.owes_date_pass(v_other) then 'other'
    else 'nobody'
  end;

  -- Only ever the viewer's own payment: the open one while they are being asked
  -- to pay, otherwise money that was actually received.
  select * into v_payment from public.payments p
  where p.date_id = v_date.id and p.user_id = p_viewer and p.purpose = 'date_pass'
    and case when v_date.status = 'pending_payment' then p.status in ('created', 'authorized')
             else p.status in ('captured', 'refunded', 'partially_refunded') end
  order by (p.status = 'captured') desc, p.created_at desc, p.id desc limit 1;

  v_paid := exists (select 1 from public.payments p
                    where p.date_id = v_date.id and p.user_id = p_viewer
                      and p.purpose = 'date_pass' and p.status = 'captured');
  v_can_cancel := v_date.status in ('pending_slot', 'pending_payment', 'booked')
    and (v_slot.id is null or v_slot.starts_at > now());

  select * into v_chat from public.date_chat_state(v_date.id, p_viewer);

  return jsonb_build_object(
    'date_id', v_date.id,
    'intro_id', v_date.intro_id,
    'other', public.member_card(v_other,
      not public.pair_is_blocked(p_viewer, v_other) and exists (
        select 1 from public.profiles p where p.id = v_other and p.deleted_at is null
          and p.onboarding_state not in ('banned', 'deleted'))),
    'status', v_date.status,
    'step', v_step,
    'slot', case when v_slot.id is not null
      and (v_live or v_date.status not in ('pending_slot', 'pending_payment')) then
      public.slot_json(v_slot.id, p_viewer, v_slot.cancelled_at is null,
                       case when v_other_ok then v_other end) end,
    'held_by_me', case when v_live then coalesce(v_date.held_by = p_viewer, false) end,
    'held_until', case when v_live then
      case when v_date.status = 'pending_payment' then v_date.pay_by else v_date.held_until end end,
    'book_by', case when v_date.status = 'pending_slot' then v_date.book_by end,
    'payer', v_payer,
    'payment', case
      when v_payment.id is not null then jsonb_build_object(
        'payment_id', v_payment.id, 'amount_paise', v_payment.amount_paise, 'currency', 'INR',
        'status', v_payment.status, 'receipt_number', v_payment.invoice_number,
        'refund', public.refund_json(v_payment.id))
      when v_date.status = 'pending_payment' and v_date.payer_id = p_viewer then
        jsonb_build_object('payment_id', null,
          'amount_paise', (public.cfg('date_pass_price_paise') #>> '{}')::int,
          'currency', 'INR', 'status', null, 'receipt_number', null, 'refund', null)
    end,
    'conversation_id', v_chat.conversation_id,
    'chat_open', v_chat.chat_open,
    'unread', v_chat.unread,
    'cancelled_by', case when v_date.status = 'cancelled' then case
      when v_date.cancel_kind = 'venue' then 'venue'
      when v_date.cancel_kind = 'lapsed' then 'lapsed'
      when v_date.cancelled_by = p_viewer then 'me'
      when v_date.cancel_kind = 'member' then 'other'
      else 'mila' end end,
    'cancel_policy', jsonb_build_object(
      'can_cancel', v_can_cancel,
      'refund_if_i_cancel_now',
        case when v_can_cancel then public.refund_due(v_date.id, p_viewer)
             else 'not_applicable' end,
      'free_until', case when v_can_cancel and v_paid and v_slot.id is not null
                         then v_slot.starts_at - interval '6 hours' end),
    'checkin', (
      select jsonb_build_object('due_at', c.due_at, 'answered_at', c.answered_at,
                                'answer', c.answer)
      from public.date_checkins c where c.date_id = v_date.id and c.user_id = p_viewer
      order by (c.outside_window and c.resolved_at is null and not coalesce(
                  now() between v_slot.starts_at - interval '1 hour'
                    and v_slot.starts_at + interval '12 hours', false)) desc,
               c.outside_window
      limit 1),
    'feedback_given', v_given,
    'created_at', v_date.created_at);
end $function$;

-- A friend's view follows whichever of the two is still being looked after.
CREATE OR REPLACE FUNCTION public.get_shared_date(token text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'first_name', p.first_name,
    'venue_name', v.name,
    'venue_address', v.address,
    'starts_at', s.starts_at,
    'duration_min', s.duration_min,
    'checkin', case
      when c.escalated_at is not null and c.resolved_at is null then 'following_up'
      when c.reason = 'need_help' and c.outcome is distinct from 'safe' then 'following_up'
      when c.answer = 'left' then 'left'
      when c.answer = 'all_good' or c.outcome = 'safe' then 'all_good'
      when c.reason is not null and c.outcome is not null then 'following_up'
      when now() < coalesce(c.due_at, s.starts_at + interval '45 minutes') then 'not_due'
      else 'waiting' end,
    'expires_at', l.expires_at)
  from public.share_links l
  join public.dates d on d.id = l.date_id and d.status in ('booked', 'completed')
  join public.venue_slots s on s.id = d.slot_id
  join public.venues v on v.id = s.venue_id
  join public.profiles p on p.id = l.user_id
    and p.onboarding_state not in ('banned', 'deleted')
  left join lateral (
    select x.* from public.date_checkins x where x.date_id = d.id and x.user_id = l.user_id
    order by (x.escalated_at is not null and x.resolved_at is null) desc,
             coalesce(x.reason = 'need_help' and x.outcome is distinct from 'safe', false) desc,
             x.outside_window
    limit 1) c on true
  where l.token = get_shared_date.token and l.revoked_at is null and l.expires_at > now();
$function$;

---------------------------------------------------------------------------
-- Suspending an account, and lifting it, says so
---------------------------------------------------------------------------
-- Critical, so that it can't be switched off and goes by text when no push
-- gets through.
insert into public.notification_templates (kind, channel, title, body, route, category, critical)
values
  ('account_suspended', 'push', 'Your account is suspended',
   'Chats, bookings and introductions are off while we look into a concern. If we cancel a date '
   || 'you paid for, you get all of it back. To appeal, write to us under Help.',
   '/you/help', 'general', true),
  ('account_suspended', 'sms', 'Mila',
   'Mila: your account is suspended. Open Mila to read what this means and how to appeal.',
   '/you/help', 'general', true),
  ('account_restored', 'push', 'Your account is active again',
   'The suspension is lifted. A date that was cancelled stays cancelled.',
   '/intros', 'general', true),
  ('account_restored', 'sms', 'Mila', 'Mila: your account is active again. Open Mila to carry on.',
   '/intros', 'general', true);

-- Whatever set or cleared it. A closed account hears nothing from here.
create function public.profiles_tell_suspension() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.onboarding_state not in ('banned', 'deleted') and new.deleted_at is null then
    perform public.enqueue_notification(new.id,
      case when new.suspended_at is null then 'account_restored' else 'account_suspended' end,
      jsonb_build_object('dedupe', clock_timestamp()::text));
  end if;
  return null;
end $$;
create trigger profiles_suspension_notice after update of suspended_at on public.profiles
  for each row when ((old.suspended_at is null) <> (new.suspended_at is null))
  execute function public.profiles_tell_suspension();

-- `suspended` now means suspended by staff; `on_hold` is what shows the
-- on-hold screen, and is also true while a serious report is open.
CREATE OR REPLACE FUNCTION public.get_week_intros()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
    'suspended', public.member_is_suspended(v_uid),
    'on_hold', not public.member_can_meet(v_uid),
    'last_drop', v_last_drop,
    'reveal', v_reveal);
end $function$;
