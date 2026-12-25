-- A claim that someone didn't come, made by a person they reported about that
-- date, goes to staff. And the question put to them is still heard after a
-- block, a report or the other account closing.

---------------------------------------------------------------------------
-- A claim by someone the other reported
---------------------------------------------------------------------------

-- Whether one of two on a date has reported the other about it: on the date or
-- its feedback, or at any time since it began.
create function public.reported_about_date(p_reporter uuid, p_reported uuid, p_date_id uuid)
returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.reports r
    where r.reporter_id = p_reporter and r.reported_id = p_reported
      and ((r.context_type in ('date', 'feedback') and r.context_id = p_date_id)
        or r.created_at >= (select s.starts_at from public.dates d
                            join public.venue_slots s on s.id = d.slot_id
                            where d.id = p_date_id)));
$$;

-- As before (0201), with the above.
create or replace function public.apply_no_show(p_date_id uuid, p_claimant uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  v_other uuid := public.other_of_date(p_date_id, p_claimant);
  v_disputed boolean;
  v_reported boolean;
begin
  perform 1 from public.feedback f
  where f.date_id = p_date_id and f.user_id = p_claimant
    and not f.showed_up and f.no_show_outcome is null
  for update;
  if not found or v_other is null then
    return;
  end if;
  -- A claim by someone the other has reported about this date is for staff to
  -- decide. "I couldn't make it" is the other's own word, and is taken.
  v_reported := public.reported_about_date(v_other, p_claimant, p_date_id)
    and not exists (select 1 from public.feedback f where f.date_id = p_date_id
                    and f.user_id = v_other and f.was_there is false);
  v_disputed := v_reported or public.said_they_came(p_date_id, v_other);

  if v_disputed then
    update public.feedback f set no_show_outcome = 'disputed'
    where f.date_id = p_date_id and f.user_id = p_claimant;
    if not exists (select 1 from public.reports r
                   where r.context_type = 'feedback' and r.context_id = p_date_id
                     and r.category = 'no_show' and r.status in ('open', 'in_review')) then
      perform public.file_report(p_claimant, v_other, 'feedback', p_date_id, 'no_show',
        case when v_reported
             then 'The one said not to have come had reported them about this date.'
             else 'They disagree about who turned up.' end
        || ' No penalty or refund has been applied.',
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

---------------------------------------------------------------------------
-- Still to be heard after a block or a closed account
---------------------------------------------------------------------------

-- The question to someone said not to have come: a block, a report or the other
-- account closing must not take it, as the claim still stands. Unlike
-- notice_outlives it does not survive erasure, which takes the claim with it.
create function public.notice_awaits_answer(p_kind text, p_payload jsonb) returns boolean
language sql immutable set search_path = '' as $$
  select coalesce(
    p_kind in ('no_show_claim', 'date_answer', 'no_show_checking')
    or (p_kind = 'action_needed'
        and split_part(p_payload ->> 'about', ':', 1) = 'no_show_checking'),
    false);
$$;

-- As before (0175), sparing that too.
create or replace function public.end_contact(p_one uuid, p_two uuid, p_actor uuid default null)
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
      and not public.notice_outlives(n.kind, n.payload)
      and not public.notice_awaits_answer(n.kind, n.payload)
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

-- As before (0173), likewise.
create or replace function public.close_member(p_user_id uuid, p_kind text) returns int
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
    where n.sent_at is null and not public.notice_outlives(n.kind, n.payload)
      and not public.notice_awaits_answer(n.kind, n.payload)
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
