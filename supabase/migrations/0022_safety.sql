-- WP6, safety: check-ins, share-my-date, feedback, no-shows, reports, blocks,
-- bans and the staff tools for them.
--
-- Rules every function here keeps:
--   * rows are locked in one order: introduction, date, slot, payment,
--     conversation;
--   * nothing a member can read says who reported them;
--   * ops_alerts text carries no names or contact details.

---------------------------------------------------------------------------
-- Schema
---------------------------------------------------------------------------
alter table public.date_checkins drop constraint date_checkins_answer_check;
alter table public.date_checkins
  add constraint date_checkins_answer_check check (answer in ('all_good', 'left', 'need_help')),
  add column reminded_at timestamptz,
  add column followup_at timestamptz,
  -- Set when it becomes a safety item: why, how urgent, and what staff did.
  add column reason text check (reason in ('missed', 'need_help', 'missed_offline')),
  add column priority public.report_priority,
  add column respond_by timestamptz,
  add column resolved_at timestamptz,
  add column resolved_by uuid references auth.users(id) on delete set null,
  add column outcome text check (outcome in ('safe', 'unreachable', 'police')),
  add column resolution_note text check (char_length(resolution_note) <= 500);
create index date_checkins_due_idx on public.date_checkins (due_at)
  where answered_at is null and escalated_at is null;
create index date_checkins_open_idx on public.date_checkins (escalated_at)
  where escalated_at is not null and resolved_at is null;

-- Members see their own answer, never the staff side of it.
revoke select on public.date_checkins from authenticated;
grant select (id, date_id, user_id, due_at, answered_at, answer)
  on public.date_checkins to authenticated;

-- showed_up is about the OTHER person: "did they turn up?".
comment on column public.feedback.showed_up is 'Whether the other person turned up';
alter table public.feedback
  add column no_show_outcome text check (no_show_outcome in ('penalty', 'disputed'));
revoke select on public.feedback from authenticated;
grant select (date_id, user_id, showed_up, meet_again, matched_profile, felt_safe, comment,
  created_at) on public.feedback to authenticated;

alter table public.reports
  -- Whether, while open, it may hold the reported member back. False for people
  -- whose reports keep being dismissed, and for disagreements about no-shows.
  add column holds boolean not null default true,
  add column respond_by timestamptz,
  add column resolved_by uuid references auth.users(id) on delete set null;
create index reports_reporter_idx on public.reports (reporter_id, status, resolved_at);

-- What was said and shown when the report was made. Read through admin_report
-- only, so that every read is on the record.
create table public.report_evidence (
  report_id uuid primary key references public.reports(id) on delete cascade,
  messages jsonb not null default '[]',
  profile jsonb not null default '{}',
  captured_at timestamptz not null default now()
);
alter table public.report_evidence enable row level security;

alter table public.profiles add column banned_from public.onboarding_state;

-- GoTrue changes waiting for the member-access function (ban, unban).
create table public.access_changes (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  action text not null check (action in ('ban', 'unban')),
  created_at timestamptz not null default now(),
  claimed_at timestamptz,
  attempts int not null default 0,
  error text,
  done_at timestamptz
);
create index access_changes_due_idx on public.access_changes (created_at) where done_at is null;
alter table public.access_changes enable row level security;  -- functions only

---------------------------------------------------------------------------
-- A banned or deleted caller sees nobody, whatever their token still says.
---------------------------------------------------------------------------
create or replace function public.can_see_profile(target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.caller_is_open()
    and exists (
      select 1
      from public.introductions i
      join public.profiles p on p.id = target
      where i.status in ('sent', 'mutual', 'closed')
        and ((i.a_id = auth.uid() and i.b_id = target)
             or (i.b_id = auth.uid() and i.a_id = target))
        and p.deleted_at is null
        and p.onboarding_state not in ('banned', 'deleted'))
    and not exists (
      select 1 from public.blocks b
      where (b.blocker_id = auth.uid() and b.blocked_id = target)
         or (b.blocker_id = target and b.blocked_id = auth.uid()));
$$;

create or replace function public.is_date_participant(p_date_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.caller_is_open() and exists (
    select 1 from public.dates d
    join public.introductions i on i.id = d.intro_id
    where d.id = p_date_id and auth.uid() in (i.a_id, i.b_id));
$$;

drop policy intros_participant_read on public.introductions;
create policy intros_participant_read on public.introductions for select to authenticated
  using ((select public.caller_is_open())
         and status in ('sent', 'mutual', 'closed', 'expired')
         and (select auth.uid()) in (a_id, b_id));

---------------------------------------------------------------------------
-- Who is held back by open reports
---------------------------------------------------------------------------
create or replace function public.member_can_meet(p_user_id uuid) returns boolean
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
          and r.priority in ('p0', 'p1') and r.holds));
$$;

-- One open P0 or P1, or open reports from two different people, takes someone
-- out of matching. So does a pending "they didn't look like their photos".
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
          and r.priority in ('p0', 'p1') and r.holds)
      and (select count(distinct coalesce(r.reporter_id, r.id)) from public.reports r
           where r.reported_id = p.id and r.status in ('open', 'in_review') and r.holds) < 2
      and not exists (
        select 1 from public.moderation_queue m
        where m.item_type = 'profile' and m.user_id = p.id and m.status = 'pending'
          and m.reason = 'did_not_match_photos'));
$$;

---------------------------------------------------------------------------
-- The in-app list shows the words written for that member; the lock screen
-- keeps the general line from the template.
---------------------------------------------------------------------------
create or replace function public.get_notifications(
  before timestamptz default null, page_size int default 30
) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_member();
  v_size int := least(greatest(coalesce(get_notifications.page_size, 30), 1), 100);
  v_floor timestamptz;
begin
  -- Rows made at the same instant stay on one page, so "before" skips none.
  select n.scheduled_for into v_floor from public.notifications n
  where n.user_id = v_uid and n.channel in ('push', 'in_app') and n.kind <> 'new_message'
    and n.scheduled_for <= now()
    and (get_notifications.before is null or n.scheduled_for < get_notifications.before)
  order by n.scheduled_for desc offset v_size - 1 limit 1;

  return coalesce((
    select jsonb_agg(jsonb_build_object('id', n.id, 'kind', n.kind, 'title', n.title,
      'body', case when n.kind in ('staff_message', 'report_update')
                   then coalesce(n.payload ->> 'text', n.body) else n.body end,
      'route', n.route, 'at', n.scheduled_for, 'read', n.read_at is not null)
      order by n.scheduled_for desc, n.id)
    from public.notifications n
    where n.user_id = v_uid and n.channel in ('push', 'in_app') and n.kind <> 'new_message'
      and n.scheduled_for <= now()
      and (get_notifications.before is null or n.scheduled_for < get_notifications.before)
      and (v_floor is null or n.scheduled_for >= v_floor)), '[]'::jsonb);
end $$;

---------------------------------------------------------------------------
-- Ending a date: who gets money back, and whether the row says who did it
---------------------------------------------------------------------------
drop function public.start_refunds(uuid, uuid, text);
-- p_canceller_refund: 'rules' returns the canceller's money if they were in
-- time; 'none' keeps it (a ban).
create function public.start_refunds(
  p_date_id uuid, p_canceller uuid, p_reason text, p_canceller_refund text default 'rules'
) returns void
language sql security definer set search_path = '' as $$
  insert into public.refunds (payment_id, amount_paise, reason)
  select p.id, p.amount_paise,
    case when p.user_id = p_canceller then 'cancelled_in_time' else p_reason end
  from public.payments p
  where p.date_id = p_date_id and p.purpose = 'date_pass' and p.status = 'captured'
    and p.amount_paise > 0
    and (p_canceller is null or p.user_id is distinct from p_canceller
         or (p_canceller_refund = 'rules'
             and public.refund_due(p_date_id, p_canceller) = 'full'))
    and not exists (select 1 from public.refunds r
                    where r.payment_id = p.id and r.status <> 'failed');
$$;

drop function public.cancel_booking(uuid, text, uuid, text);
-- p_discreet leaves cancelled_by empty: members can read that column, and after
-- a block or a report it must not say who.
create function public.cancel_booking(
  p_date_id uuid, p_kind text, p_canceller uuid default null, p_reason text default null,
  p_canceller_refund text default 'rules', p_discreet boolean default false
) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_date public.dates;
  v_urgent boolean;
  v_member uuid;
begin
  select * into v_date from public.dates d where d.id = p_date_id for update;
  if v_date.status is null
     or v_date.status not in ('pending_slot', 'pending_payment', 'booked') then
    return;
  end if;
  v_urgent := coalesce((select s.starts_at < now() + interval '24 hours'
                        from public.venue_slots s where s.id = v_date.slot_id), false);
  perform public.start_refunds(p_date_id, p_canceller, case p_kind
    when 'venue' then 'venue_cancelled'
    when 'safety' then 'safety'
    when 'member' then 'cancelled_by_other'
    when 'account' then 'cancelled_by_other'
    else 'support' end, p_canceller_refund);
  if v_date.slot_id is not null then
    perform public.slot_return(v_date.slot_id);
  end if;
  update public.dates d set
    status = 'cancelled', cancel_kind = p_kind,
    cancelled_by = case when p_discreet then null else p_canceller end,
    cancel_reason = p_reason, cancelled_at = now(),
    -- Only a confirmed time is worth remembering.
    slot_id = case when d.status = 'booked' then d.slot_id end,
    held_by = null, held_until = null, pay_by = null, no_slots_since = null
  where d.id = p_date_id;

  for v_member in select public.date_members(p_date_id) loop
    if v_member is distinct from p_canceller then
      perform public.tell_date(p_date_id, v_member,
        case when p_kind = 'lapsed' then 'booking_expired' else 'date_cancelled' end,
        p_date_id::text, v_urgent);
    end if;
  end loop;
end $$;

---------------------------------------------------------------------------
-- Check-ins exist from the moment a date is booked
---------------------------------------------------------------------------
create function public.dates_sync_checkins() returns trigger
language plpgsql security definer set search_path = '' as $$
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
    on conflict (date_id, user_id) do update
      set due_at = excluded.due_at, reminded_at = null, followup_at = null
      where c.due_at <> excluded.due_at and c.answered_at is null and c.escalated_at is null;
    update public.share_links set expires_at = v_start + interval '12 hours'
    where date_id = new.id and revoked_at is null;
  elsif new.status <> 'completed' then
    delete from public.date_checkins c
    where c.date_id = new.id and c.answered_at is null and c.escalated_at is null;
  end if;
  return null;
end $$;
create trigger dates_sync_checkins after insert or update of status, slot_id on public.dates
  for each row execute function public.dates_sync_checkins();

insert into public.date_checkins (date_id, user_id, due_at)
select d.id, m.user_id, s.starts_at + interval '45 minutes'
from public.dates d
join public.introductions i on i.id = d.intro_id
join public.venue_slots s on s.id = d.slot_id
cross join lateral (values (i.a_id), (i.b_id)) as m(user_id)
where d.status = 'booked' and s.starts_at + interval '45 minutes' > now()
on conflict (date_id, user_id) do nothing;

-- Due: a push. Ten minutes on: push and SMS. Thirty: a person is paged. A clock
-- that was off for hours doesn't page anybody about last evening.
create function public.run_checkins(p_now timestamptz default now()) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_row record;
  v_key text;
  v_escalated int := 0;
begin
  for v_row in
    select c.id, c.date_id, c.user_id, c.due_at, c.reminded_at, c.followup_at
    from public.date_checkins c
    join public.dates d on d.id = c.date_id
    join public.profiles p on p.id = c.user_id
    where c.answered_at is null and c.escalated_at is null and c.due_at <= p_now
      and d.status = 'booked' and p.onboarding_state not in ('banned', 'deleted')
    order by c.due_at
    for update of c skip locked
  loop
    begin
      v_key := v_row.id::text || ':' || extract(epoch from v_row.due_at)::bigint;
      if v_row.due_at <= p_now - interval '6 hours' then
        update public.date_checkins set escalated_at = p_now, reason = 'missed_offline',
          priority = 'p1', respond_by = public.report_deadline('p1', p_now)
        where id = v_row.id;
        v_escalated := v_escalated + 1;
      else
        if v_row.due_at <= p_now - interval '10 minutes' and v_row.followup_at is null then
          perform public.tell_date(v_row.date_id, v_row.user_id, 'checkin_followup', v_key, true);
          -- And a text message, whether or not the push arrives.
          perform public.tell_date(v_row.date_id, v_row.user_id, 'checkin_followup',
            v_key || ':sms', true, 'sms');
          -- The text goes either way, so a failed push must not send a second.
          update public.notifications n set critical = (n.channel = 'sms')
          where n.user_id = v_row.user_id and n.kind = 'checkin_followup' and n.sent_at is null;
          update public.date_checkins set followup_at = p_now,
            reminded_at = coalesce(reminded_at, p_now)
          where id = v_row.id;
        elsif v_row.reminded_at is null then
          perform public.tell_date(v_row.date_id, v_row.user_id, 'checkin_due', v_key, true);
          update public.date_checkins set reminded_at = p_now where id = v_row.id;
        end if;
        if v_row.due_at <= p_now - interval '30 minutes' then
          update public.date_checkins set escalated_at = p_now, reason = 'missed',
            priority = 'p0', respond_by = public.report_deadline('p0', p_now)
          where id = v_row.id;
          perform public.raise_alert('checkin_missed', 'p0', 'checkin:' || v_row.id,
            'A member has not checked in on a date. Call them: open the safety queue.',
            jsonb_build_object('checkin_id', v_row.id));
          v_escalated := v_escalated + 1;
        end if;
      end if;
    exception when others then
      raise warning 'run_checkins: % failed: %', v_row.id, sqlerrm;
    end;
  end loop;
  return v_escalated;
end $$;

-- 09:00 the next morning, once.
create function public.ask_for_feedback(p_now timestamptz default now()) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_row record;
  v_count int := 0;
begin
  for v_row in
    select d.id as date_id, m.user_id
    from public.dates d
    join public.introductions i on i.id = d.intro_id
    join public.cities c on c.code = i.city_code
    join public.venue_slots s on s.id = d.slot_id
    cross join lateral (values (i.a_id), (i.b_id)) as m(user_id)
    where d.status in ('booked', 'completed')
      and s.starts_at > p_now - interval '4 days'
      and p_now >= (((s.starts_at at time zone c.timezone)::date + 1) + time '09:00')
                   at time zone c.timezone
      and not exists (select 1 from public.feedback f
                      where f.date_id = d.id and f.user_id = m.user_id)
      and not exists (select 1 from public.notifications n
                      where n.user_id = m.user_id and n.kind = 'feedback_due'
                        and n.payload ->> 'date_id' = d.id::text)
  loop
    perform public.tell_date(v_row.date_id, v_row.user_id, 'feedback_due', v_row.date_id::text);
    v_count := v_count + 1;
  end loop;
  return v_count;
end $$;

---------------------------------------------------------------------------
-- Reports
---------------------------------------------------------------------------
-- Four working hours, counted from 08:00 to 23:00 in India.
create function public.working_deadline(p_from timestamptz, p_work interval) returns timestamptz
language plpgsql immutable set search_path = '' as $$
declare
  v_at timestamp := p_from at time zone 'Asia/Kolkata';
  v_left interval := p_work;
  v_start timestamp;
  v_end timestamp;
begin
  loop
    v_start := greatest(v_at, v_at::date + time '08:00');
    v_end := v_at::date + time '23:00';
    if v_start < v_end then
      if v_left <= v_end - v_start then
        return (v_start + v_left) at time zone 'Asia/Kolkata';
      end if;
      v_left := v_left - (v_end - v_start);
    end if;
    v_at := (v_at::date + 1) + time '08:00';
  end loop;
  return null;  -- never reached
end $$;

create function public.report_deadline(p_priority public.report_priority, p_from timestamptz)
returns timestamptz
language sql immutable set search_path = '' as $$
  select case p_priority
    when 'p0' then p_from + interval '15 minutes'
    when 'p1' then public.working_deadline(p_from, interval '4 hours')
    else p_from + interval '48 hours' end;
$$;

-- A date between the two that is happening about now.
create function public.has_live_date(p_one uuid, p_two uuid, p_now timestamptz default now())
returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.introductions i
    join public.dates d on d.intro_id = i.id and d.status = 'booked'
    join public.venue_slots s on s.id = d.slot_id
    where i.a_id = least(p_one, p_two) and i.b_id = greatest(p_one, p_two)
      and p_now between s.starts_at - interval '1 hour' and s.starts_at + interval '4 hours');
$$;

create function public.reporter_is_unreliable(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select count(*) >= 2 from public.reports r
  where r.reporter_id = p_user_id and r.status = 'dismissed'
    and r.resolved_at > now() - interval '90 days';
$$;

create function public.reports_fill_deadline() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.respond_by := coalesce(new.respond_by,
    public.report_deadline(new.priority, new.created_at));
  return new;
end $$;
create trigger reports_deadline before insert on public.reports
  for each row execute function public.reports_fill_deadline();
update public.reports set respond_by = public.report_deadline(priority, created_at);

-- Copied now, because chats are erased and profiles change.
create function public.capture_evidence() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_messages jsonb;
  v_profile jsonb;
begin
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', m.id, 'conversation_id', m.conversation_id, 'sender_id', m.sender_id,
      'body', m.body, 'created_at', m.created_at, 'held', m.held,
      'deleted_at', m.deleted_at) order by m.created_at, m.id), '[]'::jsonb)
  into v_messages
  from (
    select x.* from public.messages x
    join public.conversations c on c.id = x.conversation_id
    where (new.reporter_id is not null
           and c.a_id = least(new.reporter_id, new.reported_id)
           and c.b_id = greatest(new.reporter_id, new.reported_id))
       -- Raised by the system: that chat, and what was refused elsewhere.
       or (new.reporter_id is null and x.sender_id = new.reported_id
           and x.held and x.created_at > now() - interval '30 days')
       or (new.reporter_id is null and c.id = new.context_id)
    order by x.created_at desc, x.id desc
    limit 50
  ) as m;

  select jsonb_build_object(
    'first_name', p.first_name, 'age', date_part('year', age(p.birth_date))::int,
    'gender', p.gender, 'city_code', p.city_code, 'job_title', p.job_title,
    'company', p.company, 'education', p.education,
    'prompts', coalesce((
      select jsonb_agg(jsonb_build_object('question', q.question, 'answer', pp.answer)
                       order by pp.position)
      from public.profile_prompts pp join public.prompts q on q.id = pp.prompt_id
      where pp.user_id = p.id), '[]'::jsonb),
    'photos', coalesce((
      select jsonb_agg(ph.storage_path order by ph.position)
      from public.photos ph where ph.user_id = p.id), '[]'::jsonb))
  into v_profile
  from public.profiles p where p.id = new.reported_id;

  insert into public.report_evidence (report_id, messages, profile)
  values (new.id, v_messages, coalesce(v_profile, '{}'::jsonb))
  on conflict (report_id) do nothing;
  return null;
end $$;
create trigger reports_evidence after insert on public.reports
  for each row execute function public.capture_evidence();

-- Kept until 180 days after the report is closed.
create function public.erase_old_evidence(p_now timestamptz default now()) returns int
language sql security definer set search_path = '' as $$
  with gone as (
    delete from public.report_evidence e using public.reports r
    where r.id = e.report_id and r.resolved_at < p_now - interval '180 days'
    returning 1)
  select count(*)::int from gone;
$$;

-- Records a report and pages whoever it needs. Callers have checked that the
-- reporter may report this person.
create function public.file_report(
  p_reporter uuid, p_reported uuid, p_context_type text, p_context_id uuid, p_category text,
  p_details text, p_priority public.report_priority, p_holds boolean default true
) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid;
  v_next timestamptz;
begin
  insert into public.reports
    (reporter_id, reported_id, context_type, context_id, category, details, priority, holds)
  values (p_reporter, p_reported, p_context_type, p_context_id, p_category, p_details,
    p_priority, p_holds and not coalesce(public.reporter_is_unreliable(p_reporter), false))
  returning id into v_id;

  if p_priority = 'p0' then
    perform public.raise_alert('report_p0', 'p0', 'report:' || v_id,
      'A P0 report is waiting: answer within 15 minutes. Open the safety queue.',
      jsonb_build_object('report_id', v_id));
  elsif p_priority = 'p1' then
    perform public.raise_alert('report_p1', 'warn', 'report:' || v_id,
      'A P1 report is waiting in the safety queue.', jsonb_build_object('report_id', v_id));
  end if;

  -- Dates with other people stay, but a person on call decides.
  if p_priority in ('p0', 'p1') then
    select min(s.starts_at) into v_next
    from public.introductions i
    join public.dates d on d.intro_id = i.id and d.status in ('pending_payment', 'booked')
    join public.venue_slots s on s.id = d.slot_id and s.starts_at > now()
    where p_reported in (i.a_id, i.b_id)
      and (p_reporter is null or p_reporter not in (i.a_id, i.b_id));
    if v_next is not null then
      perform public.raise_alert('reported_has_dates',
        case when v_next < now() + interval '48 hours' then 'p0' else 'warn' end,
        'report_dates:' || v_id,
        'A reported member has another date booked. Decide in the safety queue whether it '
        || 'goes ahead.', jsonb_build_object('report_id', v_id));
    end if;
  end if;
  return v_id;
end $$;

-- Two people stop: their introduction and chat close and any date to come is
-- cancelled. p_actor is whoever chose it (their money follows the usual rules);
-- null returns everything to both.
create function public.end_contact(p_one uuid, p_two uuid, p_actor uuid default null)
returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_intro record;
  v_date record;
  v_count int := 0;
begin
  for v_intro in
    select i.id from public.introductions i
    where i.a_id = least(p_one, p_two) and i.b_id = greatest(p_one, p_two)
    order by i.id for update
  loop
    -- Nothing already queued about each other arrives afterwards.
    delete from public.notifications n
    where n.user_id in (p_one, p_two) and n.sent_at is null
      and n.kind not in ('date_cancelled', 'booking_expired')
      and (n.payload ->> 'intro_id' = v_intro.id::text
        or n.payload ->> 'date_id' in (
             select d.id::text from public.dates d where d.intro_id = v_intro.id)
        or n.payload ->> 'conversation_id' in (
             select c.id::text from public.conversations c
             join public.dates d on d.id = c.date_id where d.intro_id = v_intro.id));

    for v_date in
      select d.id, s.starts_at from public.dates d
      left join public.venue_slots s on s.id = d.slot_id
      where d.intro_id = v_intro.id
        and d.status in ('pending_slot', 'pending_payment', 'booked')
      for update of d
    loop
      -- A date already under way runs its course, check-ins and all.
      continue when v_date.starts_at <= now();
      perform public.cancel_booking(v_date.id, 'safety', p_actor, null, 'rules', true);
      v_count := v_count + 1;
    end loop;

    update public.introductions i
    set status = case when i.status in ('proposed', 'approved', 'held') then 'cancelled'
                      else 'closed' end::public.intro_status
    where i.id = v_intro.id and i.status in ('proposed', 'approved', 'held', 'sent', 'mutual');
  end loop;

  update public.conversations c set closed_at = now()
  where c.a_id = least(p_one, p_two) and c.b_id = greatest(p_one, p_two)
    and c.closed_at is null;
  return v_count;
end $$;

-- Whether these two have crossed paths, so that one may report or block the
-- other. Blocks don't end it: people report after blocking.
create function public.members_have_met(p_one uuid, p_two uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
      select 1 from public.introductions i
      where i.a_id = least(p_one, p_two) and i.b_id = greatest(p_one, p_two)
        and i.sent_at is not null)
    or exists (
      select 1 from public.event_rsvps r1
      join public.event_rsvps r2 on r2.event_id = r1.event_id and r2.user_id = p_two
      join public.events e on e.id = r1.event_id and e.starts_at <= now()
      where r1.user_id = p_one and r1.status = 'going' and r2.status = 'going')
    or exists (
      select 1 from public.blocks k
      where (k.blocker_id = p_one and k.blocked_id = p_two)
         or (k.blocker_id = p_two and k.blocked_id = p_one));
$$;

-- Whether the thing a report points at belongs to these two.
create function public.report_context_ok(
  p_one uuid, p_two uuid, p_type text, p_id uuid
) returns boolean
language sql stable security definer set search_path = '' as $$
  select p_id is null or case p_type
    when 'profile' then p_id = p_two
    when 'intro' then exists (
      select 1 from public.introductions i
      where i.id = p_id
        and i.a_id = least(p_one, p_two) and i.b_id = greatest(p_one, p_two))
    when 'chat' then exists (
      select 1 from public.conversations c
      where c.a_id = least(p_one, p_two) and c.b_id = greatest(p_one, p_two)
        and (c.id = p_id or exists (select 1 from public.messages m
                                    where m.id = p_id and m.conversation_id = c.id)))
    when 'event' then exists (
      select 1 from public.event_rsvps r1
      join public.event_rsvps r2 on r2.event_id = r1.event_id and r2.user_id = p_two
      where r1.event_id = p_id and r1.user_id = p_one)
    else exists (
      select 1 from public.dates d join public.introductions i on i.id = d.intro_id
      where d.id = p_id
        and i.a_id = least(p_one, p_two) and i.b_id = greatest(p_one, p_two))
  end;
$$;

create function public.report_user(
  reported_id uuid, context_type text, context_id uuid, category text,
  details text default null, also_block boolean default true
) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_member();
  v_other uuid := report_user.reported_id;
  v_type text := report_user.context_type;
  v_category text := report_user.category;
  v_details text := nullif(btrim(coalesce(report_user.details, '')), '');
  v_priority public.report_priority;
  v_id uuid;
begin
  if v_other is null or v_other = v_uid or v_type is null
     or v_type not in ('profile', 'intro', 'chat', 'date', 'event', 'feedback')
     or not public.members_have_met(v_uid, v_other)
     or not public.report_context_ok(v_uid, v_other, v_type, report_user.context_id) then
    raise exception using errcode = 'P0001', message = 'not_visible',
      detail = 'This profile isn''t available.';
  end if;
  if v_category is null or v_category not in ('fake', 'harassment', 'scam', 'safety',
       'underage', 'inappropriate', 'no_show', 'other') then
    raise exception using errcode = 'P0001', message = 'invalid_category',
      detail = 'Choose what happened.';
  end if;
  if char_length(v_details) > 1000 then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = 'Keep it under 1000 characters.';
  end if;
  if not public.consume_rate_limit(v_uid, 'report', 10, 86400) then
    raise exception using errcode = 'P0001', message = 'rate_limited',
      detail = 'You''ve reached today''s limit. If you''re in danger, call 112.';
  end if;

  v_priority := case
    when v_category = 'underage' then 'p0'
    when v_category = 'safety' and v_type <> 'feedback'
         and public.has_live_date(v_uid, v_other) then 'p0'
    when v_category in ('safety', 'harassment', 'scam', 'fake') then 'p1'
    else 'p2' end::public.report_priority;
  v_id := public.file_report(v_uid, v_other, v_type, report_user.context_id, v_category,
    v_details, v_priority);

  if coalesce(report_user.also_block, true) then
    insert into public.blocks (blocker_id, blocked_id) values (v_uid, v_other)
    on conflict do nothing;
  end if;
  if v_priority in ('p0', 'p1') then
    perform public.end_contact(v_uid, v_other);
  elsif coalesce(report_user.also_block, true) then
    perform public.end_contact(v_uid, v_other, v_uid);
  end if;
  return jsonb_build_object('report_id', v_id,
    'reference', 'R-' || upper(left(replace(v_id::text, '-', ''), 8)));
end $$;
grant execute on function public.report_user(uuid, text, uuid, text, text, boolean)
  to authenticated;

create function public.block_user(blocked_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_member();
  v_other uuid := block_user.blocked_id;
begin
  if v_other is null or v_other = v_uid or not public.members_have_met(v_uid, v_other) then
    raise exception using errcode = 'P0001', message = 'not_visible',
      detail = 'This profile isn''t available.';
  end if;
  insert into public.blocks (blocker_id, blocked_id) values (v_uid, v_other)
  on conflict do nothing;
  perform public.end_contact(v_uid, v_other, v_uid);
end $$;
grant execute on function public.block_user(uuid) to authenticated;

create function public.list_blocks() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_uid uuid := public.require_member();
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', k.blocked_id, 'first_name', p.first_name,
             'blocked_at', k.created_at) order by k.created_at desc, k.blocked_id)
    from public.blocks k join public.profiles p on p.id = k.blocked_id
    where k.blocker_id = v_uid), '[]'::jsonb);
end $$;
grant execute on function public.list_blocks() to authenticated;

create function public.unblock_user(blocked_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare v_uid uuid := public.require_member();
begin
  delete from public.blocks k
  where k.blocker_id = v_uid and k.blocked_id = unblock_user.blocked_id;
end $$;
grant execute on function public.unblock_user(uuid) to authenticated;

---------------------------------------------------------------------------
-- Check-in, share my date
---------------------------------------------------------------------------
create function public.checkin(date_id uuid, answer text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_member();
  v_answer text := checkin.answer;
  v_date record;
  v_row public.date_checkins;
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
  if v_date.status not in ('booked', 'completed') or v_date.starts_at is null
     or now() < v_date.starts_at - interval '1 hour'
     or now() > v_date.starts_at + interval '12 hours' then
    raise exception using errcode = 'P0001', message = 'not_today',
      detail = 'Check-in opens an hour before your date. If you''re in danger, call 112.';
  end if;

  insert into public.date_checkins (date_id, user_id, due_at)
  values (v_date.id, v_uid, v_date.starts_at + interval '45 minutes')
  on conflict (date_id, user_id) do nothing;
  select * into v_row from public.date_checkins c
  where c.date_id = v_date.id and c.user_id = v_uid for update;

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
end $$;
grant execute on function public.checkin(uuid, text) to authenticated;

create function public.create_share_link(date_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_member();
  v_date public.dates;
  v_start timestamptz;
  v_site text := rtrim(coalesce(public.cfg('site_url') #>> '{}', ''), '/');
  v_link public.share_links;
begin
  v_date := public.lock_my_date(create_share_link.date_id, v_uid);
  select s.starts_at into v_start from public.venue_slots s where s.id = v_date.slot_id;
  if v_date.status <> 'booked' or v_start is null or now() > v_start + interval '12 hours' then
    raise exception using errcode = 'P0001', message = 'not_open',
      detail = 'You can share a date once it''s booked.';
  end if;
  if v_site = '' then
    raise exception using errcode = 'P0001', message = 'not_open',
      detail = 'Sharing isn''t set up yet.';
  end if;

  select * into v_link from public.share_links l
  where l.date_id = v_date.id and l.user_id = v_uid and l.revoked_at is null
    and l.expires_at > now()
  order by l.created_at desc limit 1;
  if not found then
    insert into public.share_links (date_id, user_id, expires_at)
    values (v_date.id, v_uid, v_start + interval '12 hours')
    returning * into v_link;
  end if;
  return jsonb_build_object('url', v_site || '/s/' || v_link.token,
    'expires_at', v_link.expires_at);
end $$;
grant execute on function public.create_share_link(uuid) to authenticated;

create function public.revoke_share_link(date_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare v_uid uuid := public.require_member();
begin
  update public.share_links l set revoked_at = now()
  where l.date_id = revoke_share_link.date_id and l.user_id = v_uid and l.revoked_at is null;
end $$;
grant execute on function public.revoke_share_link(uuid) to authenticated;

-- What a friend with the link sees. Nothing about the other person.
create function public.get_shared_date(token text) returns jsonb
language sql stable security definer set search_path = '' as $$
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
  left join public.date_checkins c on c.date_id = d.id and c.user_id = l.user_id
  where l.token = get_shared_date.token and l.revoked_at is null and l.expires_at > now();
$$;
grant execute on function public.get_shared_date(text) to anon, authenticated;

---------------------------------------------------------------------------
-- Feedback and no-shows
---------------------------------------------------------------------------
-- What one member's "they didn't turn up" comes to. Uncontested, it pauses the
-- other for two weeks and returns the claimant's money; contested, staff decide
-- and nothing moves until they do.
create function public.apply_no_show(p_date_id uuid, p_claimant uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_other uuid := public.other_of_date(p_date_id, p_claimant);
  v_disputed boolean;
begin
  perform 1 from public.feedback f
  where f.date_id = p_date_id and f.user_id = p_claimant
    and not f.showed_up and f.no_show_outcome is null
  for update;
  if not found or v_other is null then
    return;
  end if;
  -- Saying anything about the date, or checking in on it, is saying you went.
  v_disputed := exists (select 1 from public.feedback f
                        where f.date_id = p_date_id and f.user_id = v_other)
    or exists (select 1 from public.date_checkins c
               where c.date_id = p_date_id and c.user_id = v_other
                 and c.answer in ('all_good', 'left'));

  if v_disputed then
    update public.feedback f set no_show_outcome = 'disputed'
    where f.date_id = p_date_id and f.user_id = p_claimant;
    if not exists (select 1 from public.reports r
                   where r.context_type = 'feedback' and r.context_id = p_date_id
                     and r.category = 'no_show' and r.status in ('open', 'in_review')) then
      perform public.file_report(p_claimant, v_other, 'feedback', p_date_id, 'no_show',
        'They disagree about who turned up. No penalty or refund has been applied.',
        'p2', false);
    end if;
    return;
  end if;

  update public.profiles p set
    cooldown_until = greatest(coalesce(p.cooldown_until, now()), now() + interval '14 days'),
    reliability = greatest(0.5, p.reliability - 0.2)
  where p.id = v_other;
  insert into public.refunds (payment_id, amount_paise, reason)
  select y.id, y.amount_paise, 'no_show' from public.payments y
  where y.date_id = p_date_id and y.user_id = p_claimant and y.purpose = 'date_pass'
    and y.status = 'captured' and y.amount_paise > 0
    and not exists (select 1 from public.refunds r
                    where r.payment_id = y.id and r.status <> 'failed');
  update public.feedback f set no_show_outcome = 'penalty'
  where f.date_id = p_date_id and f.user_id = p_claimant;
  perform public.audit('system', 'no_show_penalty', 'profile', v_other::text,
    jsonb_build_object('date_id', p_date_id));
end $$;

-- A date is over two days after it starts.
create function public.finish_dates(p_now timestamptz default now()) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_row record;
  v_date public.dates;
  v_claim record;
  v_count int := 0;
begin
  for v_row in
    select d.id, d.intro_id from public.dates d
    join public.venue_slots s on s.id = d.slot_id
    where d.status = 'booked' and s.starts_at + interval '48 hours' <= p_now
  loop
    begin
      perform 1 from public.introductions i where i.id = v_row.intro_id for update skip locked;
      continue when not found;
      select * into v_date from public.dates d where d.id = v_row.id for update;
      continue when v_date.status <> 'booked';
      for v_claim in
        select f.user_id from public.feedback f
        where f.date_id = v_row.id and not f.showed_up and f.no_show_outcome is null
        order by f.created_at, f.user_id
      loop
        perform public.apply_no_show(v_row.id, v_claim.user_id);
      end loop;
      update public.dates d set status = 'completed' where d.id = v_row.id;
      v_count := v_count + 1;
    exception when others then
      raise warning 'finish_dates: % failed: %', v_row.id, sqlerrm;
    end;
  end loop;
  return v_count;
end $$;

create function public.submit_feedback(
  date_id uuid, other_showed_up boolean, meet_again text default null,
  matched_profile text default null, felt_safe boolean default null, comment text default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_member();
  v_showed boolean := submit_feedback.other_showed_up;
  v_meet text := submit_feedback.meet_again;
  v_matched text := submit_feedback.matched_profile;
  v_safe boolean := submit_feedback.felt_safe;
  v_comment text := nullif(btrim(coalesce(submit_feedback.comment, '')), '');
  v_date public.dates;
  v_intro public.introductions;
  v_other uuid;
  v_start timestamptz;
  v_theirs public.feedback;
  v_both boolean;
  v_since timestamptz;
begin
  v_date := public.lock_my_date(submit_feedback.date_id, v_uid);
  select * into v_intro from public.introductions i where i.id = v_date.intro_id;
  v_other := case when v_intro.a_id = v_uid then v_intro.b_id else v_intro.a_id end;
  select s.starts_at into v_start from public.venue_slots s where s.id = v_date.slot_id;
  if v_date.status = 'cancelled' then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such date.';
  elsif exists (select 1 from public.feedback f
                where f.date_id = v_date.id and f.user_id = v_uid) then
    raise exception using errcode = 'P0001', message = 'already_submitted',
      detail = 'You''ve already told us about this date.';
  elsif v_date.status not in ('booked', 'completed') or v_start is null
        or now() < v_start + interval '3 hours' then
    raise exception using errcode = 'P0001', message = 'too_early',
      detail = 'You can tell us about it after your date.';
  elsif now() > v_start + interval '14 days' then
    raise exception using errcode = 'P0001', message = 'too_late',
      detail = 'Feedback closes two weeks after a date. You can still report someone.';
  elsif char_length(v_comment) > 500 then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = 'Keep it under 500 characters.';
  elsif v_showed is null
        or (v_showed and (v_meet is null or v_matched is null or v_safe is null)) then
    raise exception using errcode = 'P0001', message = 'incomplete',
      detail = 'Answer all the questions.';
  elsif (v_meet is not null and v_meet not in ('yes', 'not_sure', 'no'))
        or (v_matched is not null and v_matched not in ('yes', 'mostly', 'no')) then
    raise exception using errcode = 'P0001', message = 'incomplete',
      detail = 'Choose one of the answers.';
  end if;
  if not v_showed then
    v_meet := null;
    v_matched := null;
  end if;

  insert into public.feedback
    (date_id, user_id, showed_up, meet_again, matched_profile, felt_safe, comment)
  values (v_date.id, v_uid, v_showed, v_meet, v_matched, v_safe, v_comment);
  update public.dates d set
    a_showed = case when v_other = v_intro.a_id then v_showed else d.a_showed end,
    b_showed = case when v_other = v_intro.b_id then v_showed else d.b_showed end
  where d.id = v_date.id;

  select * into v_theirs from public.feedback f
  where f.date_id = v_date.id and f.user_id = v_other;
  v_both := v_meet = 'yes' and v_theirs.meet_again = 'yes';
  if v_both then
    update public.dates d set meet_again_both = true where d.id = v_date.id;
  end if;

  if v_safe is false then
    insert into public.blocks (blocker_id, blocked_id) values (v_uid, v_other)
    on conflict do nothing;
    perform public.file_report(v_uid, v_other, 'feedback', v_date.id, 'safety', v_comment, 'p1');
    perform public.end_contact(v_uid, v_other);
  end if;

  -- Two people who met them say the photos are not them.
  if v_matched = 'no' then
    select coalesce(max(m.decided_at), '-infinity') into v_since from public.moderation_queue m
    where m.item_type = 'profile' and m.user_id = v_other and m.reason = 'did_not_match_photos'
      and m.status <> 'pending';
    if (select count(distinct f.user_id) from public.feedback f
        join public.dates d on d.id = f.date_id
        join public.introductions i on i.id = d.intro_id
        where f.matched_profile = 'no' and f.created_at > v_since
          and v_other in (i.a_id, i.b_id) and f.user_id <> v_other) >= 2 then
      perform public.queue_for_review('profile', v_other, v_other, 'did_not_match_photos');
    end if;
  end if;

  -- After the date has closed, a no-show claim is settled straight away; and
  -- someone contesting a penalty already applied goes to staff.
  if not v_showed and v_date.status = 'completed' then
    perform public.apply_no_show(v_date.id, v_uid);
  end if;
  if v_theirs.no_show_outcome = 'penalty' then
    perform public.file_report(v_uid, v_other, 'feedback', v_date.id, 'no_show',
      'Says they were there, after a no-show penalty was applied to them.', 'p2', false);
  end if;

  return jsonb_build_object('both_yes', case when v_both then true end);
end $$;
grant execute on function public.submit_feedback(uuid, boolean, text, text, boolean, text)
  to authenticated;

---------------------------------------------------------------------------
-- The date clock, now with check-ins, feedback and no-shows
---------------------------------------------------------------------------
create or replace function public.date_clock(p_now timestamptz default now()) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_row record;
  v_date public.dates;
  v_member uuid;
  v_city record;
  v_keep uuid[];
  v_new uuid[];
  v_lapsed int := 0;
  v_expired int := 0;
  v_refreshed int := 0;
  v_completed int := 0;
  v_escalated int := 0;
  v_asked int := 0;
  v_day_at timestamptz;
begin
  if not pg_try_advisory_xact_lock(hashtext('mila-date-clock')) then
    return '{}'::jsonb;
  end if;

  -- Safety first: nothing below may delay or break it.
  v_escalated := public.run_checkins(p_now);

  -- Holds and payment waits that ran out.
  for v_row in
    select d.id, d.intro_id from public.dates d
    where d.slot_id is not null
      and ((d.status = 'pending_slot' and d.held_until <= p_now)
        or (d.status = 'pending_payment' and d.pay_by <= p_now))
  loop
    begin
      perform 1 from public.introductions i where i.id = v_row.intro_id for update skip locked;
      continue when not found;
      select * into v_date from public.dates d where d.id = v_row.id for update;
      continue when v_date.slot_id is null or not coalesce(
        (v_date.status = 'pending_slot' and v_date.held_until <= p_now)
        or (v_date.status = 'pending_payment' and v_date.pay_by <= p_now), false);
      if public.reopen_booking(v_row.id, p_now) = 'reopened' then
        for v_member in select public.date_members(v_row.id) loop
          perform public.tell_date(v_row.id, v_member, 'booking_lapsed',
            v_row.id::text || ':' || (v_date.offers_round + 1));
        end loop;
        v_lapsed := v_lapsed + 1;
      else
        v_expired := v_expired + 1;
      end if;
    exception when others then
      raise warning 'date_clock: lapsing % failed: %', v_row.id, sqlerrm;
    end;
  end loop;

  -- Nobody holds a time and the booking window has passed.
  for v_row in
    select d.id, d.intro_id from public.dates d
    where d.status = 'pending_slot' and d.slot_id is null and d.book_by <= p_now
  loop
    begin
      perform 1 from public.introductions i where i.id = v_row.intro_id for update skip locked;
      continue when not found;
      select * into v_date from public.dates d where d.id = v_row.id for update;
      continue when v_date.status <> 'pending_slot' or v_date.slot_id is not null;
      perform public.cancel_booking(v_row.id, 'lapsed');
      v_expired := v_expired + 1;
    exception when others then
      raise warning 'date_clock: expiring % failed: %', v_row.id, sqlerrm;
    end;
  end loop;

  -- Dates with fewer than two usable times get more, as cafés add them.
  for v_row in
    select d.id, d.intro_id from public.dates d
    join public.introductions i on i.id = d.intro_id
    where d.status = 'pending_slot' and d.slot_id is null and d.book_by > p_now
      and public.member_can_meet(i.a_id) and public.member_can_meet(i.b_id)
      and not public.pair_is_blocked(i.a_id, i.b_id)
      and (select count(*) from unnest(d.offered_slot_ids) as o(id)
           where public.slot_bookable(o.id, d.intro_id)) < 2
  loop
    begin
      perform 1 from public.introductions i where i.id = v_row.intro_id for update skip locked;
      continue when not found;
      select * into v_date from public.dates d where d.id = v_row.id for update;
      continue when v_date.status <> 'pending_slot' or v_date.slot_id is not null;
      v_keep := array(select o.id from unnest(v_date.offered_slot_ids) as o(id)
                      where public.slot_bookable(o.id, v_date.intro_id));
      v_new := (v_keep || public.pick_slots(v_date.intro_id,
                  v_date.offered_slot_ids))[1:2];
      if cardinality(v_new) = 0 then
        update public.dates d set offered_slot_ids = v_new,
          no_slots_since = coalesce(d.no_slots_since, p_now)
        where d.id = v_row.id
          and (d.offered_slot_ids <> v_new or d.no_slots_since is null);
      elsif v_new <> v_date.offered_slot_ids then
        update public.dates d set offered_slot_ids = v_new, no_slots_since = null,
          offers_round = d.offers_round + 1
        where d.id = v_row.id;
        v_refreshed := v_refreshed + 1;
        -- They were told there was nothing; now there is.
        if v_date.no_slots_since is not null then
          for v_member in select public.date_members(v_row.id) loop
            perform public.tell_date(v_row.id, v_member, 'slots_ready',
              v_row.id::text || ':' || (v_date.offers_round + 1));
          end loop;
        end if;
      end if;
    exception when others then
      raise warning 'date_clock: offering for % failed: %', v_row.id, sqlerrm;
    end;
  end loop;

  -- Booked dates: a reminder the evening before and two hours before.
  for v_row in
    select d.id, d.slot_id, d.confirmed_at, s.starts_at, c.timezone
    from public.dates d
    join public.introductions i on i.id = d.intro_id
    join public.cities c on c.code = i.city_code
    join public.venue_slots s on s.id = d.slot_id
    where d.status = 'booked' and s.starts_at > p_now
      and s.starts_at <= p_now + interval '48 hours'
  loop
    begin
      v_day_at := ((v_row.starts_at at time zone v_row.timezone)::date - 1 + time '18:00')
                  at time zone v_row.timezone;
      for v_member in select public.date_members(v_row.id) loop
        if p_now >= v_row.starts_at - interval '2 hours' then
          perform public.tell_date(v_row.id, v_member, 'date_reminder',
            v_row.id::text || ':' || v_row.slot_id::text || ':soon', true);
        -- Booked after that evening: the booking message said it all.
        elsif p_now >= v_day_at and coalesce(v_row.confirmed_at, '-infinity') < v_day_at then
          perform public.tell_date(v_row.id, v_member, 'date_reminder',
            v_row.id::text || ':' || v_row.slot_id::text || ':day');
        end if;
      end loop;
    exception when others then
      raise warning 'date_clock: reminding % failed: %', v_row.id, sqlerrm;
    end;
  end loop;

  v_completed := public.finish_dates(p_now);
  v_asked := public.ask_for_feedback(p_now);

  for v_city in select c.code, c.name from public.cities c loop
    if exists (
        select 1 from public.dates d
        join public.introductions i on i.id = d.intro_id
        join public.profiles p on p.id = i.a_id and not p.is_test
        where i.city_code = v_city.code and d.status = 'pending_slot'
          and d.no_slots_since <= p_now - interval '1 hour') then
      perform public.raise_alert('slots_none', 'warn', 'slots_none:' || v_city.code,
        format('A matched pair in %s has had no café time to pick for over an hour. '
               || 'Add times under Venues.', v_city.name));
    else
      perform public.resolve_alert('slots_none:' || v_city.code);
    end if;
    perform public.check_slot_supply(v_city.code, p_now);
  end loop;

  return jsonb_build_object('lapsed', v_lapsed, 'expired', v_expired,
    'refreshed', v_refreshed, 'completed', v_completed, 'escalated', v_escalated,
    'asked', v_asked);
end $$;

---------------------------------------------------------------------------
-- Closing an account: ban now, deletion later (WP9)
---------------------------------------------------------------------------
-- p_kind 'ban' returns nothing to the closed member; 'delete' follows the
-- usual cancellation rules for them.
create function public.close_member(p_user_id uuid, p_kind text) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_intro record;
  v_date record;
  v_count int := 0;
begin
  if p_kind is null or p_kind not in ('ban', 'delete') then
    raise exception 'close_member: unknown kind %', p_kind;
  end if;
  for v_intro in
    select i.id from public.introductions i
    where p_user_id in (i.a_id, i.b_id)
    order by i.id for update
  loop
    delete from public.notifications n
    where n.sent_at is null and n.kind not in ('date_cancelled', 'booking_expired')
      and (n.payload ->> 'intro_id' = v_intro.id::text
        or n.payload ->> 'date_id' in (
             select d.id::text from public.dates d where d.intro_id = v_intro.id)
        or n.payload ->> 'conversation_id' in (
             select c.id::text from public.conversations c
             join public.dates d on d.id = c.date_id where d.intro_id = v_intro.id));

    for v_date in
      select d.id, s.starts_at from public.dates d
      left join public.venue_slots s on s.id = d.slot_id
      where d.intro_id = v_intro.id
        and d.status in ('pending_slot', 'pending_payment', 'booked')
      for update of d
    loop
      continue when v_date.starts_at <= now();
      perform public.cancel_booking(v_date.id,
        case p_kind when 'ban' then 'safety' else 'account' end, p_user_id, null,
        case p_kind when 'ban' then 'none' else 'rules' end, true);
      v_count := v_count + 1;
    end loop;

    update public.introductions i
    set status = case when i.status in ('proposed', 'approved', 'held') then 'cancelled'
                      else 'closed' end::public.intro_status
    where i.id = v_intro.id and i.status in ('proposed', 'approved', 'held', 'sent', 'mutual');
  end loop;

  update public.conversations c set closed_at = now()
  where p_user_id in (c.a_id, c.b_id) and c.closed_at is null;
  update public.event_rsvps r set status = 'cancelled'
  from public.events e
  where e.id = r.event_id and r.user_id = p_user_id and e.starts_at > now()
    and r.status <> 'cancelled';
  update public.share_links l set revoked_at = now()
  where l.user_id = p_user_id and l.revoked_at is null;
  delete from public.date_checkins c
  where c.user_id = p_user_id and c.answered_at is null and c.escalated_at is null;
  delete from public.notifications n where n.user_id = p_user_id and n.sent_at is null;
  delete from public.devices d where d.user_id = p_user_id;
  return v_count;
end $$;

-- The GoTrue side of a ban is done by the member-access function; data is
-- closed to the member at once either way.
create function public.queue_access_change(p_user_id uuid, p_action text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  -- A later decision replaces one not yet carried out.
  update public.access_changes a set done_at = now(), error = 'superseded'
  where a.user_id = p_user_id and a.done_at is null;
  insert into public.access_changes (user_id, action) values (p_user_id, p_action);
  perform public.invoke_edge_function('member-access', '{}'::jsonb);
end $$;

create function public.claim_access_changes(p_limit int default 20) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_claimed jsonb;
begin
  with due as (
    select a.id from public.access_changes a
    where a.done_at is null
      and (a.claimed_at is null or a.claimed_at < now() - interval '2 minutes')
    order by a.created_at
    limit least(greatest(coalesce(p_limit, 20), 1), 100)
    for update skip locked
  ), claimed as (
    update public.access_changes a set claimed_at = now(), attempts = a.attempts + 1
    from due where a.id = due.id
    returning a.*
  )
  select jsonb_agg(jsonb_build_object('id', c.id, 'user_id', c.user_id, 'action', c.action,
           'phone', d.phone_e164) order by c.created_at)
  into v_claimed
  from claimed c left join public.private_details d on d.user_id = c.user_id;
  return coalesce(v_claimed, '[]'::jsonb);
end $$;
grant execute on function public.claim_access_changes(int) to service_role;

-- p_phone_hash is the HMAC of the number: the secret never reaches the database.
create function public.record_access_change(
  p_id uuid, p_ok boolean, p_phone_hash text default null, p_error text default null
) returns void
language plpgsql security definer set search_path = '' as $$
declare v_row public.access_changes;
begin
  select * into v_row from public.access_changes a where a.id = p_id for update;
  if v_row.id is null or v_row.done_at is not null then
    return;
  end if;
  if p_ok then
    update public.access_changes a set done_at = now(), error = null where a.id = p_id;
    if p_phone_hash is not null and v_row.action = 'ban' then
      insert into public.blocked_phones (phone_hash, reason, expires_at)
      values (p_phone_hash, 'banned', now() + interval '100 years')
      on conflict (phone_hash) do update set reason = 'banned',
        expires_at = excluded.expires_at;
    elsif p_phone_hash is not null then
      delete from public.blocked_phones b where b.phone_hash = p_phone_hash
        and b.reason = 'banned';
    end if;
    perform public.resolve_alert('access_change:' || p_id);
  else
    update public.access_changes a set error = left(p_error, 300) where a.id = p_id;
    if v_row.attempts >= 3 then
      perform public.raise_alert('access_change', 'warn', 'access_change:' || p_id,
        'A ban or unban has not reached the sign-in service after several tries.');
    end if;
  end if;
end $$;
grant execute on function public.record_access_change(uuid, boolean, text, text) to service_role;

create function public.ban_member(p_user_id uuid, p_reason text, p_staff uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_state public.onboarding_state;
  v_refunds int;
  v_dates int;
begin
  select p.onboarding_state into v_state from public.profiles p
  where p.id = p_user_id for update;
  if v_state is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  elsif v_state = 'banned' then
    return jsonb_build_object('state', 'banned', 'dates_cancelled', 0, 'refunds', 0);
  end if;

  select count(*) into v_refunds from public.refunds r
  join public.payments y on y.id = r.payment_id
  join public.dates d on d.id = y.date_id
  join public.introductions i on i.id = d.intro_id
  where p_user_id in (i.a_id, i.b_id);
  update public.profiles p set banned_from = v_state, onboarding_state = 'banned',
    suspended_at = coalesce(p.suspended_at, now()), suspend_reason = p_reason,
    suspended_by = p_staff
  where p.id = p_user_id;
  v_dates := public.close_member(p_user_id, 'ban');
  select count(*) - v_refunds into v_refunds from public.refunds r
  join public.payments y on y.id = r.payment_id
  join public.dates d on d.id = y.date_id
  join public.introductions i on i.id = d.intro_id
  where p_user_id in (i.a_id, i.b_id);

  delete from auth.sessions s where s.user_id = p_user_id;
  perform public.queue_access_change(p_user_id, 'ban');
  perform public.audit('staff', 'member_banned', 'profile', p_user_id::text,
    jsonb_build_object('reason', p_reason, 'dates_cancelled', v_dates, 'refunds', v_refunds));
  return jsonb_build_object('state', 'banned', 'dates_cancelled', v_dates, 'refunds', v_refunds);
end $$;

create function public.admin_ban(user_id uuid, reason text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_reason text := nullif(btrim(coalesce(admin_ban.reason, '')), '');
begin
  if admin_ban.user_id = v_staff then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'You can''t ban yourself.';
  end if;
  if v_reason is null or char_length(v_reason) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 500 characters.';
  end if;
  return public.ban_member(admin_ban.user_id, v_reason, v_staff);
end $$;
grant execute on function public.admin_ban(uuid, text) to authenticated;

create function public.admin_unban(user_id uuid, note text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := admin_unban.user_id;
  v_note text := nullif(btrim(coalesce(admin_unban.note, '')), '');
  v_p public.profiles;
  v_state public.onboarding_state;
begin
  perform public.require_staff(array['owner', 'safety']::public.staff_role[]);
  if v_note is null or char_length(v_note) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 500 characters.';
  end if;
  select * into v_p from public.profiles p where p.id = v_uid for update;
  if v_p.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  elsif v_p.onboarding_state <> 'banned' then
    return jsonb_build_object('state', v_p.onboarding_state, 'dates_cancelled', 0, 'refunds', 0);
  end if;
  v_state := coalesce(v_p.banned_from, 'phone_verified');
  update public.profiles p set onboarding_state = v_state, banned_from = null,
    suspended_at = null, suspend_reason = null, suspended_by = null
  where p.id = v_uid;
  perform public.queue_access_change(v_uid, 'unban');
  perform public.audit('staff', 'member_unbanned', 'profile', v_uid::text,
    jsonb_build_object('note', v_note));
  -- What was cancelled stays cancelled.
  return jsonb_build_object('state', v_state, 'dates_cancelled', 0, 'refunds', 0);
end $$;
grant execute on function public.admin_unban(uuid, text) to authenticated;

---------------------------------------------------------------------------
-- Staff: the safety queue
---------------------------------------------------------------------------
create function public.venue_brief(p_date_id uuid, p_sharer uuid, p_other uuid default null)
returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'date_id', d.id, 'venue_name', v.name, 'venue_address', v.address,
    'starts_at', s.starts_at,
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

create function public.safety_report_item(p_report public.reports) returns jsonb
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

create function public.safety_checkin_item(p_row public.date_checkins) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'item', 'checkin', 'id', p_row.id, 'priority', p_row.priority,
    'category', p_row.reason, 'opened_at', p_row.escalated_at, 'respond_by', p_row.respond_by,
    'overdue', p_row.resolved_at is null and now() > p_row.respond_by,
    'status', case when p_row.resolved_at is null then 'open' else 'resolved' end,
    'assigned_to', p_row.resolved_by,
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

create function public.admin_safety_queue() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'safety']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(q.item order by q.done, q.priority, q.respond_by, q.id)
    from (
      select 0 as done, r.priority, r.respond_by, r.id, public.safety_report_item(r) as item
      from public.reports r where r.status in ('open', 'in_review')
      union all
      -- One answered late by the member stays listed for a day.
      select case when c.resolved_at is null then 0 else 1 end, c.priority, c.respond_by, c.id,
        public.safety_checkin_item(c)
      from public.date_checkins c
      where c.escalated_at is not null
        and (c.resolved_at is null
             or (c.outcome is null and c.resolved_at > now() - interval '24 hours'))
    ) as q), '[]'::jsonb);
end $$;
grant execute on function public.admin_safety_queue() to authenticated;

create function public.admin_report(report_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_report public.reports;
begin
  perform public.require_staff(array['owner', 'safety']::public.staff_role[]);
  select * into v_report from public.reports r where r.id = admin_report.report_id;
  if v_report.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such report.';
  end if;
  perform public.audit('staff', 'report_viewed', 'report', v_report.id::text);
  return public.safety_report_item(v_report) || jsonb_build_object(
    'resolution', v_report.resolution,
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
grant execute on function public.admin_report(uuid) to authenticated;

create function public.tell_reporter(p_report public.reports, p_text text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if p_report.reporter_id is not null and exists (
      select 1 from public.profiles p where p.id = p_report.reporter_id
        and p.onboarding_state not in ('banned', 'deleted')) then
    perform public.enqueue_notification(p_report.reporter_id, 'report_update',
      jsonb_build_object('text', p_text, 'dedupe', p_report.id::text));
  end if;
end $$;

create function public.admin_report_action(report_id uuid, action text, note text default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_action text := admin_report_action.action;
  v_note text := nullif(btrim(coalesce(admin_report_action.note, '')), '');
  v_report public.reports;
  v_status public.report_status;
begin
  if v_action is null or v_action not in ('claim', 'dismiss', 'warn', 'suspend', 'ban') then
    raise exception using errcode = 'P0001', message = 'invalid_action',
      detail = 'Claim, dismiss, warn, suspend or ban.';
  end if;
  select * into v_report from public.reports r
  where r.id = admin_report_action.report_id for update;
  if v_report.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such report.';
  elsif v_report.status in ('actioned', 'dismissed') then
    raise exception using errcode = 'P0001', message = 'already_closed',
      detail = 'Someone has already closed this report.';
  elsif v_report.reported_id = v_staff then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Someone else has to handle a report about you.';
  elsif v_action <> 'claim' and (v_note is null or char_length(v_note) not between 5 and 500)
  then
    raise exception using errcode = 'P0001', message = 'note_required',
      detail = 'Say why, in 5 to 500 characters.';
  elsif v_action in ('warn', 'suspend', 'ban') and v_report.reported_id is null then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'That account no longer exists.';
  end if;

  if v_action = 'claim' then
    update public.reports r set status = 'in_review', assigned_to = v_staff
    where r.id = v_report.id;
    perform public.audit('staff', 'report_claim', 'report', v_report.id::text);
    perform public.resolve_alert('report:' || v_report.id);
    return jsonb_build_object('status', 'in_review');
  end if;

  v_status := case v_action when 'dismiss' then 'dismissed' else 'actioned'
              end::public.report_status;
  if v_action = 'warn' then
    perform public.enqueue_notification(v_report.reported_id, 'staff_message',
      jsonb_build_object('text', 'We looked into a concern about how you''ve used Mila. '
        || 'Please treat the people you meet with respect. Another concern could close your '
        || 'account.', 'dedupe', v_report.id::text));
  elsif v_action = 'suspend' then
    update public.profiles p set suspended_at = coalesce(p.suspended_at, now()),
      suspend_reason = v_note, suspended_by = v_staff
    where p.id = v_report.reported_id;
    perform public.audit('staff', 'member_suspended', 'profile', v_report.reported_id::text,
      jsonb_build_object('reason', v_note, 'report_id', v_report.id));
  elsif v_action = 'ban' then
    perform public.ban_member(v_report.reported_id, v_note, v_staff);
  end if;

  update public.reports r set status = v_status, resolution = v_action || ': ' || v_note,
    resolved_at = now(), resolved_by = v_staff, assigned_to = coalesce(r.assigned_to, v_staff)
  where r.id = v_report.id;
  perform public.tell_reporter(v_report, case v_action
    when 'dismiss' then 'We''ve reviewed your report. Thank you for telling us.'
    else 'We''ve taken action on your report. Thank you for telling us.' end);
  perform public.resolve_alert('report:' || v_report.id);
  perform public.resolve_alert('report_dates:' || v_report.id);
  perform public.audit('staff', 'report_' || v_action, 'report', v_report.id::text,
    jsonb_build_object('note', v_note));
  return jsonb_build_object('status', v_status);
end $$;
grant execute on function public.admin_report_action(uuid, text, text) to authenticated;

create function public.admin_checkin_resolve(checkin_id uuid, outcome text, note text)
returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_outcome text := admin_checkin_resolve.outcome;
  v_note text := nullif(btrim(coalesce(admin_checkin_resolve.note, '')), '');
  v_row public.date_checkins;
begin
  select * into v_row from public.date_checkins c
  where c.id = admin_checkin_resolve.checkin_id and c.escalated_at is not null for update;
  if v_row.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such item.';
  elsif v_row.resolved_at is not null and v_row.outcome is not null then
    raise exception using errcode = 'P0001', message = 'already_closed',
      detail = 'Someone has already closed this.';
  elsif v_outcome is null or v_outcome not in ('safe', 'unreachable', 'police') then
    raise exception using errcode = 'P0001', message = 'invalid_outcome',
      detail = 'Safe, unreachable or police.';
  elsif v_note is null or char_length(v_note) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'note_required',
      detail = 'Say what happened, in 5 to 500 characters.';
  end if;
  update public.date_checkins c set resolved_at = now(), resolved_by = v_staff,
    outcome = v_outcome, resolution_note = v_note
  where c.id = v_row.id;
  perform public.resolve_alert('checkin:' || v_row.id);
  perform public.resolve_alert('help:' || v_row.id);
  perform public.audit('staff', 'checkin_' || v_outcome, 'checkin', v_row.id::text,
    jsonb_build_object('note', v_note));
end $$;
grant execute on function public.admin_checkin_resolve(uuid, text, text) to authenticated;

-- The on-call person's one tap for a reported member's date with someone else.
create function public.admin_cancel_date(date_id uuid, note text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_note text := nullif(btrim(coalesce(admin_cancel_date.note, '')), '');
  v_intro uuid;
  v_date public.dates;
  v_start timestamptz;
begin
  perform public.require_staff(array['owner', 'safety']::public.staff_role[]);
  if v_note is null or char_length(v_note) not between 5 and 300 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 300 characters.';
  end if;
  select d.intro_id into v_intro from public.dates d where d.id = admin_cancel_date.date_id;
  if v_intro is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such date.';
  end if;
  perform 1 from public.introductions i where i.id = v_intro for update;
  select * into v_date from public.dates d where d.id = admin_cancel_date.date_id for update;
  select s.starts_at into v_start from public.venue_slots s where s.id = v_date.slot_id;
  if v_date.status not in ('pending_slot', 'pending_payment', 'booked')
     or v_start <= now() then
    raise exception using errcode = 'P0001', message = 'not_open',
      detail = 'That date can no longer be cancelled.';
  end if;
  perform public.cancel_booking(v_date.id, 'safety', null, v_note);
  perform public.audit('staff', 'date_cancelled', 'date', v_date.id::text,
    jsonb_build_object('note', v_note));
  return jsonb_build_object('status', 'cancelled');
end $$;
grant execute on function public.admin_cancel_date(uuid, text) to authenticated;

---------------------------------------------------------------------------
-- Staff: members
---------------------------------------------------------------------------
create function public.admin_member_search(q text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_q text := btrim(coalesce(admin_member_search.q, ''));
  v_digits text;
  v_phone text;
  v_id uuid;
  v_found jsonb;
begin
  perform public.require_staff(array['owner', 'support', 'safety']::public.staff_role[]);
  if char_length(v_q) < 2 then
    raise exception using errcode = 'P0001', message = 'too_short',
      detail = 'Type at least 2 characters.';
  end if;
  if v_q ~ '^\+?[0-9 ()-]{10,}$' then
    v_digits := regexp_replace(v_q, '\D', '', 'g');
    v_phone := '+' || case when length(v_digits) = 10 then '91' else '' end || v_digits;
  elsif v_q ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    v_id := v_q::uuid;
  end if;

  select coalesce(jsonb_agg(x.item order by x.first_name, x.id), '[]'::jsonb) into v_found
  from (
    select p.id, p.first_name, jsonb_build_object(
      'id', p.id, 'first_name', p.first_name,
      'age', date_part('year', age(p.birth_date))::int, 'city_code', p.city_code,
      'state', p.onboarding_state, 'suspended', p.suspended_at is not null,
      'is_test', p.is_test) as item
    from public.profiles p
    where case
      when v_id is not null then p.id = v_id
      -- The whole number only, so that numbers can't be fished for.
      when v_phone is not null then exists (
        select 1 from public.private_details d
        where d.user_id = p.id and d.phone_e164 = v_phone)
      else starts_with(lower(p.first_name), lower(v_q)) end
    order by p.first_name, p.id
    limit 25
  ) as x;
  -- What was typed may be a phone number: it stays out of the log.
  perform public.audit('staff', 'member_search', 'profile', null,
    jsonb_build_object('by', case when v_id is not null then 'id'
      when v_phone is not null then 'phone' else 'name' end,
      'found', jsonb_array_length(v_found)));
  return v_found;
end $$;
grant execute on function public.admin_member_search(text) to authenticated;

create function public.admin_member(user_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := admin_member.user_id;
  v_p public.profiles;
begin
  perform public.require_staff(array['owner', 'support', 'safety']::public.staff_role[]);
  select * into v_p from public.profiles p where p.id = v_uid;
  if v_p.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  end if;
  perform public.audit('staff', 'member_viewed', 'profile', v_uid::text);
  return jsonb_build_object(
    'profile', jsonb_build_object(
      'id', v_p.id, 'first_name', v_p.first_name,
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
        'suspend_reason', v_p.suspend_reason, 'reliability', v_p.reliability,
        'cooldown_until', v_p.cooldown_until, 'is_test', v_p.is_test)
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
          'with', jsonb_build_object('id', o.id, 'first_name', o.first_name)) as item
        from public.introductions i
        join public.profiles o on o.id = case when i.a_id = v_uid then i.b_id else i.a_id end
        where v_uid in (i.a_id, i.b_id)
        order by 1 desc limit 50) x), '[]'::jsonb),
    'dates', coalesce((
      select jsonb_agg(x.item order by x.at desc) from (
        select d.created_at as at, jsonb_build_object(
          'date_id', d.id, 'status', d.status, 'starts_at', s.starts_at, 'venue_name', v.name,
          'cancel_kind', d.cancel_kind,
          'with', jsonb_build_object('id', o.id, 'first_name', o.first_name)) as item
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
      from public.reports r where r.reporter_id = v_uid), '[]'::jsonb),
    'reports_about', coalesce((
      select jsonb_agg(jsonb_build_object('id', r.id, 'reporter_id', r.reporter_id,
               'category', r.category, 'priority', r.priority, 'status', r.status,
               'created_at', r.created_at, 'resolution', r.resolution)
               order by r.created_at desc)
      from public.reports r where r.reported_id = v_uid), '[]'::jsonb),
    'audit', coalesce((
      select jsonb_agg(x.item order by x.id desc) from (
        select l.id, jsonb_build_object('at', l.created_at, 'action', l.action,
          'actor_kind', l.actor_kind, 'actor_id', l.actor_id, 'meta', l.meta) as item
        from public.audit_log l where l.target_id = v_uid::text
        order by l.id desc limit 50) x), '[]'::jsonb));
end $$;
grant execute on function public.admin_member(uuid) to authenticated;

create function public.admin_message_member(user_id uuid, text text) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := admin_message_member.user_id;
  v_text text := nullif(btrim(coalesce(admin_message_member.text, '')), '');
begin
  perform public.require_staff(array['owner', 'support', 'safety']::public.staff_role[]);
  if v_text is null then
    raise exception using errcode = 'P0001', message = 'too_short', detail = 'Write a message.';
  elsif char_length(v_text) > 500 then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = 'Keep it under 500 characters.';
  elsif not exists (select 1 from public.profiles p where p.id = v_uid
                    and p.onboarding_state not in ('banned', 'deleted')) then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  end if;
  perform public.enqueue_notification(v_uid, 'staff_message',
    jsonb_build_object('text', v_text));
  perform public.audit('staff', 'member_messaged', 'profile', v_uid::text,
    jsonb_build_object('text', v_text));
end $$;
grant execute on function public.admin_message_member(uuid, text) to authenticated;

---------------------------------------------------------------------------
-- Staff: what needs doing
---------------------------------------------------------------------------
-- One row per queue: how many, the oldest, and how many are past their time.
create function public.queue_summary(p_queue text, p_times timestamptz[], p_overdue int)
returns jsonb
language sql immutable set search_path = '' as $$
  select jsonb_build_object('queue', p_queue, 'count', cardinality(p_times),
    'oldest_at', (select min(t) from unnest(p_times) as t), 'overdue', p_overdue);
$$;

create function public.admin_home() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_staff uuid := public.require_staff(null);
  v_day interval := interval '24 hours';
  v_queues jsonb := '[]'::jsonb;
  v_times timestamptz[];
  v_late int;
begin
  if public.is_staff(array['owner', 'reviewer']::public.staff_role[]) then
    select coalesce(array_agg(p.profile_submitted_at), '{}'),
           count(*) filter (where p.profile_submitted_at < now() - v_day)
    into v_times, v_late
    from public.profiles p
    where p.onboarding_state = 'profile_submitted' and p.id <> v_staff;
    v_queues := v_queues || public.queue_summary('review', v_times, v_late);

    select coalesce(array_agg(m.created_at), '{}'),
           count(*) filter (where m.created_at < now() - v_day)
    into v_times, v_late
    from public.moderation_queue m
    join public.profiles p on p.id = m.user_id
    where m.status = 'pending' and p.onboarding_state <> 'profile_submitted'
      and m.user_id <> v_staff;
    v_queues := v_queues || public.queue_summary('moderation', v_times, v_late);

    select coalesce(array_agg(i.created_at), '{}') into v_times
    from public.introductions i where i.status in ('proposed', 'held');
    v_queues := v_queues || public.queue_summary('pairs', v_times, 0);

    select coalesce(array_agg(e.created_at), '{}') into v_times
    from public.events e where e.approved_at is null and e.starts_at > now();
    v_queues := v_queues || public.queue_summary('events', v_times, 0);
  end if;

  if public.is_staff(array['owner', 'safety']::public.staff_role[]) then
    select coalesce(array_agg(v.created_at), '{}'),
           count(*) filter (where v.created_at < now() - interval '48 hours')
    into v_times, v_late
    from public.verifications v
    where v.provider = 'manual' and v.status = 'pending' and v.user_id <> v_staff;
    v_queues := v_queues || public.queue_summary('verification', v_times, v_late);

    select coalesce(array_agg(x.at), '{}'), count(*) filter (where x.respond_by < now())
    into v_times, v_late
    from (
      select r.created_at as at, r.respond_by from public.reports r
      where r.status in ('open', 'in_review')
      union all
      select c.escalated_at, c.respond_by from public.date_checkins c
      where c.escalated_at is not null and c.resolved_at is null
    ) as x;
    v_queues := v_queues || public.queue_summary('safety', v_times, v_late);
  end if;

  if public.is_staff(array['owner', 'support']::public.staff_role[]) then
    select coalesce(array_agg(d.requested_at), '{}'),
           count(*) filter (where d.requested_at < now() - interval '72 hours')
    into v_times, v_late
    from public.data_requests d where d.status in ('pending', 'processing');
    v_queues := v_queues || public.queue_summary('data_requests', v_times, v_late);
  end if;

  return jsonb_build_object(
    'queues', v_queues,
    'alerts', coalesce((
      select jsonb_agg(jsonb_build_object('id', a.id, 'kind', a.kind, 'severity', a.severity,
               'text', a.text, 'at', a.created_at) order by a.severity, a.created_at)
      from public.ops_alerts a where a.resolved_at is null and a.acked_at is null),
      '[]'::jsonb));
end $$;
grant execute on function public.admin_home() to authenticated;

---------------------------------------------------------------------------
-- Rejecting a flagged profile now sends it back to the member to fix.
---------------------------------------------------------------------------
create or replace function public.admin_moderate(
  queue_id uuid, decision text, reason text default null
) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_staff uuid := public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  v_item public.moderation_queue;
  v_status public.moderation_status;
  v_reason text := nullif(btrim(coalesce(admin_moderate.reason, '')), '');
  v_message public.messages;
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
end $$;

-- Someone coming back under a new number often keeps their name and birthday.
-- Staff are told; nobody is refused on this alone.
create function public.flag_similar_to_banned() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.onboarding_state in ('id_verified', 'profile_submitted')
     and new.onboarding_state is distinct from old.onboarding_state
     and new.birth_date is not null and new.first_name is not null
     and exists (select 1 from public.profiles b
                 where b.id <> new.id and b.onboarding_state = 'banned'
                   and b.birth_date = new.birth_date
                   and lower(btrim(b.first_name)) = lower(btrim(new.first_name))) then
    perform public.queue_for_review('profile', new.id, new.id, 'similar_to_banned');
  end if;
  return null;
end $$;
create trigger profiles_similar_to_banned after update of onboarding_state on public.profiles
  for each row execute function public.flag_similar_to_banned();

---------------------------------------------------------------------------
-- Codes can't be guessed at speed
---------------------------------------------------------------------------
-- A refused request rolls back, taking its count with it. These answer a wrong
-- code with the same body and status a raised error would have, and commit.
create function public.api_error(p_status int, p_code text, p_detail text) returns jsonb
language plpgsql set search_path = '' as $$
begin
  perform set_config('response.status', p_status::text, true);
  return jsonb_build_object('code', 'P0001', 'message', p_code, 'details', p_detail,
    'hint', null);
end $$;

-- The caller's address as our proxy saw it. Null outside the HTTP API.
create function public.client_ip() returns text
language sql stable set search_path = '' as $$
  select coalesce(
    nullif(r.h ->> 'x-mila-client-ip', ''),
    nullif(btrim((regexp_match(r.h ->> 'x-forwarded-for', '([^,]+)$'))[1]), ''))
  from (select nullif(current_setting('request.headers', true), '')::json as h) as r;
$$;

create function public.attempts_in_window(p_key uuid, p_bucket text, p_window_seconds int)
returns int
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(r.count), 0)::int from public.rate_limits r
  where r.user_id = p_key and r.bucket = p_bucket
    and r.window_start = to_timestamp(
      floor(extract(epoch from now()) / p_window_seconds) * p_window_seconds);
$$;

-- What check_code answers, raising as usual. Internal.
create function public.code_info(p_code text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_code text := public.normalize_code(p_code);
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

-- Shared by one address: 30 wrong codes a quarter of an hour. Mobile networks
-- put many people behind one, so only wrong codes count.
create or replace function public.check_code(code text) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_ip text := public.client_ip();
  v_key uuid;
  v_message text;
  v_detail text;
begin
  if v_ip is null then
    return public.code_info(check_code.code);
  end if;
  v_key := md5('ip:' || v_ip)::uuid;
  if public.attempts_in_window(v_key, 'code', 900) >= 30 then
    return public.api_error(429, 'rate_limited', 'Too many tries. Wait a while and try again.');
  end if;
  begin
    return public.code_info(check_code.code);
  exception when sqlstate 'P0001' then
    get stacked diagnostics v_message = message_text, v_detail = pg_exception_detail;
  end;
  if v_message = 'code_invalid' then
    perform public.consume_rate_limit(v_key, 'code', 30, 900);
  end if;
  return public.api_error(400, v_message, v_detail);
end $$;
grant execute on function public.check_code(text) to anon, authenticated;

-- redeem_code as it was, raising as usual. Internal.
create function public.redeem_code_now(code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_consented_member();
  v_code text := public.normalize_code(redeem_code_now.code);
  v_info jsonb;
  v_rows int;
begin
  -- Serialise concurrent redemptions of the same code before validating it.
  perform 1 from public.invites i where i.code = v_code for update;
  perform 1 from public.partner_codes c where c.code = v_code for update;

  -- Partner attribution is for people who join through a code, not for members
  -- who were already in.
  if public.is_admitted(v_uid) then
    return jsonb_build_object('already_member', true,
      'city_code', (select p.city_code from public.profiles p where p.id = v_uid));
  end if;

  v_info := public.code_info(v_code);

  if v_info ->> 'kind' = 'invite' then
    update public.invites i set redeemed_by = v_uid, redeemed_at = now()
    where i.code = v_code and i.inviter_id <> v_uid;
    get diagnostics v_rows = row_count;
    if v_rows = 0 then
      raise exception using errcode = 'P0001', message = 'code_invalid',
        detail = 'You can''t use your own invite.';
    end if;
  else
    insert into public.partner_members (user_id, partner_id, code, share_until)
    select v_uid, c.partner_id, c.code, now() + make_interval(months => pt.share_months)
    from public.partner_codes c
    join public.partners pt on pt.id = c.partner_id
    where c.code = v_code;
    update public.partner_codes c set uses = c.uses + 1 where c.code = v_code;
  end if;

  update public.profiles p set city_code = v_info ->> 'city_code'
  where p.id = v_uid and p.city_code is null;
  return v_info;
end $$;

create or replace function public.redeem_code(code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_member();
  v_message text;
  v_detail text;
begin
  if public.client_ip() is null then
    return public.redeem_code_now(redeem_code.code);
  end if;
  if public.attempts_in_window(v_uid, 'redeem', 3600) >= 20 then
    return public.api_error(429, 'rate_limited', 'Too many tries. Wait a while and try again.');
  end if;
  begin
    return public.redeem_code_now(redeem_code.code);
  exception when sqlstate 'P0001' then
    get stacked diagnostics v_message = message_text, v_detail = pg_exception_detail;
  end;
  if v_message = 'code_invalid' then
    perform public.consume_rate_limit(v_uid, 'redeem', 20, 3600);
  end if;
  return public.api_error(400, v_message, v_detail);
end $$;

---------------------------------------------------------------------------
-- Scheduled jobs
---------------------------------------------------------------------------
select cron.schedule('erase-report-evidence', '41 3 * * *',
  'select public.erase_old_evidence()');
select cron.schedule('member-access', '*/5 * * * *', $$
  select public.invoke_edge_function('member-access', '{}'::jsonb)
  where exists (select 1 from public.access_changes a where a.done_at is null)
$$);
