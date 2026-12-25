-- A member who has not agreed to the notice in force, the one asked again
-- included, is introduced to nobody, and nothing of theirs goes to a model,
-- until they do. Deleting the account and taking a copy need no agreement.

CREATE OR REPLACE FUNCTION public.in_matching_pool(p_user_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select public.member_is_safe(p_user_id) and public.has_core_consent(p_user_id) and exists (
    select 1 from public.profiles p
    join public.cities c on c.code = p.city_code
    where p.id = p_user_id and p.onboarding_state = 'active' and c.weekly_matching_open
      and (p.cooldown_until is null or p.cooldown_until < now()));
$function$;

CREATE OR REPLACE FUNCTION public.hand_pick_problem(p_one uuid, p_two uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_one public.profiles;
  v_two public.profiles;
begin
  select * into v_one from public.profiles where id = p_one;
  select * into v_two from public.profiles where id = p_two;
  if v_one.id is null or v_two.id is null or p_one = p_two then
    return 'Choose two different members.';
  elsif not public.member_is_safe(p_one) or not public.member_is_safe(p_two) then
    return 'Both need an approved profile that isn''t paused or on hold.';
  elsif not public.has_core_consent(p_one) or not public.has_core_consent(p_two) then
    return 'One of them has not agreed to the current privacy notice yet.';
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
end $function$;

CREATE OR REPLACE FUNCTION public.send_drop(p_run_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
            then not (public.member_is_safe(i.a_id) and public.member_is_safe(i.b_id)
                      and public.has_core_consent(i.a_id) and public.has_core_consent(i.b_id))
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
      -- Nothing was looked for on behalf of someone who has not agreed.
      where pool.run_id = p_run_id and public.has_core_consent(pool.user_id) and not exists (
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
end $function$;

CREATE OR REPLACE FUNCTION public.pending_embeddings(p_limit integer DEFAULT 50)
 RETURNS TABLE(user_id uuid, question_id text, written text, updated_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select a.user_id, a.question_id, a.written, a.updated_at
  from public.interview_answers a
  where a.written is not null and a.embedded_at is null
    and public.has_core_consent(a.user_id)
  order by a.updated_at limit p_limit;
$function$;

CREATE OR REPLACE FUNCTION public.claim_chat_screen(p_limit integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_claimed jsonb;
begin
  if not coalesce((public.cfg('chat_ai_screening') #>> '{}')::boolean, false) then
    return '[]'::jsonb;
  end if;
  with due as (
    select s.message_id from public.chat_screens s
    join public.messages y on y.id = s.message_id
    join public.conversations c on c.id = y.conversation_id
    where s.screened_at is null and s.queued_at > now() - interval '24 hours'
      -- The transcript carries both people's words.
      and public.has_core_consent(c.a_id) and public.has_core_consent(c.b_id)
      and s.attempts < 3
      and (s.claimed_at is null or s.claimed_at < now() - interval '10 minutes')
    order by s.queued_at
    limit least(greatest(coalesce(p_limit, 20), 1), 50)
    for update of s skip locked
  ), claimed as (
    update public.chat_screens s set claimed_at = now(), attempts = s.attempts + 1
    from due where s.message_id = due.message_id
    returning s.message_id
  )
  select jsonb_agg(jsonb_build_object(
    'message_id', m.id,
    'transcript', (
      select jsonb_agg(jsonb_build_object(
          'from', case when t.sender_id = m.sender_id then 'A' else 'B' end, 'text', t.body)
        order by t.created_at)
      from (select y.sender_id, y.body, y.created_at from public.messages y
            where y.conversation_id = m.conversation_id and y.created_at <= m.created_at
              and y.deleted_at is null
            order by y.created_at desc limit 6) t)))
  into v_claimed
  from claimed join public.messages m on m.id = claimed.message_id;
  return coalesce(v_claimed, '[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION public.verification_for_selfie(p_user_id uuid, p_ref text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_row public.verifications;
begin
  select * into v_row from public.verifications v
  where v.provider_ref = p_ref and v.user_id = p_user_id;
  if v_row.id is null or v_row.provider = 'sandbox' then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'Start the check again.';
  elsif v_row.status <> 'pending' or v_row.step <> 'selfie' then
    raise exception using errcode = 'P0001', message = 'already_done',
      detail = 'We already have your picture.';
  elsif not public.has_core_consent(p_user_id) then
    -- A check started before the notice changed sends no picture to be read.
    raise exception using errcode = 'P0001', message = 'consent_required',
      detail = 'Please read and accept the privacy notice first.';
  end if;
  return jsonb_build_object('verification_id', v_row.id, 'provider', v_row.provider,
    'first_name', (select nullif(btrim(p.first_name), '') from public.profiles p
                   where p.id = v_row.user_id));
end $function$;

-- The engine checks it itself where it reads members by id (event pairs, note
-- rewrites).
grant execute on function public.has_core_consent(uuid) to mila_engine;

-- Not asked every minute about answers that are waiting for an agreement.
select cron.schedule('embed-answers', '* * * * *', $$
  select public.invoke_edge_function('embed-answers')
  where exists (select 1 from public.interview_answers a
                where a.written is not null and a.embedded_at is null
                  and public.has_core_consent(a.user_id))
$$);
