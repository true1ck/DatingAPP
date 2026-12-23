-- Matching (plan section 11): who may be introduced, staff review, the send and
-- close jobs. The pool rules live here so the engine, the review tool and the
-- send job agree on them.

insert into public.app_config (key, value) values
  -- "Why you two" notes. note_max_chars (140) is the member's note on a yes.
  ('intro_note_max_chars', '220'),
  ('pause_after_ignored_weeks', '2'),
  -- Turn on once members can answer in the app.
  ('count_ignored_intros', 'false');

create unique index match_runs_weekly_once on public.match_runs (city_code, week_start)
  where kind = 'weekly' and status <> 'failed';
create index introductions_unsent_idx on public.introductions (city_code, status)
  where sent_at is null;
create index intro_responses_user_idx on public.intro_responses (user_id);

---------------------------------------------------------------------------
-- Who may be introduced
---------------------------------------------------------------------------
-- Safe to show to someone else at all.
create function public.member_is_safe(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.profiles p
    where p.id = p_user_id
      and p.onboarding_state in ('approved', 'active')
      and p.paused_at is null
      and not exists (
        select 1 from public.reports r
        where r.reported_id = p.id and r.status in ('open', 'in_review')
          and r.priority in ('p0', 'p1'))
      and (select count(*) from public.reports r
           where r.reported_id = p.id and r.status in ('open', 'in_review')) < 2);
$$;
grant execute on function public.member_is_safe(uuid) to service_role;

create function public.in_matching_pool(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.member_is_safe(p_user_id) and exists (
    select 1 from public.profiles p
    join public.cities c on c.code = p.city_code
    where p.id = p_user_id and p.onboarding_state = 'active' and c.weekly_matching_open
      and (p.cooldown_until is null or p.cooldown_until < now()));
$$;
grant execute on function public.in_matching_pool(uuid) to service_role;

-- A booked date in the coming week limits a member to one new introduction.
create function public.has_upcoming_date(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.introductions i
    join public.dates d on d.intro_id = i.id and d.status = 'booked'
    join public.venue_slots s on s.id = d.slot_id
    where p_user_id in (i.a_id, i.b_id)
      and s.starts_at between now() and now() + interval '7 days');
$$;
grant execute on function public.has_upcoming_date(uuid) to service_role;

-- Proposed for an earlier week and never sent: nobody saw it, so the pair can
-- come up again. Pairs a reviewer deliberately held stay held.
create function public.intro_is_stale(p_intro public.introductions, p_week_start date)
returns boolean
language sql stable security definer set search_path = '' as $$
  select p_intro.sent_at is null
    and p_intro.status in ('proposed', 'approved', 'held')
    and not (p_intro.status = 'held' and p_intro.reviewed_by is not null)
    and exists (select 1 from public.match_runs r
                where r.id = p_intro.run_id and r.week_start < p_week_start);
$$;

-- Pairs that must never be proposed: already introduced, blocked or reported.
create function public.matching_excluded_pairs(p_city text, p_week_start date default null)
returns table (a_id uuid, b_id uuid)
language sql stable security definer set search_path = '' as $$
  with members as (select id from public.profiles where city_code = p_city)
  select i.a_id, i.b_id from public.introductions i
  where i.status <> 'cancelled' and i.a_id in (select id from members)
    and (p_week_start is null or not public.intro_is_stale(i, p_week_start))
  union
  select least(k.blocker_id, k.blocked_id), greatest(k.blocker_id, k.blocked_id)
  from public.blocks k where k.blocker_id in (select id from members)
  union
  select least(r.reporter_id, r.reported_id), greatest(r.reporter_id, r.reported_id)
  from public.reports r
  where r.reporter_id is not null and r.reported_id is not null
    and r.reporter_id <> r.reported_id and r.reported_id in (select id from members);
$$;
grant execute on function public.matching_excluded_pairs(text, date) to service_role;

create function public.cancel_stale_intros(p_city text, p_week_start date) returns int
language sql security definer set search_path = '' as $$
  with gone as (
    update public.introductions i set status = 'cancelled'
    where i.city_code = p_city and public.intro_is_stale(i, p_week_start)
    returning 1)
  select count(*)::int from gone;
$$;
grant execute on function public.cancel_stale_intros(text, date) to service_role;

create function public.pair_is_excluded(p_one uuid, p_two uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
      select 1 from public.introductions i
      where i.status <> 'cancelled'
        and i.a_id = least(p_one, p_two) and i.b_id = greatest(p_one, p_two))
    or exists (
      select 1 from public.blocks k
      where (k.blocker_id = p_one and k.blocked_id = p_two)
         or (k.blocker_id = p_two and k.blocked_id = p_one))
    or exists (
      select 1 from public.reports r
      where (r.reporter_id = p_one and r.reported_id = p_two)
         or (r.reporter_id = p_two and r.reported_id = p_one));
$$;
grant execute on function public.pair_is_excluded(uuid, uuid) to service_role;

---------------------------------------------------------------------------
-- Staff review
---------------------------------------------------------------------------
create function public.require_match_reviewer() returns uuid
language sql stable security definer set search_path = '' as $$
  select public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
$$;

create function public.review_mini_profile(p_user_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', p.id, 'first_name', p.first_name, 'gender', p.gender,
    'age', date_part('year', age(p.birth_date))::int,
    'area', a.name, 'job_title', p.job_title, 'intent', p.intent,
    'photo_path', (select ph.storage_path from public.photos ph
                   where ph.user_id = p.id and ph.moderation = 'approved'
                   order by ph.position limit 1),
    'prompts', coalesce((
      select jsonb_agg(jsonb_build_object('question', q.question, 'answer', pp.answer)
                       order by pp.position)
      from public.profile_prompts pp join public.prompts q on q.id = pp.prompt_id
      where pp.user_id = p.id and pp.moderation = 'approved'), '[]'::jsonb))
  from public.profiles p left join public.areas a on a.id = p.area_id
  where p.id = p_user_id;
$$;

create function public.admin_match_run(run_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_run public.match_runs;
begin
  perform public.require_match_reviewer();
  select * into v_run from public.match_runs r where r.id = admin_match_run.run_id;
  if not found then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such run.';
  end if;

  return jsonb_build_object(
    'run', jsonb_build_object(
      'id', v_run.id, 'city_code', v_run.city_code, 'kind', v_run.kind,
      'week_start', v_run.week_start, 'status', v_run.status,
      'pool_size', v_run.pool_size, 'pairs_considered', v_run.pairs_considered,
      'pairs_proposed', v_run.pairs_proposed, 'params', v_run.params),
    'pairs', coalesce((
      select jsonb_agg(jsonb_build_object(
          'intro_id', i.id, 'status', i.status, 'final', i.final_score,
          'is_explore', i.is_explore, 'note_for_a', i.note_for_a, 'note_for_b', i.note_for_b,
          'score_ab', s.score_ab, 'score_ba', s.score_ba, 'parts', s.parts,
          'a', public.review_mini_profile(i.a_id), 'b', public.review_mini_profile(i.b_id))
        order by i.final_score desc nulls last, i.id)
      from public.introductions i
      left join public.pair_scores s
        on s.run_id = i.run_id and s.a_id = i.a_id and s.b_id = i.b_id
      where i.run_id = v_run.id and i.status <> 'cancelled'), '[]'::jsonb));
end $$;
grant execute on function public.admin_match_run(uuid) to authenticated;

-- How many introductions a member already has in this run's week, counting any
-- re-run, and their limit.
create function public.run_load(p_run_id uuid, p_user_id uuid) returns int
language sql stable security definer set search_path = '' as $$
  select count(*)::int
  from public.introductions i
  join public.match_runs r on r.id = i.run_id
  join public.match_runs this on this.id = p_run_id
  where i.status <> 'cancelled' and p_user_id in (i.a_id, i.b_id)
    and (r.id = this.id or (r.city_code = this.city_code and r.week_start = this.week_start));
$$;

-- The same count, for the engine to subtract from the limit before a run.
create function public.week_load(p_user_id uuid, p_week_start date) returns int
language sql stable security definer set search_path = '' as $$
  select count(*)::int from public.introductions i
  join public.match_runs r on r.id = i.run_id
  where r.week_start = p_week_start and i.status <> 'cancelled'
    and p_user_id in (i.a_id, i.b_id);
$$;
grant execute on function public.week_load(uuid, date) to service_role;

create function public.member_weekly_cap(p_user_id uuid) returns int
language sql stable security definer set search_path = '' as $$
  select case when public.has_upcoming_date(p_user_id) then 1
    else least(
      coalesce((public.cfg('max_intros_by_gender') ->> p.gender::text)::int, 1),
      (public.cfg('max_pairs_per_person') #>> '{}')::int)
    end
  from public.profiles p where p.id = p_user_id;
$$;

-- Who else the run scored for one side of a pair, best first.
create function public.admin_swap_candidates(intro_id uuid, keep_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_intro public.introductions;
begin
  perform public.require_match_reviewer();
  select * into v_intro from public.introductions i where i.id = admin_swap_candidates.intro_id;
  if not found or keep_id not in (v_intro.a_id, v_intro.b_id) then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'No such introduction.';
  end if;

  return coalesce((
    select jsonb_agg(jsonb_build_object(
        'member', public.review_mini_profile(c.other),
        'final', c.final, 'score_ab', c.score_ab, 'score_ba', c.score_ba, 'parts', c.parts,
        'at_cap', public.run_load(v_intro.run_id, c.other) >= public.member_weekly_cap(c.other))
      order by c.final desc)
    from (
      select case when s.a_id = keep_id then s.b_id else s.a_id end as other,
             s.final, s.score_ab, s.score_ba, s.parts
      from public.pair_scores s
      where s.run_id = v_intro.run_id and keep_id in (s.a_id, s.b_id)
      order by s.final desc
    ) c
    where public.in_matching_pool(c.other) and not public.pair_is_excluded(keep_id, c.other)
  ), '[]'::jsonb);
end $$;
grant execute on function public.admin_swap_candidates(uuid, uuid) to authenticated;

-- Approve, hold, edit the notes of, or swap one proposed pair. For a swap,
-- keep_id stays and swap_with replaces the other side.
create function public.admin_pair_action(
  intro_id uuid, action text, swap_with uuid default null,
  note_for_a text default null, note_for_b text default null, keep_id uuid default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_staff uuid := public.require_match_reviewer();
  v_intro public.introductions;
  v_note_a text := nullif(btrim(admin_pair_action.note_for_a), '');
  v_note_b text := nullif(btrim(admin_pair_action.note_for_b), '');
  v_max int := (public.cfg('intro_note_max_chars') #>> '{}')::int;
  v_score public.pair_scores;
  v_new uuid;
  v_status public.intro_status;
begin
  select * into v_intro from public.introductions i
  where i.id = admin_pair_action.intro_id for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'No such introduction.';
  end if;
  if v_intro.sent_at is not null or v_intro.status not in ('proposed', 'approved', 'held') then
    raise exception using errcode = 'P0001', message = 'already_sent',
      detail = 'This introduction can no longer be changed.';
  end if;
  v_status := v_intro.status;

  if action in ('approve', 'edit_note') then
    if greatest(char_length(v_note_a), char_length(v_note_b)) > v_max then
      raise exception using errcode = 'P0001', message = 'too_long',
        detail = format('Keep a note under %s characters.', v_max);
    end if;
    if public.has_contact_details(concat_ws(' ', v_note_a, v_note_b)) then
      raise exception using errcode = 'P0001', message = 'contains_contact_details',
        detail = 'Notes can''t carry contact details or links.';
    end if;
  end if;

  if action = 'approve' then
    if coalesce(v_note_a, v_intro.note_for_a) is null
       or coalesce(v_note_b, v_intro.note_for_b) is null then
      raise exception using errcode = 'P0001', message = 'note_required',
        detail = 'Write both notes before approving.';
    end if;
    v_status := 'approved';
  elsif action = 'hold' then
    v_status := 'held';
  elsif action = 'edit_note' then
    if v_note_a is null and v_note_b is null then
      raise exception using errcode = 'P0001', message = 'note_required',
        detail = 'Nothing to change.';
    end if;
  elsif action = 'swap' then
    if keep_id is null or keep_id not in (v_intro.a_id, v_intro.b_id) or swap_with is null then
      raise exception using errcode = 'P0001', message = 'invalid_swap',
        detail = 'Say who stays and who to put in.';
    end if;
    select * into v_score from public.pair_scores s
    where s.run_id = v_intro.run_id
      and s.a_id = least(keep_id, swap_with) and s.b_id = greatest(keep_id, swap_with);
    if not found or not public.in_matching_pool(swap_with)
       or public.pair_is_excluded(keep_id, swap_with) then
      raise exception using errcode = 'P0001', message = 'invalid_swap',
        detail = 'That member can''t be introduced to them.';
    end if;
    if public.run_load(v_intro.run_id, swap_with) >= public.member_weekly_cap(swap_with) then
      raise exception using errcode = 'P0001', message = 'at_cap',
        detail = 'They already have as many introductions as allowed this week.';
    end if;
    v_status := 'cancelled';
  else
    raise exception using errcode = 'P0001', message = 'invalid_action',
      detail = 'Unknown action.';
  end if;

  update public.introductions i
  set status = v_status,
      note_for_a = case when action in ('approve', 'edit_note')
                        then coalesce(v_note_a, i.note_for_a) else i.note_for_a end,
      note_for_b = case when action in ('approve', 'edit_note')
                        then coalesce(v_note_b, i.note_for_b) else i.note_for_b end,
      -- Fixing a note is not a decision: a pair held later for lack of one
      -- must still count as unreviewed.
      reviewed_by = case when action = 'edit_note' then i.reviewed_by else v_staff end,
      reviewed_at = case when action = 'edit_note' then i.reviewed_at else now() end
  where i.id = v_intro.id;

  if action = 'swap' then
    insert into public.introductions
      (run_id, city_code, a_id, b_id, source, status, final_score)
    values (v_intro.run_id, v_intro.city_code, v_score.a_id, v_score.b_id, 'manual',
            'proposed', v_score.final)
    returning id into v_new;
  end if;

  perform public.audit('staff', 'pair_' || action, 'introduction', v_intro.id::text,
    case when action = 'swap' then jsonb_build_object('replaced_by', v_new) end);
  return jsonb_build_object('intro_id', coalesce(v_new, v_intro.id),
    'status', case when action = 'swap' then 'proposed' else v_status::text end);
end $$;
grant execute on function public.admin_pair_action(uuid, text, uuid, text, text, uuid)
  to authenticated;

create function public.admin_approve_all(run_id uuid, min_score numeric default 0.75)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_staff uuid := public.require_match_reviewer();
  v_approved int;
  v_without_note int;
begin
  update public.introductions i
  set status = 'approved', reviewed_by = v_staff, reviewed_at = now()
  where i.run_id = admin_approve_all.run_id and i.status = 'proposed'
    and i.final_score >= min_score and i.note_for_a is not null and i.note_for_b is not null;
  get diagnostics v_approved = row_count;

  select count(*) into v_without_note from public.introductions i
  where i.run_id = admin_approve_all.run_id and i.status = 'proposed'
    and i.final_score >= min_score;

  perform public.audit('staff', 'pairs_bulk_approved', 'match_run', run_id::text,
    jsonb_build_object('approved', v_approved, 'min_score', min_score));
  return jsonb_build_object('approved', v_approved, 'skipped_no_note', v_without_note);
end $$;
grant execute on function public.admin_approve_all(uuid, numeric) to authenticated;

---------------------------------------------------------------------------
-- Send
---------------------------------------------------------------------------
-- Sends a run's approved pairs. Safe to call again: sent pairs are left alone.
create function public.send_drop(p_run_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_run public.match_runs;
  v_window interval :=
    make_interval(hours => (public.cfg('intro_window_hours') #>> '{}')::int);
  v_sent uuid[];
  v_cancelled int;
  v_member record;
begin
  select * into v_run from public.match_runs r where r.id = p_run_id for update;
  if not found or v_run.status not in ('proposed', 'approved', 'sent') then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'No run to send.';
  end if;

  -- Anyone blocked, reported, banned or paused since the run is left out.
  update public.introductions i set status = 'cancelled'
  where i.run_id = p_run_id and i.status = 'approved' and (
    exists (select 1 from public.blocks k
            where (k.blocker_id, k.blocked_id) in ((i.a_id, i.b_id), (i.b_id, i.a_id)))
    or exists (select 1 from public.reports r
               where (r.reporter_id, r.reported_id) in ((i.a_id, i.b_id), (i.b_id, i.a_id)))
    or case when v_run.kind = 'event'
            then not (public.member_is_safe(i.a_id) and public.member_is_safe(i.b_id))
            else not (public.in_matching_pool(i.a_id) and public.in_matching_pool(i.b_id))
       end);
  get diagnostics v_cancelled = row_count;

  with sent as (
    update public.introductions i
    set status = 'sent', sent_at = now(), expires_at = now() + v_window
    where i.run_id = p_run_id and i.status = 'approved'
    returning i.a_id, i.b_id
  )
  select coalesce(array_agg(distinct m.id), '{}') into v_sent
  from sent, lateral (values (sent.a_id), (sent.b_id)) as m(id);

  update public.profiles set last_intro_at = now() where id = any (v_sent);

  for v_member in select unnest(v_sent) as id loop
    perform public.enqueue_notification(v_member.id,
      case when v_run.kind = 'event' then 'event_match' else 'weekly_drop' end,
      jsonb_build_object('run_id', p_run_id), 'push');
  end loop;

  -- Eligible this week, but nothing to send: say so. Not to someone whose pair
  -- was never looked at, because that wouldn't be true.
  if v_run.kind = 'weekly' and v_run.status <> 'sent' then
    for v_member in
      select pool.user_id as id from public.match_run_pool pool
      where pool.run_id = p_run_id and not exists (
        select 1 from public.introductions i
        where pool.user_id in (i.a_id, i.b_id)
          and (i.sent_at > now() - interval '1 day'
            or (i.run_id = p_run_id and i.reviewed_by is null
                and i.status in ('proposed', 'held'))))
    loop
      perform public.enqueue_notification(v_member.id, 'no_strong_match',
        jsonb_build_object('run_id', p_run_id), 'in_app');
    end loop;
  end if;

  update public.match_runs set status = 'sent' where id = p_run_id;
  perform public.audit('system', 'drop_sent', 'match_run', p_run_id::text,
    jsonb_build_object('members', cardinality(v_sent), 'cancelled', v_cancelled));
  return jsonb_build_object('members', cardinality(v_sent), 'cancelled', v_cancelled);
end $$;
grant execute on function public.send_drop(uuid) to service_role;

-- "Send now" from the admin tool, for when the 20:00 job didn't run.
create function public.admin_send_drop(run_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform public.require_match_reviewer();
  if not exists (
    select 1 from public.match_runs r where r.id = admin_send_drop.run_id
      and r.week_start >= (now() at time zone 'Asia/Kolkata')::date - 2) then
    raise exception using errcode = 'P0001', message = 'stale_run',
      detail = 'That run is too old to send. Make a new one.';
  end if;
  perform public.audit('staff', 'drop_send_requested', 'match_run', run_id::text);
  return public.send_drop(run_id);
end $$;
grant execute on function public.admin_send_drop(uuid) to authenticated;

-- Thursday 19:30 IST: what nobody reviewed is held, and reported in the log.
create function public.hold_unreviewed_pairs() returns int
language plpgsql security definer set search_path = '' as $$
declare v_run record; v_held int; v_total int := 0;
begin
  for v_run in
    select id from public.match_runs
    where kind in ('weekly', 'manual') and status in ('proposed', 'approved')
      and week_start = (now() at time zone 'Asia/Kolkata')::date
  loop
    update public.introductions set status = 'held'
    where run_id = v_run.id and status = 'proposed';
    get diagnostics v_held = row_count;
    if v_held > 0 then
      perform public.audit('system', 'drop_unreviewed', 'match_run', v_run.id::text,
        jsonb_build_object('held', v_held));
      v_total := v_total + v_held;
    end if;
  end loop;
  return v_total;
end $$;

-- Thursday 20:00 IST.
create function public.send_due_drops() returns void
language plpgsql security definer set search_path = '' as $$
declare v_run record;
begin
  for v_run in
    select id from public.match_runs
    where kind in ('weekly', 'manual') and status in ('proposed', 'approved')
      and week_start = (now() at time zone 'Asia/Kolkata')::date
    order by kind = 'weekly', started_at
  loop
    perform public.send_drop(v_run.id);
  end loop;
end $$;

---------------------------------------------------------------------------
-- Close
---------------------------------------------------------------------------
-- Once a week's introductions are all over: who answered, who ignored them.
create function public.settle_run(p_run_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_limit int := (public.cfg('pause_after_ignored_weeks') #>> '{}')::int;
  v_run public.match_runs;
  v_runs uuid[];
  v_member record;
  v_ignored int;
begin
  -- A week is judged once, across the weekly run and any re-run of it.
  select * into v_run from public.match_runs r where r.id = p_run_id;
  select array_agg(r.id) into v_runs from public.match_runs r
  where r.city_code = v_run.city_code and r.week_start = v_run.week_start
    and r.kind in ('weekly', 'manual') and r.status = 'sent' and r.settled_at is null;
  if v_runs is null then
    return;
  end if;
  -- Off until members can answer (milestone 4): otherwise everyone "ignores".
  if not coalesce((public.cfg('count_ignored_intros') #>> '{}')::boolean, false) then
    update public.match_runs set settled_at = now() where id = any (v_runs);
    return;
  end if;

  for v_member in
    select m.id, bool_or(exists (
        select 1 from public.intro_responses r
        where r.intro_id = i.id and r.user_id = m.id)) as answered
    from public.introductions i,
         lateral (values (i.a_id), (i.b_id)) as m(id)
    where i.run_id = any (v_runs) and i.sent_at is not null
    group by m.id
  loop
    if v_member.answered then
      update public.profiles
      set reliability = least(1.0, reliability + 0.05), ignored_weeks = 0
      where id = v_member.id;
    else
      update public.profiles
      set reliability = greatest(0.5, reliability - 0.1), ignored_weeks = ignored_weeks + 1
      where id = v_member.id
      returning ignored_weeks into v_ignored;

      if v_ignored >= v_limit then
        update public.profiles set onboarding_state = 'paused', paused_at = now()
        where id = v_member.id and onboarding_state in ('approved', 'active');
        if found then
          perform public.enqueue_notification(v_member.id, 'paused_for_inactivity',
            '{}'::jsonb, 'push');
        end if;
      end if;
    end if;
  end loop;
  update public.match_runs set settled_at = now() where id = any (v_runs);
end $$;

create function public.close_expired_intros() returns void
language plpgsql security definer set search_path = '' as $$
declare v_run record;
begin
  -- Unanswered counts as a pass; no response row is made up for it.
  update public.introductions set status = 'expired'
  where status = 'sent' and expires_at < now();

  if not pg_try_advisory_xact_lock(hashtext('mila-close-intros')) then
    return;
  end if;
  for v_run in
    select r.id from public.match_runs r
    where r.kind in ('weekly', 'manual') and r.status = 'sent' and r.settled_at is null
      and not exists (select 1 from public.introductions i
                      join public.match_runs o on o.id = i.run_id
                      where o.city_code = r.city_code and o.week_start = r.week_start
                        and i.sent_at is not null and i.expires_at >= now())
  loop
    perform public.settle_run(v_run.id);
  end loop;
end $$;

---------------------------------------------------------------------------
-- Schedule. pg_cron runs in UTC; IST is UTC+05:30.
---------------------------------------------------------------------------
select cron.schedule('hold-unreviewed', '0 14 * * 4', 'select public.hold_unreviewed_pairs()');
select cron.schedule('send-drop', '30 14 * * 4', 'select public.send_due_drops()');
select cron.schedule('close-intros', '*/5 * * * *', 'select public.close_expired_intros()');

-- Event introductions go out within an hour of picks closing.
create function public.start_event_runs() returns void
language plpgsql security definer set search_path = '' as $$
declare v_event record;
begin
  for v_event in
    select e.id, e.city_code from public.events e
    where e.picks_close_at between now() - interval '1 day' and now()
      and exists (
        select 1 from public.event_picks p
        join public.event_picks q on q.event_id = p.event_id
          and q.picker_id = p.picked_id and q.picked_id = p.picker_id
        where p.event_id = e.id)
      and not exists (select 1 from public.match_runs r
                      where r.kind = 'event' and r.params ->> 'event_id' = e.id::text
                        and r.status <> 'failed')
  loop
    perform public.invoke_edge_function('engine-trigger', jsonb_build_object(
      'kind', 'event', 'city_code', v_event.city_code, 'event_id', v_event.id));
  end loop;
end $$;
select cron.schedule('event-runs', '*/15 * * * *', 'select public.start_event_runs()');
