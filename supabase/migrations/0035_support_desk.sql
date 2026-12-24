-- The support desk: safety staff answer what is about safety, replies show
-- whether they arrived, closed messages can be read again, and two people don't
-- answer the same one by accident.

alter table public.support_requests
  add column closed_by uuid references auth.users(id) on delete set null,
  add column close_note text check (char_length(close_note) <= 500);

-- What happened to a reply on its way to the member.
create function public.reply_delivery(p_user_id uuid, p_reply_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'push', (
      select case
        when n.read_at is not null then 'seen'
        when n.sent_at is null then 'waiting'
        when n.error is null then 'delivered'
        when n.error = 'no_device' then 'no_phone'
        else 'not_delivered' end
      from public.notifications n
      where n.dedupe_key = p_user_id::text || ':staff_message:' || p_reply_id::text),
    'email', (
      select case
        when n.sent_at is null then 'waiting'
        when n.error is null then 'delivered'
        else 'not_delivered' end
      from public.notifications n
      where n.dedupe_key = p_user_id::text || ':staff_message:email:' || p_reply_id::text));
$$;

-- One message with its replies, as staff read it.
create function public.support_item(p_request_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'request_id', q.id, 'reference', q.reference, 'topic', q.topic,
    'message', q.message, 'status', q.status, 'created_at', q.created_at,
    'respond_by', q.respond_by, 'overdue', coalesce(q.respond_by < now(), false),
    'closed_at', q.closed_at, 'close_note', q.close_note,
    'closed_by', (select u.email from auth.users u where u.id = q.closed_by),
    'claim', public.claim_json('support', q.id),
    'member', (
      select jsonb_build_object('id', p.id, 'first_name', p.first_name,
               'state', p.onboarding_state, 'phone_e164', d.phone_e164, 'email', d.email,
               'suspended', p.suspended_at is not null,
               'refused', p.rejected_final_at is not null)
      from public.profiles p
      left join public.private_details d on d.user_id = p.id
      where p.id = q.user_id),
    -- The rest of the thread, from both sides.
    'replies', (
      select coalesce(jsonb_agg(m.entry order by m.at), '[]'::jsonb)
      from (
        select a.created_at as at, jsonb_build_object('from', 'mila', 'text', a.text,
                 'at', a.created_at, 'by', a.staff_id,
                 'by_email', (select u.email from auth.users u where u.id = a.staff_id),
                 'delivery', public.reply_delivery(q.user_id, a.id)) as entry
        from public.support_replies a where a.request_id = q.id
        union all
        select f.created_at, jsonb_build_object('from', 'member', 'text', f.text,
                 'at', f.created_at, 'by', null, 'by_email', null, 'delivery', null)
        from public.support_followups f where f.request_id = q.id
      ) m))
  from public.support_requests q where q.id = p_request_id;
$$;

-- The signed-in staff member may read and answer this message.
create function public.can_handle_support(p_request_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.is_staff(array['owner', 'support']::public.staff_role[])
    or (public.is_staff(array['safety']::public.staff_role[])
        and public.support_is_safety_matter(p_request_id));
$$;

create or replace function public.admin_support_queue() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_all boolean;
begin
  perform public.require_staff(array['owner', 'support', 'safety']::public.staff_role[]);
  v_all := public.is_staff(array['owner', 'support']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(public.support_item(x.id) order by x.respond_by nulls last, x.created_at)
    from (
      select q.id, q.respond_by, q.created_at from public.support_requests q
      where q.status = 'open' and (v_all or public.support_is_safety_matter(q.id))
      order by q.respond_by nulls last, q.created_at
      limit 200
    ) x), '[]'::jsonb);
end $$;

create function public.admin_support_closed() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_all boolean;
begin
  perform public.require_staff(array['owner', 'support', 'safety']::public.staff_role[]);
  v_all := public.is_staff(array['owner', 'support']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(public.support_item(x.id) order by x.closed_at desc)
    from (
      select q.id, q.closed_at from public.support_requests q
      where q.status = 'closed' and (v_all or public.support_is_safety_matter(q.id))
      order by q.closed_at desc
      limit 100
    ) x), '[]'::jsonb);
end $$;
grant execute on function public.admin_support_closed() to authenticated;

drop function public.admin_support_reply(uuid, text, boolean);
-- `seen_replies`: how much of the thread the writer had in front of them.
create function public.admin_support_reply(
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
    -- A reply about safety doesn't wait for the morning.
    perform public.enqueue_notification(v_row.user_id, 'staff_message',
      jsonb_build_object('text', v_text, 'reference', v_row.reference,
        'dedupe', v_reply::text), 'push', now(), v_row.topic = 'safety');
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
grant execute on function public.admin_support_reply(uuid, text, boolean, int) to authenticated;

-- For what needs no answer: a repeat, a test, a thank-you.
create function public.admin_support_close(request_id uuid, reason text) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(
    array['owner', 'support', 'safety']::public.staff_role[]);
  v_reason text := nullif(btrim(coalesce(admin_support_close.reason, ''), E' \t\r\n'), '');
  v_row public.support_requests;
begin
  select * into v_row from public.support_requests q
  where q.id = admin_support_close.request_id for update;
  if v_row.id is not null and not public.can_handle_support(v_row.id) then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Support answers this one.';
  elsif v_row.id is null or v_row.status <> 'open' then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'That message is already closed.';
  elsif v_reason is null or char_length(v_reason) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 500 characters.';
  elsif v_row.topic = 'grievance' and v_row.respond_by is not null then
    raise exception using errcode = 'P0001', message = 'reply_needed',
      detail = 'A grievance has to be answered.';
  elsif public.claimed_by_another('support', v_row.id) then
    raise exception using errcode = 'P0001', message = 'already_claimed',
      detail = 'A colleague is answering this. Take it over only if they aren''t.';
  end if;
  update public.support_requests q set status = 'closed', closed_at = now(),
    closed_by = v_staff, close_note = v_reason, respond_by = null
  where q.id = v_row.id;
  delete from public.staff_claims c where c.kind = 'support' and c.item_id = v_row.id;
  perform public.resolve_alert('support:' || v_row.id);
  perform public.audit('staff', 'support_closed', 'support_request', v_row.id::text,
    jsonb_build_object('reason', v_reason));
end $$;
grant execute on function public.admin_support_close(uuid, text) to authenticated;

---------------------------------------------------------------------------
-- The member's side of the thread
---------------------------------------------------------------------------
create function public.support_thread(p_request_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'reference', q.reference, 'topic', q.topic, 'status', q.status,
    'created_at', q.created_at,
    'messages', (
      select jsonb_agg(jsonb_build_object('from', m.sender, 'body', m.body, 'at', m.at)
                       order by m.at, m.first desc)
      from (
        select 'you' as sender, q.message as body, q.created_at as at, true as first
        union all
        select 'mila', a.text, a.created_at, false
        from public.support_replies a where a.request_id = q.id
        union all
        select 'you', f.text, f.created_at, false
        from public.support_followups f where f.request_id = q.id
      ) m))
  from public.support_requests q where q.id = p_request_id;
$$;

-- The caller's own messages, the one that moved last first.
create function public.get_support_threads() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_signed_in', detail = 'Sign in again.';
  end if;
  return coalesce((
    select jsonb_agg(public.support_thread(x.id) order by x.moved_at desc, x.id)
    from (
      select q.id, greatest(q.created_at,
               (select max(a.created_at) from public.support_replies a
                where a.request_id = q.id),
               (select max(f.created_at) from public.support_followups f
                where f.request_id = q.id)) as moved_at
      from public.support_requests q where q.user_id = v_uid
      order by 2 desc limit 50
    ) x), '[]'::jsonb);
end $$;
grant execute on function public.get_support_threads() to authenticated;

-- An answer from the member puts the thread back in the staff queue.
create function public.reply_support(reference text, body text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := auth.uid();
  v_reference text := upper(btrim(coalesce(reply_support.reference, '')));
  v_body text := btrim(coalesce(reply_support.body, ''), E' \t\r\n');
  v_row public.support_requests;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_signed_in', detail = 'Sign in again.';
  end if;
  select * into v_row from public.support_requests q
  where q.reference = v_reference and q.user_id = v_uid for update;
  if v_row.id is null then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'We couldn''t find that message.';
  elsif v_body = '' then
    raise exception using errcode = 'P0001', message = 'too_short', detail = 'Write a reply.';
  elsif char_length(v_body) > 2000 then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = 'Keep it under 2000 characters.';
  elsif not public.consume_rate_limit(v_uid, 'reply_support', 10, 86400) then
    raise exception using errcode = 'P0001', message = 'rate_limited',
      detail = 'You''ve sent several messages today. We''ll answer the ones we have.';
  end if;

  insert into public.support_followups (request_id, text) values (v_row.id, v_body);
  -- One already waiting keeps its time.
  update public.support_requests q set status = 'open', closed_at = null, closed_by = null,
    close_note = null,
    respond_by = coalesce(q.respond_by, now() + case
      when q.topic in ('safety', 'grievance') then interval '24 hours'
      else interval '72 hours' end)
  where q.id = v_row.id;
  if public.support_is_safety_matter(v_row.id) then
    perform public.raise_alert('support_safety', 'warn', 'support:' || v_row.id,
      'A message about safety is waiting in support.',
      jsonb_build_object('request_id', v_row.id));
  end if;
  return public.support_thread(v_row.id);
end $$;
grant execute on function public.reply_support(text, text) to authenticated;

-- Email is only mentioned to someone who has one.
CREATE OR REPLACE FUNCTION public.contact_support(topic text, message text)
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
     or contact_support.topic not in ('help', 'payment', 'safety', 'grievance', 'privacy') then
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
    jsonb_build_object('text', v_text, 'reference', v_reference, 'dedupe', v_id::text),
    'push', now(), true);
  if v_email is not null then
    perform public.enqueue_notification(v_uid, 'staff_message',
      jsonb_build_object('text', v_text, 'dedupe', 'email:' || v_id), 'email');
  end if;
  return jsonb_build_object('reference', v_reference);
end $function$;

CREATE OR REPLACE FUNCTION public.admin_home()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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

    select coalesce(array_agg(e.submitted_at), '{}'),
           count(*) filter (where e.submitted_at < now() - interval '48 hours')
    into v_times, v_late
    from public.events e
    where e.submitted_at is not null and e.approved_at is null and e.cancelled_at is null
      and e.starts_at > now();
    v_queues := v_queues || public.queue_summary('events', v_times, v_late);
  end if;

  if public.is_staff(array['owner', 'safety']::public.staff_role[]) then
    select coalesce(array_agg(coalesce(v.selfie_at, v.created_at)), '{}'),
           count(*) filter (
             where coalesce(v.selfie_at, v.created_at) < now() - interval '48 hours')
    into v_times, v_late
    from public.verifications v
    join public.profiles p on p.id = v.user_id
      and p.onboarding_state not in ('banned', 'deleted')
    where v.status = 'pending' and v.step = 'call' and v.user_id <> v_staff;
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
    select coalesce(array_agg(x.at), '{}'), count(*) filter (where x.late)
    into v_times, v_late
    from (
      select q.created_at as at, coalesce(q.respond_by < now(), false) as late
      from public.support_requests q where q.status = 'open'
      union all
      -- Copies are made by themselves; one that is still waiting needs a person.
      select d.requested_at, true from public.data_requests d
      where d.kind = 'export' and d.status in ('pending', 'processing', 'failed')
        and d.requested_at < now() - interval '1 hour'
        and d.requested_at > now() - interval '30 days'
    ) as x;
    v_queues := v_queues || public.queue_summary('data_requests', v_times, v_late);
  elsif public.is_staff(array['safety']::public.staff_role[]) then
    -- What safety staff answer in the support inbox, when there is any.
    select coalesce(array_agg(q.created_at), '{}'),
           count(*) filter (where q.respond_by < now())
    into v_times, v_late
    from public.support_requests q
    where q.status = 'open' and public.support_is_safety_matter(q.id);
    if cardinality(v_times) > 0 then
      v_queues := v_queues || public.queue_summary('support', v_times, v_late);
    end if;
  end if;

  return jsonb_build_object(
    'queues', v_queues,
    'alerts', coalesce((
      select jsonb_agg(jsonb_build_object('id', a.id, 'kind', a.kind, 'severity', a.severity,
               'text', a.text, 'at', a.created_at) order by a.severity, a.created_at)
      from public.ops_alerts a where a.resolved_at is null and a.acked_at is null),
      '[]'::jsonb));
end $function$;
