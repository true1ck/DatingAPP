-- "They didn't come", from both sides. The one it is said of is asked, can say
-- "I was there" or "I couldn't make it", and is asked even when their check-in
-- already disagrees. Both hear what was decided, on the date it is about.

---------------------------------------------------------------------------
-- The answer. It is the member's own row about the date: showed_up, what they
-- say of the other person, is left unsaid, and was_there is what they say of
-- themselves.
---------------------------------------------------------------------------
alter table public.feedback alter column showed_up drop not null;
alter table public.feedback add column was_there boolean;
alter table public.feedback add constraint feedback_one_kind
  check ((showed_up is null) = (was_there is not null));
grant select (was_there) on public.feedback to authenticated;

insert into public.notification_templates (kind, channel, title, body, route, category) values
  ('no_show_confirmed', 'push', 'Your date was marked as missed',
   'We''ve recorded that {name} didn''t make it.', '/dates/{date_id}', 'general');

---------------------------------------------------------------------------
-- The claim
---------------------------------------------------------------------------
-- As before (0143), but what a member says of themselves is taken first.
CREATE OR REPLACE FUNCTION public.said_they_came(p_date_id uuid, p_user_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
  -- "I didn't make it" outweighs a check-in.
  select not exists (select 1 from public.feedback f
                     where f.date_id = p_date_id and f.user_id = p_user_id
                       and f.was_there is false)
    and (exists (select 1 from public.feedback f
                 where f.date_id = p_date_id and f.user_id = p_user_id)
      or exists (select 1 from public.date_checkins c
                 where c.date_id = p_date_id and c.user_id = p_user_id
                   and c.answer in ('all_good', 'left') and not c.outside_window));
$$;

-- As before (0143), telling the one who waited as well.
CREATE OR REPLACE FUNCTION public.apply_no_show(p_date_id uuid, p_claimant uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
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
  -- Someone who has just said they couldn't make it is looking at the screen.
  if not exists (select 1 from public.feedback f
                 where f.date_id = p_date_id and f.user_id = v_other and f.was_there is false) then
    perform public.tell_date(p_date_id, v_other, 'no_show_penalty', p_date_id::text);
  end if;
  perform public.tell_date(p_date_id, p_claimant, 'no_show_confirmed', p_date_id::text);
  perform public.audit('system', 'no_show_penalty', 'profile', v_other::text,
    jsonb_build_object('date_id', p_date_id));
end $$;

-- The one said not to have come answers: were they there?
create function public.answer_no_show(date_id uuid, was_there boolean, note text default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_member();
  v_there boolean := answer_no_show.was_there;
  v_note text := nullif(btrim(coalesce(answer_no_show.note, '')), '');
  v_date public.dates := public.lock_my_date(answer_no_show.date_id, v_uid);
  v_other uuid := public.other_of_date(v_date.id, v_uid);
  v_claim public.feedback;
  v_start timestamptz;
  v_report uuid;
begin
  select s.starts_at into v_start from public.venue_slots s where s.id = v_date.slot_id;
  select * into v_claim from public.feedback f
  where f.date_id = v_date.id and f.user_id = v_other and f.showed_up is false for update;
  if v_there is null then
    raise exception using errcode = 'P0001', message = 'incomplete',
      detail = 'Say whether you were there.';
  elsif v_claim.user_id is null then
    raise exception using errcode = 'P0001', message = 'not_asked',
      detail = 'Nobody has said you didn''t make this date.';
  elsif exists (select 1 from public.feedback f
                where f.date_id = v_date.id and f.user_id = v_uid) then
    raise exception using errcode = 'P0001', message = 'already_submitted',
      detail = 'You''ve already told us about this date.';
  elsif v_claim.no_show_outcome in ('upheld', 'lifted') then
    raise exception using errcode = 'P0001', message = 'already_decided',
      detail = 'This has been decided. To question it, write to us under Help.';
  elsif now() > v_start + interval '14 days' then
    raise exception using errcode = 'P0001', message = 'too_late',
      detail = 'This closed two weeks after the date. You can still write to us under Help.';
  elsif char_length(v_note) > 500 then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = 'Keep it under 500 characters.';
  end if;

  insert into public.feedback (date_id, user_id, was_there, comment)
  values (v_date.id, v_uid, v_there, v_note);

  if v_there then
    if v_claim.no_show_outcome = 'penalty' then
      perform public.file_report(v_uid, v_other, 'feedback', v_date.id, 'no_show',
        'Says they were there, after a no-show penalty was applied to them.', 'p2', false);
    elsif v_claim.no_show_outcome is null then
      -- Two accounts that disagree: staff look, and nothing is applied.
      perform public.apply_no_show(v_date.id, v_other);
    end if;
  elsif v_claim.no_show_outcome is distinct from 'penalty' then
    -- They agree, so there is nothing left for staff to decide.
    if v_claim.no_show_outcome = 'disputed' then
      update public.feedback f set no_show_outcome = null
      where f.date_id = v_date.id and f.user_id = v_other;
      for v_report in
        update public.reports r set status = 'actioned',
          resolution = 'no_show uphold: they said they couldn''t make it', resolved_at = now()
        where r.context_type = 'feedback' and r.context_id = v_date.id
          and r.category = 'no_show' and r.status in ('open', 'in_review')
        returning r.id
      loop
        perform public.resolve_alert('report:' || v_report);
      end loop;
    end if;
    perform public.apply_no_show(v_date.id, v_other);
  end if;
  return public.date_card(v_date.id, v_uid);
end $$;
grant execute on function public.answer_no_show(uuid, boolean, text) to authenticated;

-- As before (0143), but a check-in alone waits for the time to answer.
CREATE OR REPLACE FUNCTION public.finish_dates(p_now timestamp with time zone DEFAULT now())
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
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
          -- A check-in alone doesn't cut their time to answer short.
          and (f.answer_by <= p_now or exists (
                 select 1 from public.feedback o
                 where o.date_id = f.date_id
                   and o.user_id = public.other_of_date(f.date_id, f.user_id)))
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

-- As before (0143), likewise.
CREATE OR REPLACE FUNCTION public.submit_feedback(date_id uuid, other_showed_up boolean, meet_again text DEFAULT NULL::text, matched_profile text DEFAULT NULL::text, felt_safe boolean DEFAULT NULL::boolean, comment text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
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
  -- waits (finish_dates), also when their check-in says they were there. Someone contesting a penalty already applied goes to
  -- staff too.
  if not v_showed and exists (select 1 from public.feedback f
                              where f.date_id = v_date.id and f.user_id = v_other) then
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

-- As before (0143), telling both what was decided.
CREATE OR REPLACE FUNCTION public.admin_no_show_decide(report_id uuid, decision text, note text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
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
  v_member uuid;
  v_name text;
  v_until timestamptz;
  v_text text;
  v_notice uuid;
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
    if not exists (select 1 from public.feedback f
                   where f.date_id = v_date.id and f.user_id = v_other) and exists (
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
  -- Each of the two is told what was decided, and the notice opens the date.
  -- The one who wrote in is told it as news of their report; the other isn't
  -- told that anyone did.
  for v_member in select unnest(array[v_claimant, v_other]) loop
    select nullif(btrim(p.first_name), '') into v_name from public.profiles p
    where p.id = case when v_member = v_claimant then v_other else v_claimant end;
    select p.cooldown_until into v_until from public.profiles p
    where p.id = v_member and p.cooldown_until > now();
    v_text := 'We looked into your date with ' || coalesce(v_name, 'the other person') || '. '
      || case
        when v_decision = 'lift' then 'No penalty applies to anyone.'
        when v_member = v_claimant then 'We recorded that they didn''t make it.'
          || case when v_refund > 0 then ' Your date pass is being refunded.' else '' end
        else 'We recorded that you didn''t make it.'
          || coalesce(' New introductions are paused until '
               || to_char(v_until at time zone 'Asia/Kolkata', 'FMDD FMMonth') || '.', '')
      end;
    if exists (select 1 from public.profiles p where p.id = v_member
               and p.onboarding_state not in ('banned', 'deleted')) then
      v_notice := public.enqueue_notification(v_member,
        case when v_member = v_report.reporter_id then 'report_update' else 'staff_message' end,
        jsonb_build_object('text', v_text, 'dedupe', 'no_show:' || v_report.id::text));
      update public.notifications n set route = '/dates/' || v_date.id::text
      where n.id = v_notice;
    end if;
  end loop;
  perform public.resolve_alert('report:' || v_report.id);
  perform public.audit('staff', 'no_show_' || v_decision, 'report', v_report.id::text,
    jsonb_build_object('date_id', v_date.id, 'claimant_id', v_claimant, 'other_id', v_other,
                       'refunded_paise', v_refund, 'note', v_note));
  return jsonb_build_object('outcome', case v_decision when 'uphold' then 'upheld'
    else 'lifted' end, 'refunded_paise', v_refund);
end $$;

---------------------------------------------------------------------------
-- What a member is asked and sees
---------------------------------------------------------------------------
-- As before (0022), not asking someone who is asked about a claim instead.
CREATE OR REPLACE FUNCTION public.ask_for_feedback(p_now timestamp with time zone DEFAULT now())
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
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
      -- Someone said not to have come is asked that instead.
      and not exists (select 1 from public.feedback f
                      where f.date_id = d.id and f.user_id <> m.user_id and not f.showed_up
                        and f.no_show_outcome is distinct from 'lifted')
      and not exists (select 1 from public.notifications n
                      where n.user_id = m.user_id and n.kind = 'feedback_due'
                        and n.payload ->> 'date_id' = d.id::text)
  loop
    perform public.tell_date(v_row.date_id, v_row.user_id, 'feedback_due', v_row.date_id::text);
    v_count := v_count + 1;
  end loop;
  return v_count;
end $$;

-- As before (0200). missed, said of the viewer, also gives answered, was_there,
-- checked_in and paused_until; said by them, answer_by while the other is asked.
CREATE OR REPLACE FUNCTION public.date_card(p_date_id uuid, p_viewer uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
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
  v_state text;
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
        else 'checking' end, 'can_contest', false)
        -- While the other is asked, until when they have.
        || case when v_mine.no_show_outcome is null and v_mine.answer_by > now()
                then jsonb_build_object('answer_by', v_mine.answer_by) else '{}'::jsonb end;
    elsif v_theirs.showed_up is false
          and v_theirs.no_show_outcome is distinct from 'lifted' then
      -- Said of the viewer. Asked until they answer, whatever a check-in says.
      v_state := case
        when v_theirs.no_show_outcome in ('penalty', 'upheld') then
          -- Having said they were there, they are told it is being looked at.
          case when v_given and exists (
              select 1 from public.reports r
              where r.context_type = 'feedback' and r.context_id = v_date.id
                and r.category = 'no_show' and r.status in ('open', 'in_review'))
            then 'checking' else 'confirmed' end
        when v_given or v_theirs.no_show_outcome = 'disputed' then 'checking'
        else 'asked' end;
      v_missed := jsonb_strip_nulls(jsonb_build_object('by', 'me', 'state', v_state,
        'can_contest', not v_given and v_theirs.no_show_outcome is distinct from 'upheld'
          and now() <= v_slot.starts_at + interval '14 days',
        'answered', v_given,
        'was_there', v_mine.was_there,
        'checked_in', exists (
          select 1 from public.date_checkins c
          where c.date_id = v_date.id and c.user_id = p_viewer
            and c.answer in ('all_good', 'left') and not c.outside_window),
        'answer_by', case when v_state = 'asked' then v_theirs.answer_by end,
        -- The pause on introductions, while it runs.
        'paused_until', case when v_theirs.no_show_outcome in ('penalty', 'upheld') then
          (select p.cooldown_until from public.profiles p
           where p.id = p_viewer and p.cooldown_until > now()) end));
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
    'released', (
      select jsonb_build_object('starts_at', w.starts_at, 'venue', vv.name,
                                'how', v_date.released_how)
      from public.venue_slots w join public.venues vv on vv.id = w.venue_id
      where w.id = v_date.released_slot_id and v_date.status = 'pending_slot'
        and not v_live and v_date.released_by is distinct from p_viewer),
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

-- As before (0143), saying what can be done about a pause.
CREATE OR REPLACE FUNCTION public.get_week_intros()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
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
    -- pause_question: 'open' while they can still say they were there,
    -- 'checking' once they have and nobody has decided.
    || case when v_me.cooldown_until > now() then
         jsonb_strip_nulls(jsonb_build_object('paused_until', v_me.cooldown_until,
           'pause_question', (
             select case
               when not exists (select 1 from public.feedback mine
                                where mine.date_id = d.id and mine.user_id = v_uid)
                    and s.starts_at + interval '14 days' >= now() then 'open'
               when exists (select 1 from public.reports r
                            where r.context_type = 'feedback' and r.context_id = d.id
                              and r.category = 'no_show' and r.status in ('open', 'in_review'))
                 then 'checking'
             end
             from public.feedback f
             join public.dates d on d.id = f.date_id
             join public.introductions i on i.id = d.intro_id and v_uid in (i.a_id, i.b_id)
             join public.venue_slots s on s.id = d.slot_id
             where f.user_id <> v_uid and not f.showed_up
               and f.no_show_outcome in ('penalty', 'upheld')
             order by s.starts_at desc limit 1)))
         else '{}'::jsonb end;
end $$;

---------------------------------------------------------------------------
-- The copy of one's data
---------------------------------------------------------------------------
-- As before (0148), with the answer, the words of texts, and this request.
CREATE OR REPLACE FUNCTION public.export_data(p_user_id uuid)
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
      select jsonb_agg(jsonb_build_object('kind', x.kind,
               -- The request being answered is this file, not one still waiting.
               'status', case when x.kind = 'export' and x.status = 'processing'
                              then 'this_copy' else x.status end,
               'requested_at', x.requested_at) order by x.requested_at)
      from public.data_requests x where x.user_id = p_user_id), '[]'::jsonb));
  return v_out;
end $$;
