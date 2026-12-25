-- What a confirming tester read that was not so:
-- "no strong match" after an early send, before the drop; the time of the early
-- send over one's own introduction; a friend's page saying "reached, and safe"
-- because of help settled days before; "bring it back" for an account staff had
-- ordered erased; "open Mila" texted to someone who can't sign in; times that
-- changed with no word why; a chat promised open with someone who had left; and
-- "the suspension is lifted" after a ban.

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

create or replace function public.get_shared_date(token text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'first_name', p.first_name,
    'venue_name', v.name,
    'venue_address', v.address,
    'starts_at', s.starts_at,
    'duration_min', s.duration_min,
    'checkin', case
      when c.escalated_at is not null and c.resolved_at is null then 'following_up'
      when c.outcome = 'safe' then 'reached'
      when c.outcome in ('unreachable', 'police') then 'not_reached'
      when c.reason = 'need_help' then 'following_up'
      when c.answer = 'left' then 'left'
      when c.answer = 'all_good' then 'all_good'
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
             coalesce(x.outcome in ('unreachable', 'police'), false) desc,
             -- Help settled near the date is worth saying; not help settled
             -- days before, nor once the member has answered for the date since.
             coalesce(x.reason = 'need_help'
               and x.escalated_at >= s.starts_at - interval '3 hours'
               and not exists (
                 select 1 from public.date_checkins o
                 where o.date_id = d.id and o.user_id = l.user_id and not o.outside_window
                   and o.answered_at > coalesce(x.resolved_at, x.answered_at)), false) desc,
             x.outside_window
    limit 1) c on true
  where l.token = get_shared_date.token and l.revoked_at is null and l.expires_at > now();
$$;

create or replace function public.get_onboarding() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_state public.onboarding_state;
  v_erase timestamptz;
  v_route text;
  v_missing text[] := array[]::text[];
  v_step int;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_signed_in', detail = 'Sign in again.';
  end if;
  select p.onboarding_state, p.erase_after into v_state, v_erase
  from public.profiles p where p.id = v_uid;
  if v_state is null then
    return jsonb_build_object('state', 'new', 'next_route', '/auth/phone', 'missing', '[]'::jsonb);
  end if;

  update public.profiles p set last_active_at = now()
  where p.id = v_uid and p.last_active_at < now() - interval '1 hour';

  if v_state = 'banned' then
    v_route := '/blocked';
  elsif v_state = 'deleted' then
    v_route := '/restore';
  elsif not public.has_core_consent(v_uid) then
    v_route := '/consent';
    v_missing := array['consent'];
  elsif v_state in ('new', 'phone_verified') then
    if public.is_admitted(v_uid) then
      v_route := '/onboarding/verify';
      v_missing := array['verification'];
    else
      v_route := '/join';
      v_missing := array['invite_or_waitlist'];
    end if;
  elsif v_state = 'id_verified' and exists (
      select 1 from public.profiles p
      where p.id = v_uid and (p.first_name = '' or p.gender is null
        or cardinality(p.interested_in) = 0 or p.city_code is null or p.area_id is null
        or p.intent is null)) then
    v_route := '/onboarding/basics';
    v_missing := array['basics'];
  elsif v_state in ('id_verified', 'interview_done') and public.is_sent_back(v_uid) then
    v_route := '/join';
    v_missing := array['invite_or_waitlist'];
  elsif v_state = 'id_verified' then
    -- First unanswered quick-tap step, then written answers, then preferences.
    select s.step into v_step from (
      select q.id, row_number() over (order by q.sort, q.id) as step
      from public.interview_questions q where q.is_active and q.kind <> 'written') s
    where not exists (select 1 from public.interview_answers a
                      where a.user_id = v_uid and a.question_id = s.id)
    order by s.step limit 1;
    if v_step is not null then
      v_route := '/onboarding/interview/' || v_step;
      v_missing := array['interview'];
    else
      select s.step into v_step from (
        select q.id, row_number() over (order by q.sort, q.id) as step
        from public.interview_questions q where q.is_active and q.kind = 'written') s
      where not exists (select 1 from public.interview_answers a
                        where a.user_id = v_uid and a.question_id = s.id)
      order by s.step limit 1;
      if v_step is not null then
        v_route := '/onboarding/written/' || v_step;
        v_missing := array['written_answers'];
      else
        v_route := '/onboarding/preferences';
        v_missing := array['preferences'];
      end if;
    end if;
  elsif v_state = 'interview_done' then
    v_route := '/onboarding/profile';
    v_missing := array['profile'];
  elsif v_state in ('profile_submitted', 'rejected') then
    v_route := '/onboarding/review';
  else
    v_route := '/intros';
  end if;

  return jsonb_build_object('state', v_state, 'next_route', v_route,
    'missing', to_jsonb(v_missing))
    || case when v_state = 'deleted' and v_erase is not null
            then jsonb_build_object('erasing', exists (select 1 from public.profiles p
                      where p.id = v_uid and p.erasing_at is not null),
    'hard_delete_on',
                   (v_erase at time zone 'Asia/Kolkata')::date)
            else '{}'::jsonb end;
end $$;

create or replace function public.admin_support_reply(
  request_id uuid, text text, close boolean default false, seen_replies int default null
) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(
    array['owner', 'support', 'safety']::public.staff_role[]);
  v_text text := btrim(coalesce(admin_support_reply.text, ''), E' \t\r\n');
  v_close boolean := coalesce(admin_support_reply.close, false);
  v_row public.support_requests;
  v_reply uuid;
  v_email text;
begin
  if v_text = '' then
    raise exception using errcode = 'P0001', message = 'too_short', detail = 'Write a reply.';
  elsif char_length(v_text) > 2000 then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = 'Keep it under 2000 characters.';
  end if;
  select * into v_row from public.support_requests q
  where q.id = admin_support_reply.request_id for update;
  if v_row.id is not null and not public.can_handle_support(v_row.id) then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Support answers this one.';
  elsif v_row.id is null or v_row.status <> 'open' then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'That message is already closed.';
  elsif public.claimed_by_another('support', v_row.id) then
    raise exception using errcode = 'P0001', message = 'already_claimed',
      detail = 'A colleague is answering this. Take it over only if they aren''t.';
  elsif admin_support_reply.seen_replies <> (
      select count(*) from public.support_replies a where a.request_id = v_row.id)
    + (select count(*) from public.support_followups f where f.request_id = v_row.id) then
    raise exception using errcode = 'P0001', message = 'replied_meanwhile',
      detail = 'Something new has arrived since you opened this. Read it first.';
  end if;
  insert into public.support_replies (request_id, staff_id, text)
  values (v_row.id, v_staff, v_text) returning id into v_reply;
  update public.support_requests q set replied_at = now(), respond_by = null,
    status = case when v_close then 'closed' else q.status end,
    closed_at = case when v_close then now() end,
    closed_by = case when v_close then v_staff end
  where q.id = v_row.id;
  if v_row.user_id is not null then
    -- A reply about safety doesn't wait for the morning. A closed account is
    -- signed out, so "open Mila to read it" would not be true: email only.
    if not exists (select 1 from public.profiles p
                   where p.id = v_row.user_id and p.onboarding_state = 'banned') then
      perform public.enqueue_notification(v_row.user_id, 'staff_message',
        jsonb_build_object('text', v_text, 'reference', v_row.reference,
          'dedupe', v_reply::text), 'push', now(), v_row.topic = 'safety');
    end if;
    select d.email::text into v_email from public.private_details d
    where d.user_id = v_row.user_id;
    if v_email is not null then
      perform public.enqueue_notification(v_row.user_id, 'staff_message',
        jsonb_build_object('text', v_text, 'dedupe', 'email:' || v_reply), 'email');
    end if;
  end if;
  delete from public.staff_claims c where c.kind = 'support' and c.item_id = v_row.id;
  perform public.resolve_alert('support:' || v_row.id);
  perform public.audit('staff', 'support_replied', 'support_request', v_row.id::text,
    jsonb_build_object('closed', v_close));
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
      v_date.times_requested_by[cardinality(v_date.times_requested_by)] <> p_viewer, false),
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
  select coalesce(n.listed_at, n.scheduled_for) into v_floor from public.notifications n
  where n.user_id = v_uid and n.channel in ('push', 'in_app') and n.kind <> 'new_message'
    and coalesce(n.listed_at, n.scheduled_for) <= now()
    and (get_notifications.before is null or coalesce(n.listed_at, n.scheduled_for) < get_notifications.before)
  order by coalesce(n.listed_at, n.scheduled_for) desc offset v_size - 1 limit 1;

  return coalesce((
    select jsonb_agg(jsonb_build_object('id', n.id, 'kind', n.kind, 'title', n.title,
      'body', case when n.kind in ('staff_message', 'report_update')
                   then coalesce(n.payload ->> 'text', n.body) else n.body end,
      'route', n.route, 'at', coalesce(n.listed_at, n.scheduled_for), 'read', n.read_at is not null)
      order by coalesce(n.listed_at, n.scheduled_for) desc, n.id)
    from public.notifications n
    where n.user_id = v_uid and n.channel in ('push', 'in_app') and n.kind <> 'new_message'
      and coalesce(n.listed_at, n.scheduled_for) <= now()
      -- "Your chat stays open" is not said about someone who has left.
      and not (n.kind = 'meet_again' and exists (
        select 1 from public.dates d join public.introductions i on i.id = d.intro_id
        join public.profiles o on o.id = case when i.a_id = v_uid then i.b_id else i.a_id end
        where d.id::text = n.payload ->> 'date_id'
          and (o.deleted_at is not null or o.onboarding_state in ('banned', 'deleted'))))
      and (get_notifications.before is null or coalesce(n.listed_at, n.scheduled_for) < get_notifications.before)
      and (v_floor is null or coalesce(n.listed_at, n.scheduled_for) >= v_floor)), '[]'::jsonb);
end $$;

update public.notification_templates set body = 'A date that was cancelled stays cancelled.'
where kind = 'account_restored' and channel = 'push';
