-- After a date. Someone said not to have come is told and asked before any
-- penalty, hears when one is applied, and sees that their answer was taken.
-- Two people who both want to meet again both learn it. A date ended quietly is
-- not blamed on Mila. New times and a pause on introductions are said plainly.

---------------------------------------------------------------------------
-- A claim that someone did not come waits for their side
---------------------------------------------------------------------------
-- On a "they didn't come" answer: until when the other may give their side.
alter table public.feedback add column answer_by timestamptz;

insert into public.notification_templates (kind, channel, title, body, route, category) values
  ('no_show_claim', 'push', 'We need your side',
   'We were told you didn''t make your date with {name}. Tell us by {deadline}.',
   '/dates/{date_id}/feedback', 'general'),
  ('no_show_checking', 'push', 'We are checking your date',
   'We were told you didn''t make your date with {name}. Nothing has changed while we check.',
   '/dates/{date_id}', 'general'),
  ('no_show_penalty', 'push', 'Your date was marked as missed',
   'New introductions pause for two weeks. If you were there, tell us.',
   '/dates/{date_id}', 'general'),
  ('meet_again', 'push', 'You both want to meet again',
   'Your chat with {name} stays open longer.', '/dates/{date_id}', 'general');

-- Saying anything about the date, or checking in on it, is saying you went.
create function public.said_they_came(p_date_id uuid, p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.feedback f
                 where f.date_id = p_date_id and f.user_id = p_user_id)
      or exists (select 1 from public.date_checkins c
                 where c.date_id = p_date_id and c.user_id = p_user_id
                   and c.answer in ('all_good', 'left') and not c.outside_window);
$$;

-- As before (0141), also naming the time by which a claim has to be answered.
create or replace function public.tell_date(
  p_date_id uuid, p_user_id uuid, p_kind text, p_dedupe text,
  p_urgent boolean default false, p_channel public.notif_channel default 'push'
) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_row record;
  v_by timestamptz;
begin
  select d.intro_id, o.id as other_id, o.first_name, s.starts_at, v.name as place,
         coalesce(d.pay_by, d.held_until) as deadline
  into v_row
  from public.dates d
  join public.introductions i on i.id = d.intro_id
  join public.profiles o
    on o.id = case when i.a_id = p_user_id then i.b_id else i.a_id end
  join public.profiles me on me.id = p_user_id
    and me.onboarding_state not in ('banned', 'deleted')
  left join public.venue_slots s on s.id = d.slot_id
  left join public.venues v on v.id = s.venue_id
  where d.id = p_date_id;
  if not found then
    return;
  end if;
  v_by := case p_kind
    -- Two days after it started, a date is closed as met.
    when 'feedback_due' then v_row.starts_at + interval '48 hours'
    when 'no_show_claim' then (
      select f.answer_by from public.feedback f
      where f.date_id = p_date_id and f.user_id = v_row.other_id)
    else v_row.deadline end;
  perform public.enqueue_notification(p_user_id, p_kind,
    jsonb_build_object('date_id', p_date_id, 'intro_id', v_row.intro_id,
      'name', v_row.first_name,
      -- A cancelled date's text says which one, as it reads today.
      'time', case when p_kind = 'date_cancelled'
                   then coalesce(public.text_when(v_row.starts_at), 'time not set')
                   else public.format_when(v_row.starts_at) end,
      'place', left(v_row.place, 30),
      'deadline', public.format_when(v_by),
      'starts_at', v_row.starts_at, 'deadline_at', v_by,
      'dedupe', p_dedupe),
    p_channel, now(), p_urgent);
end $$;

create function public.feedback_claim_window() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.answer_by := coalesce(new.answer_by, now() + interval '48 hours');
  return new;
end $$;
create trigger feedback_claim_window before insert on public.feedback
  for each row when (not new.showed_up) execute function public.feedback_claim_window();

create function public.feedback_claim_tells() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_other uuid := public.other_of_date(new.date_id, new.user_id);
begin
  if v_other is null then
    return null;
  end if;
  -- Whoever has already answered is told; whoever hasn't is asked.
  perform public.tell_date(new.date_id, v_other,
    case when exists (select 1 from public.feedback f
                      where f.date_id = new.date_id and f.user_id = v_other)
         then 'no_show_checking' else 'no_show_claim' end,
    new.date_id::text);
  return null;
end $$;
create trigger feedback_claim_tells after insert on public.feedback
  for each row when (not new.showed_up and new.no_show_outcome is null)
  execute function public.feedback_claim_tells();

-- Claims already waiting are given the same time, from now, and their other side
-- is asked.
update public.feedback set answer_by = now() + interval '48 hours'
where not showed_up and no_show_outcome is null;
select public.tell_date(f.date_id, public.other_of_date(f.date_id, f.user_id),
  'no_show_claim', f.date_id::text)
from public.feedback f
where not f.showed_up and f.no_show_outcome is null
  and not public.said_they_came(f.date_id, public.other_of_date(f.date_id, f.user_id));

-- As before (0081), telling whoever is penalised. When to call it is the
-- caller's to judge: once they have said they came, or their time has run out.
create or replace function public.apply_no_show(p_date_id uuid, p_claimant uuid) returns void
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
  v_disputed := public.said_they_came(p_date_id, v_other);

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
  perform 1 from public.payments y
  where y.date_id = p_date_id and y.purpose = 'date_pass' order by y.id for update;
  insert into public.refunds (payment_id, amount_paise, reason)
  select y.id, public.payment_remaining(y.id), 'no_show' from public.payments y
  where y.date_id = p_date_id and y.user_id = p_claimant and y.purpose = 'date_pass'
    and y.status in ('captured', 'partially_refunded') and public.payment_remaining(y.id) > 0;
  update public.feedback f set no_show_outcome = 'penalty'
  where f.date_id = p_date_id and f.user_id = p_claimant;
  perform public.tell_date(p_date_id, v_other, 'no_show_penalty', p_date_id::text);
  perform public.audit('system', 'no_show_penalty', 'profile', v_other::text,
    jsonb_build_object('date_id', p_date_id));
end $$;

-- A date is over two days after it starts. As before (0022), but a claim that
-- someone did not come waits for their time to answer it.
create or replace function public.finish_dates(p_now timestamptz default now()) returns int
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
    where (d.status = 'booked' and s.starts_at + interval '48 hours' <= p_now)
      -- A claim whose time to answer has run out, on a date already closed.
      or (d.status = 'completed' and exists (
        select 1 from public.feedback f
        where f.date_id = d.id and not f.showed_up and f.no_show_outcome is null
          and f.answer_by <= p_now))
  loop
    begin
      perform 1 from public.introductions i where i.id = v_row.intro_id for update skip locked;
      continue when not found;
      select * into v_date from public.dates d where d.id = v_row.id for update;
      continue when v_date.status not in ('booked', 'completed');
      for v_claim in
        select f.user_id from public.feedback f
        where f.date_id = v_row.id and not f.showed_up and f.no_show_outcome is null
          and (f.answer_by <= p_now or public.said_they_came(f.date_id,
                 public.other_of_date(f.date_id, f.user_id)))
        order by f.created_at, f.user_id
      loop
        perform public.apply_no_show(v_row.id, v_claim.user_id);
      end loop;
      if v_date.status = 'booked' then
        update public.dates d set status = 'completed' where d.id = v_row.id;
        v_count := v_count + 1;
      end if;
    exception when others then
      raise warning 'finish_dates: % failed: %', v_row.id, sqlerrm;
    end;
  end loop;
  return v_count;
end $$;

-- As before (0022), with the above.
create or replace function public.submit_feedback(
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
    -- Whoever answered first hears it too; this one sees it now.
    perform public.tell_date(v_date.id, v_other, 'meet_again', v_date.id::text);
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

  -- Two accounts that disagree go to staff at once; a claim nobody has answered
  -- waits (finish_dates). Someone contesting a penalty already applied goes to
  -- staff too.
  if not v_showed and public.said_they_came(v_date.id, v_other) then
    perform public.apply_no_show(v_date.id, v_uid);
  end if;
  if v_theirs.showed_up is false and v_theirs.no_show_outcome is null then
    perform public.apply_no_show(v_date.id, v_other);
  end if;
  if v_theirs.no_show_outcome = 'penalty' then
    perform public.file_report(v_uid, v_other, 'feedback', v_date.id, 'no_show',
      'Says they were there, after a no-show penalty was applied to them.', 'p2', false);
  end if;

  return jsonb_build_object('both_yes', case when v_both then true end);
end $$;

-- As before (0033), but nobody is penalised while they still have time to give
-- their side.
create or replace function public.admin_no_show_decide(report_id uuid, decision text, note text)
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

  if v_decision = 'uphold' and v_outcome is distinct from 'penalty' then
    if not public.said_they_came(v_date.id, v_other) and exists (
        select 1 from public.feedback f
        where f.date_id = v_date.id and f.user_id = v_claimant and f.answer_by > now()) then
      raise exception using errcode = 'P0001', message = 'answer_pending',
        detail = 'They have been asked for their side and still have time. Decide later.';
    end if;
  end if;

  if v_decision = 'uphold' then
    if v_outcome is distinct from 'penalty' then
      update public.profiles p set
        cooldown_until = greatest(coalesce(p.cooldown_until, now()), now() + interval '14 days'),
        reliability = greatest(0.5, p.reliability - 0.2)
      where p.id = v_other;
      perform 1 from public.payments y
      where y.date_id = v_date.id and y.purpose = 'date_pass' order by y.id for update;
      with due as (
        insert into public.refunds (payment_id, amount_paise, reason, created_by)
        select y.id, public.payment_remaining(y.id), 'no_show', v_staff from public.payments y
        where y.date_id = v_date.id and y.user_id = v_claimant and y.purpose = 'date_pass'
          and y.status in ('captured', 'partially_refunded')
          and public.payment_remaining(y.id) > 0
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

-- As before (0081), with:
--   missed     {by: 'me', state: 'asked', answer_by} while the viewer's side is
--              awaited, then 'checking';
--   meet_again true once both said yes;
--   cancelled_by 'unknown' for a date a block or report ended.
create or replace function public.date_card(p_date_id uuid, p_viewer uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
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
  v_mine public.feedback;
  v_theirs public.feedback;
  v_missed jsonb;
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

  if v_date.status in ('booked', 'completed')
     and v_slot.starts_at + interval '3 hours' <= now() then
    select * into v_mine from public.feedback f
    where f.date_id = v_date.id and f.user_id = p_viewer;
    select * into v_theirs from public.feedback f
    where f.date_id = v_date.id and f.user_id = v_other;
    if v_mine.showed_up is false then
      v_missed := jsonb_build_object('by', 'them', 'state', case
        when v_mine.no_show_outcome in ('penalty', 'upheld') then 'confirmed'
        when v_mine.no_show_outcome = 'lifted' then 'closed'
        else 'checking' end, 'can_contest', false);
    elsif v_theirs.showed_up is false
          and v_theirs.no_show_outcome in ('penalty', 'upheld') then
      -- Having said they were there, they are told it is being looked at.
      v_missed := jsonb_build_object('by', 'me', 'state',
        case when v_given and exists (
            select 1 from public.reports r
            where r.context_type = 'feedback' and r.context_id = v_date.id
              and r.category = 'no_show' and r.status in ('open', 'in_review'))
          then 'checking' else 'confirmed' end,
        'can_contest', not v_given and now() <= v_slot.starts_at + interval '14 days');
    elsif v_theirs.showed_up is false and (v_theirs.no_show_outcome is null
          or v_theirs.no_show_outcome = 'disputed') then
      -- Asked until they answer; then being looked at.
      v_missed := case when v_given or v_theirs.no_show_outcome = 'disputed' then
        jsonb_build_object('by', 'me', 'state', 'checking', 'can_contest', false)
      else
        jsonb_build_object('by', 'me', 'state', 'asked', 'can_contest',
          now() <= v_slot.starts_at + interval '14 days', 'answer_by', v_theirs.answer_by)
      end;
    end if;
  end if;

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
  -- While only asked, nothing is marked: they are asked how it went.
  if v_missed ->> 'state' = 'asked' then
    v_step := 'feedback_due';
  elsif v_missed is not null then
    v_step := 'no_show';
  end if;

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
      when v_date.cancel_kind = 'account' then
        case when v_date.account_closed_by = p_viewer then 'my_account' else 'unknown' end
      -- A block or report (staff give a reason): neither is blamed, and Mila
      -- did not decide it.
      when v_date.cancel_kind = 'safety' and v_date.cancel_reason is null then
        case when v_date.slot_id is null then 'closed' else 'unknown' end
      else 'mila' end end,
    'withdrawn', (
      select jsonb_build_object('starts_at', w.starts_at, 'venue', vv.name)
      from public.venue_slots w join public.venues vv on vv.id = w.venue_id
      where w.id = v_date.withdrawn_slot_id and v_date.status = 'pending_slot'
        and not v_live),
    'missed', v_missed,
    'meet_again', case when v_date.meet_again_both then true end,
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
end $$;

-- As before (0036); a date still awaiting their side stays with what is open.
create or replace function public.get_dates()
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
        (d.status in ('completed', 'no_show', 'cancelled')
          or (d.status = 'booked' and s.starts_at + interval '3 hours' <= now()
              and exists (select 1 from public.feedback f
                          where f.date_id = d.id and f.user_id = v_uid)))
          -- One where their side is still awaited needs them yet.
          and not exists (
            select 1 from public.feedback f
            where f.date_id = d.id and f.user_id <> v_uid and not f.showed_up
              and f.no_show_outcome is null and f.answer_by > now()
              and not exists (select 1 from public.feedback mine
                              where mine.date_id = d.id and mine.user_id = v_uid)) as done,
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
-- What the screens are told
---------------------------------------------------------------------------
-- As before (0093), with the pause.
create or replace function public.get_week_intros()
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
    -- Hand-picked introductions have no weekly run, so no last drop.
    'had_intros', exists (
      select 1 from public.introductions i
      where v_uid in (i.a_id, i.b_id) and i.sent_at is not null),
    'reveal', v_reveal)
    -- After a missed date: no new introductions until then.
    || case when v_me.cooldown_until > now()
            then jsonb_build_object('paused_until', v_me.cooldown_until) else '{}'::jsonb end;
end $function$;

-- As before (0024), with how often new times may still be asked for.
create or replace function public.date_options(p_date_id uuid, p_viewer uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_date public.dates;
  v_live boolean;
  v_other uuid;
begin
  select * into v_date from public.dates d where d.id = p_date_id;
  v_live := coalesce(v_date.slot_id is not null and (v_date.status = 'pending_payment'
    or v_date.held_until > now()), false);
  v_other := public.other_of_date(p_date_id, p_viewer);
  if not public.member_can_meet(v_other) or public.pair_is_blocked(p_viewer, v_other) then
    v_other := null;
  end if;
  return jsonb_build_object(
    'date', public.date_card(p_date_id, p_viewer),
    -- Twice in all; the app says so before the last one.
    'new_times_left', greatest(2 - v_date.times_requested, 0),
    'options', coalesce((
      select jsonb_agg(public.slot_json(s.id, p_viewer, case
          when v_live then s.id = v_date.slot_id
          else v_date.book_by > now() and public.slot_bookable(s.id, v_date.intro_id) end,
          v_other)
        order by s.starts_at, s.id)
      from public.venue_slots s
      where s.id = any (v_date.offered_slot_ids)), '[]'::jsonb));
end $$;
