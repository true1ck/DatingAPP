-- A chat both want to keep says so at once; the introduction screen gives the
-- time of what it reveals; and a test member is not suggested for a real one.

-- When both have said they would meet again, the chat stays open longer from
-- then, not only from the day it would have closed: the screen says so at once.
create function public.dates_extend_chat() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.conversations c
  set closes_at = c.closes_at + interval '30 days', extended = true,
      closed_at = null
  where c.date_id = new.id and not c.extended and c.closes_at is not null
    -- Also one that ran out of time before the second answer; never one ended
    -- by a block, a report or a cancellation.
    and (c.closed_at is null or (c.closed_at >= c.closes_at
      and c.closes_at + interval '30 days' > now()
      and not public.contact_ended_by(c.a_id, c.b_id)
      and not public.contact_ended_by(c.b_id, c.a_id)));
  return null;
end $$;
create trigger dates_extend_chat after update of meet_again_both on public.dates
  for each row when (new.meet_again_both and old.meet_again_both is not true)
  execute function public.dates_extend_chat();

-- As before (0201), with when the introductions being revealed were sent.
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

-- As before (0017), keeping test members and real ones apart.
CREATE OR REPLACE FUNCTION public.hand_pick_problem(p_one uuid, p_two uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  v_one public.profiles;
  v_two public.profiles;
begin
  select * into v_one from public.profiles where id = p_one;
  select * into v_two from public.profiles where id = p_two;
  if v_one.id is null or v_two.id is null or p_one = p_two then
    return 'Choose two different members.';
  elsif v_one.is_test is distinct from v_two.is_test then
    return 'Test members and real members can''t be introduced to each other.';
  elsif not public.member_is_safe(p_one) or not public.member_is_safe(p_two) then
    return 'Both need an approved profile that isn''t paused or on hold.';
  elsif v_one.city_code is distinct from v_two.city_code then
    return 'They are in different cities.';
  elsif public.pair_is_excluded(p_one, p_two) then
    return 'They have already been introduced, or one has blocked or reported the other.';
  elsif not coalesce(v_one.gender = any (v_two.interested_in)
                     and v_two.gender = any (v_one.interested_in), false) then
    return 'They aren''t looking to meet each other.';
  elsif exists (
      select 1
      from (values (v_one, v_two), (v_two, v_one)) as pair(me, them)
      join public.preferences pr on pr.user_id = (pair.me).id and pr.importance = 'must'
      where not public.meets_preference(pr.attribute, pr.value, pair.them,
        (select t.minutes from public.area_travel_minutes t
         where t.from_area = (pair.me).area_id and t.to_area = (pair.them).area_id))) then
    return 'One of them has a must-have the other doesn''t meet.';
  end if;
  return null;
end $$;
