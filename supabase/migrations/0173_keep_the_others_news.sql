-- Closing or erasing an account no longer takes from the other person what
-- they still have to hear: that their date is off, that their money is on its
-- way back, or what was decided about them. Erasure removed every notice about
-- a shared date, the news of its cancellation among them, often before it had
-- been sent.

-- News that stands once the date or the other person is gone; also the text
-- that goes in place of such a push ('action_needed', which says what it is
-- about).
create function public.notice_outlives(p_kind text, p_payload jsonb) returns boolean
language sql immutable set search_path = '' as $$
  select coalesce(
    case when p_kind = 'action_needed' then split_part(p_payload ->> 'about', ':', 1)
         else p_kind end
    in ('date_cancelled', 'booking_expired', 'plans_closed', 'payment_refunded',
        'no_show_penalty'),
    false);
$$;

-- As before (0022), sparing all such news from what is dropped unsent.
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

-- As before (0026), keeping the other person's news.
create or replace function public.erase_member(p_user_id uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_row public.profiles;
  v_phone text;
  v_email text;
  v_anon text := gen_random_uuid()::text;
  v_intros text[];
  v_dates text[];
  v_chats text[];
begin
  select * into v_row from public.profiles p where p.id = p_user_id for update;
  if v_row.id is null then
    return false;
  end if;
  -- Only an account whose time has come: this can't be undone.
  if v_row.erase_after is null or v_row.erase_after > now()
     or v_row.onboarding_state not in ('deleted', 'banned')
     or public.erasure_is_held(p_user_id) or public.is_staff_account(p_user_id) then
    raise exception using errcode = 'P0001', message = 'not_due',
      detail = 'This account is not due for erasure.';
  end if;
  select d.phone_e164, d.email::text into v_phone, v_email
  from public.private_details d where d.user_id = p_user_id;
  select coalesce(array_agg(i.id::text), '{}') into v_intros
  from public.introductions i where p_user_id in (i.a_id, i.b_id);
  select coalesce(array_agg(d.id::text), '{}') into v_dates
  from public.dates d where d.intro_id::text = any (v_intros);
  select coalesce(array_agg(c.id::text), '{}') into v_chats
  from public.conversations c where c.date_id::text = any (v_dates);

  if v_phone is not null then
    insert into public.erased_blocks (phone_key, blocker_id)
    select public.phone_key(v_phone), b.blocker_id from public.blocks b
    where b.blocked_id = p_user_id
    on conflict (phone_key, blocker_id) do update set expires_at = excluded.expires_at;
    delete from public.waitlist w where w.phone_e164 = v_phone;
  end if;
  if v_email is not null then
    delete from public.invited_emails e
    where e.email operator(extensions.=) v_email::extensions.citext;
  end if;

  -- The dates go with the account. An escalated check-in is a safety record, so
  -- what happened is noted first.
  insert into public.audit_log (actor_kind, action, target_type, target_id, meta)
  select 'system', 'safety_incident_archived', 'date_checkin', c.id::text,
         jsonb_build_object('priority', c.priority, 'reason', c.reason,
           'escalated_at', c.escalated_at, 'resolved_at', c.resolved_at,
           'outcome', c.outcome)
  from public.date_checkins c
  where c.date_id::text = any (v_dates) and c.escalated_at is not null;

  -- Evidence stays as long as its report needs it, under an id that means nothing.
  update public.report_evidence e set
    messages = replace(e.messages::text, p_user_id::text, v_anon)::jsonb,
    profile = case when r.reported_id = p_user_id
                   then e.profile - array['first_name', 'job_title', 'company', 'education',
                                          'prompts', 'photos']
                   else e.profile end
  from public.reports r
  where r.id = e.report_id
    and (r.reported_id = p_user_id or r.reporter_id = p_user_id
         or strpos(e.messages::text, p_user_id::text) > 0);
  update public.reports r set context_id = v_anon::uuid where r.context_id = p_user_id;
  update public.ops_alerts a set
    context = replace(a.context::text, p_user_id::text, v_anon)::jsonb,
    dedupe_key = replace(a.dedupe_key, p_user_id::text, v_anon)
  where strpos(coalesce(a.context::text, '') || a.dedupe_key, p_user_id::text) > 0;

  -- Money records keep the amounts and Razorpay's ids, not who paid how.
  update public.payments y set raw = (
      select coalesce(jsonb_object_agg(x.key, x.value), '{}'::jsonb)
      from jsonb_each(y.raw) x
      where x.key in ('id', 'entity', 'amount', 'currency', 'status', 'order_id', 'method',
                      'captured', 'fee', 'tax', 'created_at', 'amount_refunded',
                      'refund_status', 'international'))
  where y.user_id = p_user_id and jsonb_typeof(y.raw) = 'object';

  -- Other people's notices about what goes with the account. What is still news
  -- to them stays, without this member's name and leading to their list, as the
  -- date will be gone; the rest would open nothing.
  update public.notifications n
  set payload = n.payload - 'name',
      route = case when n.route like '/dates/%' then '/you/updates' else n.route end
  where public.notice_outlives(n.kind, n.payload)
    and (n.payload ->> 'intro_id' = any (v_intros) or n.payload ->> 'date_id' = any (v_dates));
  delete from public.notifications n
  where not public.notice_outlives(n.kind, n.payload)
    and (n.payload ->> 'intro_id' = any (v_intros)
      or n.payload ->> 'date_id' = any (v_dates)
      or n.payload ->> 'conversation_id' = any (v_chats));
  delete from public.moderation_queue q
  where q.status = 'pending'
    and (q.user_id = p_user_id
      or (q.item_type = 'message' and q.item_id in (
            select m.id from public.messages m where m.conversation_id::text = any (v_chats)))
      or (q.item_type = 'note' and q.item_id in (
            select x.id from public.intro_responses x where x.intro_id::text = any (v_intros))));

  delete from public.invites v where v.inviter_id = p_user_id and v.redeemed_at is null;
  delete from public.support_requests q
  where q.user_id = p_user_id and q.topic in ('help', 'payment');
  -- Grievance, safety and privacy messages are records of what we were told.
  update public.support_requests q set status = 'closed', respond_by = null,
    closed_at = coalesce(q.closed_at, now())
  where q.user_id = p_user_id;
  update public.data_requests d set file_path = null, base_url = null,
    status = case when d.status in ('pending', 'processing') then 'failed' else d.status end
  where d.user_id = p_user_id;
  delete from public.idempotency_keys k where k.user_id = p_user_id;
  delete from public.rate_limits l where l.user_id = p_user_id;

  -- Auth's own records of the person, then the person. The rest cascades.
  delete from auth.audit_log_entries a
  where a.payload ->> 'actor_id' = p_user_id::text
     or a.payload -> 'traits' ->> 'user_id' = p_user_id::text;
  delete from auth.flow_state f where f.user_id = p_user_id;
  delete from auth.users u where u.id = p_user_id;

  insert into public.erasures (user_id_hash)
  values (encode(sha256(convert_to(p_user_id::text, 'utf8')), 'hex'))
  on conflict (user_id_hash) do nothing;
  return true;
end $$;
