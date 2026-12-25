-- Times one person had asked to replace came back after a later "that time
-- doesn't work", introduced as the other's new ones. And the reveal was dated by
-- the run's first send, not by when the member's own introduction came.

-- The round of offers that the last asking made, and the times it was asked to
-- replace. (seen_slot_ids holds every time ever offered, which is too much to
-- leave out: a café has only so many.)
alter table public.dates add column asked_round int;
alter table public.dates add column turned_down_slot_ids uuid[] not null default '{}';

create or replace function public.get_week_intros()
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
      -- Sent early, a week says nothing yet to someone it has not reached.
      and (r.drop_done_at is not null or exists (
        select 1 from public.introductions i
        where i.run_id = r.id and v_uid in (i.a_id, i.b_id) and i.sent_at is not null))
  ),
  week as (
    select runs.week_start, min(runs.sent_at) as at from runs
    where runs.week_start = (select max(week_start) from runs)
    group by runs.week_start
  )
  select jsonb_build_object(
    -- When the caller's own introduction came, if one did.
    'at', coalesce((
      select max(i.sent_at) from public.introductions i join runs r on r.id = i.run_id
      where r.week_start = w.week_start and v_uid in (i.a_id, i.b_id)), w.at),
    'outcome', case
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
    select i.id, r.id as run_id, i.sent_at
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
    -- When what is being revealed was sent, which may not be the week's first.
    'at', (select max(f.sent_at) from fresh f),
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

create or replace function public.reopen_booking(p_date_id uuid, p_now timestamp with time zone DEFAULT now(), p_keep uuid DEFAULT NULL::uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  v_date public.dates;
  v_offers uuid[];
  v_released uuid;
begin
  select * into v_date from public.dates d where d.id = p_date_id for update;
  if v_date.book_by <= p_now then
    perform public.cancel_booking(p_date_id, 'lapsed');
    return 'expired';
  end if;
  v_released := v_date.slot_id;
  if v_released is not null then
    perform public.slot_return(v_released);
  end if;
  update public.dates d set status = 'pending_slot', slot_id = null, held_by = null,
    held_until = null, pay_by = null, payer_id = null, picked_by = null,
    -- Named until another time is held. release_slot says who and how.
    released_slot_id = v_released, released_by = null,
    released_how = case when v_released is not null then 'lapsed' end
  where d.id = p_date_id;

  v_offers := public.pick_slots(v_date.intro_id,
    -- Never one that new times were asked in place of.
    v_date.offered_slot_ids || v_date.turned_down_slot_ids
      || coalesce(v_released, '00000000-0000-0000-0000-000000000000'));
  if p_keep = any (v_date.offered_slot_ids) and p_keep is distinct from v_released
     and public.slot_bookable(p_keep, v_date.intro_id) then
    v_offers := (p_keep || v_offers)[1:2];
  end if;
  -- Too few new ones: what was offered before and still works fills the gap.
  if cardinality(v_offers) < 2 then
    v_offers := v_offers || array(
      select o.id from unnest(v_date.offered_slot_ids) as o(id)
      where o.id is distinct from v_released and o.id <> all (v_offers)
        and o.id <> all (v_date.declined_slot_ids)
        and public.slot_bookable(o.id, v_date.intro_id)
      limit 2 - cardinality(v_offers));
  end if;
  update public.dates d set offered_slot_ids = v_offers, offers_round = d.offers_round + 1,
    no_slots_since = case when cardinality(v_offers) = 0 then p_now end
  where d.id = p_date_id;
  return 'reopened';
end $$;

create or replace function public.request_new_times(date_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_consented_member();
  v_date public.dates := public.lock_my_date(request_new_times.date_id, v_uid);
  v_other uuid := public.other_of_date(v_date.id, v_uid);
  v_new uuid[];
begin
  if v_date.status <> 'pending_slot' or v_date.book_by <= clock_timestamp() then
    raise exception using errcode = 'P0001', message = 'not_open',
      detail = 'This date isn''t choosing a time.';
  end if;
  if not public.member_can_meet(v_uid) then
    raise exception using errcode = 'P0001', message = 'suspended',
      detail = 'Your dates are on hold. Contact support.';
  end if;
  if not public.member_can_meet(v_other) or public.pair_is_blocked(v_uid, v_other) then
    raise exception using errcode = 'P0001', message = 'not_open',
      detail = 'This date can''t be booked.';
  end if;
  if v_date.slot_id is not null then
    if v_date.held_until > clock_timestamp() then
      raise exception using errcode = 'P0001', message = 'other_slot_held',
        detail = 'A time is being held. Release it first.';
    end if;
    perform public.reopen_booking(v_date.id);
    select * into v_date from public.dates d where d.id = v_date.id;
  end if;
  if cardinality(array_positions(v_date.times_requested_by, v_uid)) >= 2 then
    raise exception using errcode = 'P0001', message = 'no_more_offers',
      detail = 'You''ve seen all the times we can offer. Pick one of these.';
  end if;
  v_new := public.pick_slots(v_date.intro_id,
    v_date.seen_slot_ids || v_date.offered_slot_ids);
  if cardinality(v_new) = 0 then
    raise exception using errcode = 'P0001', message = 'no_more_offers',
      detail = 'There are no other times right now.';
  end if;
  update public.payments p set released_at = now()
  where p.date_id = v_date.id and p.status in ('created', 'authorized', 'failed')
    and p.released_at is null;
  update public.dates d set offered_slot_ids = v_new, offers_round = d.offers_round + 1,
    -- Drawing the first times a date ever had does not count against them.
    times_requested = d.times_requested
      + case when cardinality(d.offered_slot_ids) > 0 then 1 else 0 end,
    times_requested_by = case when cardinality(d.offered_slot_ids) > 0
      then array_append(d.times_requested_by, v_uid) else d.times_requested_by end,
    no_slots_since = null,
    asked_round = d.offers_round + 1,
    turned_down_slot_ids = d.turned_down_slot_ids || d.offered_slot_ids
  where d.id = v_date.id;
  return public.date_options(v_date.id, v_uid);
end $$;

create or replace function public.date_options(p_date_id uuid, p_viewer uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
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
    -- Twice each, so that one person's asking does not use up the other's.
    -- The times on offer changed because the other person asked.
    'changed_by_other', coalesce(
      v_date.times_requested_by[cardinality(v_date.times_requested_by)] <> p_viewer
        -- Not once the times have changed again for another reason.
        and v_date.asked_round = v_date.offers_round, false),
    'new_times_left',
      greatest(2 - cardinality(array_positions(v_date.times_requested_by, p_viewer)), 0),
    'options', coalesce((
      select jsonb_agg(public.slot_json(s.id, p_viewer, case
          when v_live then s.id = v_date.slot_id
          else v_date.book_by > now() and public.slot_bookable(s.id, v_date.intro_id) end,
          v_other)
          -- A time lost to the viewer's own other date is not the café's doing.
          -- Whether the other person has one is not said.
          || case when not v_live and public.has_date_near(p_viewer, s.starts_at, v_date.intro_id)
                  then jsonb_build_object('busy', true) else '{}'::jsonb end
        order by s.starts_at, s.id)
      from public.venue_slots s
      where s.id = any (v_date.offered_slot_ids)
        and public.date_can_be_arranged(p_date_id)), '[]'::jsonb));
end $$;
