-- Smaller things members' own screens need.

-- Appeals are told apart from everything else in the support queue.
-- contact_support is otherwise as in 0080: the acknowledgement is not texted.
alter table public.support_requests drop constraint support_requests_topic_check;
alter table public.support_requests add constraint support_requests_topic_check
  check (topic in ('help', 'payment', 'safety', 'grievance', 'privacy', 'appeal'));

create or replace function public.contact_support(topic text, message text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_message text := btrim(coalesce(contact_support.message, ''), E' \t\r\n');
  v_reference text;
  v_id uuid;
  v_email text;
  v_by timestamptz;
  v_text text;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_signed_in', detail = 'Sign in again.';
  elsif not exists (select 1 from public.profiles p where p.id = v_uid) then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  elsif contact_support.topic is null
     or contact_support.topic not in ('help', 'payment', 'safety', 'grievance', 'privacy', 'appeal') then
    raise exception using errcode = 'P0001', message = 'invalid_value',
      detail = 'Choose what your message is about.';
  elsif char_length(v_message) < 10 then
    raise exception using errcode = 'P0001', message = 'too_short',
      detail = 'Tell us a little more.';
  elsif char_length(v_message) > 2000 then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = 'Keep it under 2000 characters.';
  elsif not public.consume_rate_limit(v_uid, 'contact_support', 5, 86400) then
    raise exception using errcode = 'P0001', message = 'rate_limited',
      detail = 'You''ve sent several messages today. We''ll answer the ones we have.';
  end if;

  v_by := now() + case when contact_support.topic in ('safety', 'grievance')
                       then interval '24 hours' else interval '72 hours' end;
  loop
    v_reference := 'ML-' || public.random_code(6);
    insert into public.support_requests (reference, user_id, topic, message, respond_by)
    values (v_reference, v_uid, contact_support.topic, v_message, v_by)
    on conflict (reference) do nothing
    returning id into v_id;
    exit when v_id is not null;
  end loop;
  if contact_support.topic = 'safety' then
    perform public.raise_alert('support_safety', 'warn', 'support:' || v_id,
      'A message about safety is waiting in support.',
      jsonb_build_object('request_id', v_id));
  end if;

  -- The acknowledgement, with the reference.
  select d.email::text into v_email from public.private_details d where d.user_id = v_uid;
  v_text := 'We have your message, reference ' || v_reference || '. We will answer here'
    || case when v_email is null then '.' else ' or by email.' end;
  -- At once: they are holding the phone.
  perform public.enqueue_notification(v_uid, 'staff_message',
    jsonb_build_object('text', v_text, 'reference', v_reference, 'dedupe', v_id::text,
      'no_text', true), 'push', now(), true);
  if v_email is not null then
    perform public.enqueue_notification(v_uid, 'staff_message',
      jsonb_build_object('text', v_text, 'dedupe', 'email:' || v_id), 'email');
  end if;
  return jsonb_build_object('reference', v_reference);
end $function$;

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
    'reveal', v_reveal);
end $function$;

-- What each payment was for, so that one receipt can be told from another: the
-- café or event, and when. Nothing about the other person.
create function public.get_receipt_summaries() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_object_agg(p.id, jsonb_build_object(
           'starts_at', coalesce(s.starts_at, e.starts_at),
           'place', coalesce(e.title, v.name))), '{}'::jsonb)
  from public.payments p
  left join public.venue_slots s on s.id = p.slot_id
  left join public.venues v on v.id = s.venue_id
  left join public.events e on e.id = p.event_id
  where p.user_id = auth.uid();
$$;
grant execute on function public.get_receipt_summaries() to authenticated;

-- A member's copy of their data is a page they can open and read.
update storage.buckets set allowed_mime_types = array['text/html', 'application/json']
where id = 'exports';
