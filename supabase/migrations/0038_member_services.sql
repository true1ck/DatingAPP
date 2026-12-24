-- Running the business: the waiting list, members by where they got to, the
-- fuller member page, data copies and deletions for people who write in, and
-- what staff can see of events.

---------------------------------------------------------------------------
-- The waiting list
---------------------------------------------------------------------------
create function public.admin_waitlist(city_code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_city public.cities;
  v_out jsonb;
begin
  perform public.require_staff(array['owner', 'support']::public.staff_role[]);
  select * into v_city from public.cities c where c.code = admin_waitlist.city_code;
  if v_city.code is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such city.';
  end if;
  v_out := jsonb_build_object(
    'city', jsonb_build_object('code', v_city.code, 'name', v_city.name,
      'is_open', v_city.is_open, 'max_male_share', v_city.max_male_share),
    'counts', coalesce((
      select jsonb_agg(jsonb_build_object('gender', x.gender, 'waiting', x.waiting,
               'admitted', x.admitted, 'oldest_at', x.oldest_at) order by x.gender)
      from (
        select w.gender, count(*) filter (where w.admitted_at is null) as waiting,
          count(*) filter (where w.admitted_at is not null) as admitted,
          min(w.created_at) filter (where w.admitted_at is null) as oldest_at
        from public.waitlist w where w.city_code = v_city.code
        group by w.gender) x), '[]'::jsonb),
    'waiting', coalesce((
      select jsonb_agg(x.item order by x.created_at, x.id) from (
        select w.id, w.created_at, jsonb_build_object(
          'waitlist_id', w.id, 'phone_e164', w.phone_e164, 'gender', w.gender,
          'source', w.source, 'joined_at', w.created_at,
          'user_id', p.id, 'first_name', nullif(btrim(p.first_name), '')) as item
        from public.waitlist w
        left join public.private_details d on d.phone_e164 = w.phone_e164
        left join public.profiles p on p.id = d.user_id
        where w.city_code = v_city.code and w.admitted_at is null
        order by w.created_at, w.id limit 200) x), '[]'::jsonb));
  perform public.audit('staff', 'waitlist_viewed', 'city', v_city.code);
  return v_out;
end $$;
grant execute on function public.admin_waitlist(text) to authenticated;

-- One person let in by hand, whatever the balance rule says.
create function public.admin_admit_one(waitlist_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare v_row public.waitlist;
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  update public.waitlist w set admitted_at = now()
  where w.id = admin_admit_one.waitlist_id and w.admitted_at is null
  returning * into v_row;
  if v_row.id is null then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'They are no longer waiting.';
  end if;
  perform public.notify_admitted(v_row.phone_e164, v_row.created_at);
  perform public.audit('staff', 'waitlist_admitted_by_hand', 'waitlist', v_row.id::text,
    jsonb_build_object('city_code', v_row.city_code));
end $$;
grant execute on function public.admin_admit_one(uuid) to authenticated;

---------------------------------------------------------------------------
-- Members by where they have got to
---------------------------------------------------------------------------
create function public.admin_members_by_state(state text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_state text := admin_members_by_state.state;
  v_members jsonb := '[]'::jsonb;
begin
  perform public.require_staff(array['owner', 'support', 'safety']::public.staff_role[]);
  if v_state is not null then
    if v_state <> all (enum_range(null::public.onboarding_state)::text[]) then
      raise exception using errcode = 'P0001', message = 'invalid_status',
        detail = 'Choose one of the listed states.';
    end if;
    select coalesce(jsonb_agg(x.item order by x.created_at desc, x.id), '[]'::jsonb)
    into v_members
    from (
      select p.id, p.created_at, jsonb_build_object(
        'id', p.id, 'first_name', nullif(btrim(p.first_name), ''),
        'phone_e164', d.phone_e164, 'city_code', p.city_code,
        'created_at', p.created_at, 'last_active_at', p.last_active_at,
        'is_test', p.is_test) as item
      from public.profiles p
      left join public.private_details d on d.user_id = p.id
      where p.onboarding_state::text = v_state
      order by p.created_at desc, p.id limit 100) x;
    perform public.audit('staff', 'members_browsed', 'profile', null,
      jsonb_build_object('state', v_state, 'found', jsonb_array_length(v_members)));
  end if;
  return jsonb_build_object(
    'counts', coalesce((
      select jsonb_object_agg(x.state, x.n) from (
        select p.onboarding_state::text as state, count(*) as n
        from public.profiles p group by 1) x), '{}'::jsonb),
    'members', v_members);
end $$;
grant execute on function public.admin_members_by_state(text) to authenticated;

---------------------------------------------------------------------------
-- The member page
---------------------------------------------------------------------------
create or replace function public.admin_member(user_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := admin_member.user_id;
  v_p public.profiles;
  v_safety boolean;
  v_all_support boolean;
begin
  perform public.require_staff(array['owner', 'support', 'safety']::public.staff_role[]);
  select * into v_p from public.profiles p where p.id = v_uid;
  if v_p.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  end if;
  v_safety := public.is_staff(array['owner', 'safety']::public.staff_role[]);
  v_all_support := public.is_staff(array['owner', 'support']::public.staff_role[]);
  perform public.audit('staff', 'member_viewed', 'profile', v_uid::text);
  return jsonb_build_object(
    'profile', jsonb_build_object(
      'id', v_p.id, 'first_name', v_p.first_name,
      'age', date_part('year', age(v_p.birth_date))::int, 'gender', v_p.gender,
      'city_code', v_p.city_code,
      'area', (select a.name from public.areas a where a.id = v_p.area_id),
      'intent', v_p.intent, 'job_title', v_p.job_title, 'company', v_p.company,
      'education', v_p.education,
      'photos', coalesce((select jsonb_agg(jsonb_build_object('path', ph.storage_path,
                    'moderation', ph.moderation) order by ph.position)
                  from public.photos ph where ph.user_id = v_uid), '[]'::jsonb),
      'prompts', coalesce((select jsonb_agg(jsonb_build_object('question', q.question,
                     'answer', pp.answer) order by pp.position)
                   from public.profile_prompts pp join public.prompts q on q.id = pp.prompt_id
                   where pp.user_id = v_uid), '[]'::jsonb)),
    'account', (
      select jsonb_build_object('phone_e164', d.phone_e164, 'email', d.email,
        'created_at', v_p.created_at, 'last_active_at', v_p.last_active_at,
        'state', v_p.onboarding_state, 'suspended_at', v_p.suspended_at,
        'suspend_reason', v_p.suspend_reason, 'reliability', v_p.reliability,
        'cooldown_until', v_p.cooldown_until, 'is_test', v_p.is_test,
        'rejected_final_at', v_p.rejected_final_at, 'review_note', v_p.review_note,
        'erase_after', v_p.erase_after)
      from (select 1) one left join public.private_details d on d.user_id = v_uid),
    'verification', (
      select jsonb_build_object('status', v.status, 'provider', v.provider,
        'completed_at', v.completed_at,
        'doc_last4', (select d.doc_last4 from public.private_details d where d.user_id = v_uid))
      from public.verifications v where v.user_id = v_uid
      order by v.created_at desc limit 1),
    'intros', coalesce((
      select jsonb_agg(x.item order by x.at desc) from (
        select coalesce(i.sent_at, i.created_at) as at, jsonb_build_object(
          'intro_id', i.id, 'status', i.status, 'sent_at', i.sent_at,
          'with', jsonb_build_object('id', o.id, 'first_name', o.first_name)) as item
        from public.introductions i
        join public.profiles o on o.id = case when i.a_id = v_uid then i.b_id else i.a_id end
        where v_uid in (i.a_id, i.b_id)
        order by 1 desc limit 50) x), '[]'::jsonb),
    'dates', coalesce((
      select jsonb_agg(x.item order by x.at desc) from (
        select d.created_at as at, jsonb_build_object(
          'date_id', d.id, 'status', d.status, 'starts_at', s.starts_at, 'venue_name', v.name,
          'cancel_kind', d.cancel_kind,
          'with', jsonb_build_object('id', o.id, 'first_name', o.first_name)) as item
        from public.introductions i
        join public.dates d on d.intro_id = i.id
        join public.profiles o on o.id = case when i.a_id = v_uid then i.b_id else i.a_id end
        left join public.venue_slots s on s.id = d.slot_id
        left join public.venues v on v.id = s.venue_id
        where v_uid in (i.a_id, i.b_id)
        order by d.created_at desc limit 50) x), '[]'::jsonb),
    'payments', coalesce((
      select jsonb_agg(jsonb_build_object('payment_id', y.id, 'date_id', y.date_id,
               'purpose', y.purpose, 'amount_paise', y.amount_paise, 'status', y.status,
               'created_at', y.created_at) order by y.created_at desc)
      from public.payments y where y.user_id = v_uid), '[]'::jsonb),
    'reports_by', coalesce((
      select jsonb_agg(jsonb_build_object('id', r.id, 'reported_id', r.reported_id,
               'category', r.category, 'priority', r.priority, 'status', r.status,
               'created_at', r.created_at) order by r.created_at desc)
      from public.reports r where r.reporter_id = v_uid), '[]'::jsonb),
    'reports_about', coalesce((
      select jsonb_agg(jsonb_build_object('id', r.id, 'reporter_id', r.reporter_id,
               'category', r.category, 'priority', r.priority, 'status', r.status,
               'created_at', r.created_at, 'resolution', r.resolution)
               order by r.created_at desc)
      from public.reports r where r.reported_id = v_uid), '[]'::jsonb),
    -- Missed check-ins and calls for help on their dates, theirs or the other's.
    'incidents', coalesce((
      select jsonb_agg(
               case when v_safety then public.incident_record(c.id)
                    else public.incident_record(c.id) - 'note' end
               order by c.escalated_at desc)
      from public.date_checkins c
      join public.dates d on d.id = c.date_id
      join public.introductions i on i.id = d.intro_id
      where v_uid in (i.a_id, i.b_id) and c.escalated_at is not null), '[]'::jsonb),
    -- What the other person on a date said about them not turning up.
    'no_shows', coalesce((
      select jsonb_agg(jsonb_build_object('date_id', f.date_id,
               'outcome', f.no_show_outcome, 'at', f.created_at,
               'by', jsonb_build_object('id', o.id, 'first_name', o.first_name))
               order by f.created_at desc)
      from public.feedback f
      join public.dates d on d.id = f.date_id
      join public.introductions i on i.id = d.intro_id
      join public.profiles o on o.id = f.user_id
      where v_uid in (i.a_id, i.b_id) and f.user_id <> v_uid
        and f.no_show_outcome is not null), '[]'::jsonb),
    'support', coalesce((
      select jsonb_agg(public.support_item(q.id) order by q.created_at desc)
      from public.support_requests q
      where q.user_id = v_uid
        and (v_all_support or public.support_is_safety_matter(q.id))), '[]'::jsonb),
    'audit', coalesce((
      select jsonb_agg(x.item order by x.id desc) from (
        select l.id, jsonb_build_object('at', l.created_at, 'action', l.action,
          'actor_kind', l.actor_kind, 'actor_id', l.actor_id, 'meta', l.meta) as item
        from public.audit_log l where l.target_id = v_uid::text
        order by l.id desc limit 50) x), '[]'::jsonb));
end $$;

---------------------------------------------------------------------------
-- A copy or a deletion for someone who wrote in
---------------------------------------------------------------------------
alter table public.data_requests
  add column requested_by uuid references auth.users(id) on delete set null;
comment on column public.data_requests.requested_by is
  'The staff member who asked for it on the member''s behalf.';

create function public.admin_request_export(user_id uuid, reason text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'support']::public.staff_role[]);
  v_uid uuid := admin_request_export.user_id;
  v_reason text := btrim(coalesce(admin_request_export.reason, ''), E' \t\r\n');
  v_id uuid;
begin
  if char_length(v_reason) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 500 characters.';
  end if;
  perform 1 from public.profiles p where p.id = v_uid for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  elsif exists (select 1 from public.data_requests d
                where d.user_id = v_uid and d.kind = 'export'
                  and d.status in ('pending', 'processing')) then
    raise exception using errcode = 'P0001', message = 'request_pending',
      detail = 'A copy is already being prepared.';
  end if;
  insert into public.data_requests (user_id, kind, requested_by)
  values (v_uid, 'export', v_staff) returning id into v_id;
  perform public.audit('staff', 'export_requested', 'data_request', v_id::text,
    jsonb_build_object('user_id', v_uid, 'reason', v_reason));
  return jsonb_build_object('request_id', v_id, 'status', 'pending');
end $$;
grant execute on function public.admin_request_export(uuid, text) to authenticated;

create function public.admin_delete_member(user_id uuid, reason text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'support']::public.staff_role[]);
  v_uid uuid := admin_delete_member.user_id;
  v_reason text := btrim(coalesce(admin_delete_member.reason, ''), E' \t\r\n');
  v_p public.profiles;
  v_after timestamptz;
begin
  if char_length(v_reason) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 500 characters.';
  end if;
  select * into v_p from public.profiles p where p.id = v_uid for update;
  if v_p.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  elsif v_uid = v_staff or public.is_staff_account(v_uid) then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Remove the staff role first.';
  elsif v_p.erase_after is not null then
    raise exception using errcode = 'P0001', message = 'already_ordered',
      detail = 'This account is already due to be erased.';
  end if;
  v_after := now() + make_interval(days => (public.cfg('hard_delete_after_days') #>> '{}')::int);
  perform public.schedule_erasure(v_uid, v_after);
  delete from auth.sessions s where s.user_id = v_uid;
  perform public.audit('staff', 'member_deletion_ordered', 'profile', v_uid::text,
    jsonb_build_object('reason', v_reason));
  return jsonb_build_object('hard_delete_on', (v_after at time zone 'Asia/Kolkata')::date);
end $$;
grant execute on function public.admin_delete_member(uuid, text) to authenticated;

-- A finished copy that staff may fetch: one staff asked for, for an account
-- that can't sign in to fetch it.
create function public.staff_may_read_export(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.is_staff(array['owner', 'support']::public.staff_role[]) and exists (
    select 1 from public.data_requests d
    join public.profiles p on p.id = d.user_id
    where d.file_path = p_name and d.kind = 'export' and d.status = 'done'
      and d.requested_by is not null and p.onboarding_state in ('banned', 'deleted')
      and public.export_expires_at(d.completed_at) > now());
$$;
grant execute on function public.staff_may_read_export(text) to authenticated;
create policy exports_staff_read on storage.objects for select to authenticated
  using (bucket_id = 'exports' and public.staff_may_read_export(name));

create function public.admin_export_file(request_id uuid) returns text
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare v_path text;
begin
  perform public.require_staff(array['owner', 'support']::public.staff_role[]);
  select d.file_path into v_path from public.data_requests d
  where d.id = admin_export_file.request_id and public.staff_may_read_export(d.file_path);
  if v_path is null then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'There is no copy here to download.';
  end if;
  perform public.audit('staff', 'export_downloaded', 'data_request',
    admin_export_file.request_id::text);
  return v_path;
end $$;
grant execute on function public.admin_export_file(uuid) to authenticated;

-- Someone whose account is closed isn't told by the app; staff send it.
create or replace function public.finish_export(p_request_id uuid, p_file_path text, p_error text)
returns void
language plpgsql security definer set search_path = '' as $$
declare v_row public.data_requests;
begin
  update public.data_requests d set
    status = case when p_error is null then 'done'
                  when d.attempts >= 3 then 'failed'
                  else 'pending' end,
    file_path = case when p_error is null then p_file_path end,
    error = left(p_error, 300),
    completed_at = case when p_error is null or d.attempts >= 3 then now() end
  where d.id = p_request_id and d.status = 'processing'
  returning * into v_row;
  if v_row.status = 'done' then
    if exists (select 1 from public.profiles p where p.id = v_row.user_id
               and p.onboarding_state not in ('banned', 'deleted')) then
      perform public.enqueue_notification(v_row.user_id, 'export_ready',
        jsonb_build_object('dedupe', v_row.id::text));
    end if;
  elsif v_row.status = 'failed' then
    perform public.raise_alert('export_failed', 'warn', 'export_failed:' || v_row.id,
      'A member''s copy of their data could not be made.',
      jsonb_build_object('request_id', v_row.id));
  end if;
end $$;

create or replace function public.admin_data_requests() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'support']::public.staff_role[]);
  return jsonb_build_object(
    'exports', coalesce((
      select jsonb_agg(item order by requested_at desc) from (
        select d.requested_at, jsonb_build_object('request_id', d.id, 'user_id', d.user_id,
          'first_name', p.first_name, 'status', d.status, 'requested_at', d.requested_at,
          'completed_at', d.completed_at, 'error', d.error,
          'requested_by', (select u.email from auth.users u where u.id = d.requested_by),
          'staff_can_download',
            coalesce(d.file_path is not null
                     and public.staff_may_read_export(d.file_path), false)) as item
        from public.data_requests d
        left join public.profiles p on p.id = d.user_id
        where d.kind = 'export'
          and (d.status <> 'done' or d.requested_at > now() - interval '30 days')
        order by d.requested_at desc limit 100) x), '[]'::jsonb),
    'deletions', coalesce((
      select jsonb_agg(item order by erase_after) from (
        select p.erase_after, jsonb_build_object('user_id', p.id, 'first_name', p.first_name,
          'state', p.onboarding_state, 'requested_at', p.deleted_at,
          'hard_delete_on', (p.erase_after at time zone 'Asia/Kolkata')::date,
          'held', public.erasure_is_held(p.id)) as item
        from public.profiles p
        where p.erase_after is not null
        order by p.erase_after limit 200) x), '[]'::jsonb),
    'erased_last_30_days', (
      select count(*) from public.erasures e where e.erased_at > now() - interval '30 days'));
end $$;

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
-- Who is coming, with the numbers to reach them.
create function public.admin_event_guests(event_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_id uuid := admin_event_guests.event_id;
  v_out jsonb;
begin
  perform public.require_staff(array['owner', 'safety']::public.staff_role[]);
  if not exists (select 1 from public.events e where e.id = v_id) then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such event.';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
      'user_id', p.id, 'first_name', p.first_name, 'gender', p.gender,
      'age', date_part('year', age(p.birth_date))::int, 'phone_e164', d.phone_e164,
      'status', r.status, 'checked_in_at', r.checked_in_at, 'reserved_at', r.created_at,
      'suspended', p.suspended_at is not null)
    order by (r.status <> 'going'), (r.status <> 'waitlisted'), p.first_name, p.id),
    '[]'::jsonb)
  into v_out
  from public.event_rsvps r
  join public.profiles p on p.id = r.user_id
  left join public.private_details d on d.user_id = p.id
  where r.event_id = v_id;
  perform public.audit('staff', 'event_guests_viewed', 'event', v_id::text);
  return v_out;
end $$;
grant execute on function public.admin_event_guests(uuid) to authenticated;

-- Events that are over or were cancelled.
create function public.admin_events_past() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'reviewer', 'safety']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(x.item order by x.starts_at desc, x.id) from (
      select e.id, e.starts_at, jsonb_build_object(
        'event_id', e.id, 'title', e.title, 'city_code', e.city_code,
        'host', (select jsonb_build_object('id', p.id, 'name', p.name)
                 from public.partners p where p.id = e.partner_id),
        'venue_name', (select v.name from public.venues v where v.id = e.venue_id),
        'starts_at', e.starts_at, 'ends_at', e.ends_at, 'capacity', e.capacity,
        'going', (select count(*) from public.event_rsvps r
                  where r.event_id = e.id and r.status = 'going'),
        'checked_in', (select count(*) from public.event_rsvps r
                       where r.event_id = e.id and r.checked_in_at is not null),
        'cancelled_at', e.cancelled_at, 'cancel_reason', e.cancel_reason,
        'is_test', e.is_test) as item
      from public.events e
      where e.cancelled_at is not null or (e.approved_at is not null and e.ends_at <= now())
      order by e.starts_at desc, e.id limit 100) x), '[]'::jsonb);
end $$;
grant execute on function public.admin_events_past() to authenticated;

-- A correction to the words on an event. The time, place, price and size stay
-- the host's to change.
create function public.admin_event_edit(event_id uuid, title text, description text default null)
returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_title text := btrim(coalesce(admin_event_edit.title, ''), E' \t\r\n');
  v_description text :=
    nullif(btrim(coalesce(admin_event_edit.description, ''), E' \t\r\n'), '');
  v_event public.events;
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  select * into v_event from public.events e
  where e.id = admin_event_edit.event_id for update;
  if v_event.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such event.';
  elsif v_event.cancelled_at is not null or v_event.ends_at <= now() then
    raise exception using errcode = 'P0001', message = 'not_open',
      detail = 'This event can no longer be changed.';
  elsif v_event.pending_submitted_at is not null then
    raise exception using errcode = 'P0001', message = 'change_waiting',
      detail = 'Decide the host''s change first.';
  elsif char_length(v_title) not between 3 and 80 then
    raise exception using errcode = 'P0001', message = 'invalid_title',
      detail = 'Give it a title of 3 to 80 characters.';
  elsif char_length(v_description) > 2000 then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = 'Keep the description under 2000 characters.';
  elsif public.has_contact_details(concat_ws(' ', v_title, v_description)) then
    raise exception using errcode = 'P0001', message = 'contains_contact_details',
      detail = 'Events can''t carry contact details or links.';
  end if;
  update public.events e set title = v_title, description = v_description
  where e.id = v_event.id;
  perform public.audit('staff', 'event_edited', 'event', v_event.id::text,
    jsonb_build_object('before', jsonb_build_object('title', v_event.title,
                                                    'description', v_event.description)));
end $$;
grant execute on function public.admin_event_edit(uuid, text, text) to authenticated;

create or replace function public.admin_events_queue() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'event_id', e.id, 'title', s.title, 'description', s.description,
             'image_url', public.public_file_url('event-assets', s.image_path),
             'partner', jsonb_build_object('id', p.id, 'name', p.name, 'kind', p.kind,
               'live', public.partner_is_live(p.id),
               'vetted', p.vetted_at is not null and public.vetting_complete(p.vetting)),
             'city_code', e.city_code, 'venue', public.venue_json(s.venue_id),
             'starts_at', s.starts_at, 'ends_at', s.ends_at, 'capacity', s.capacity,
             'age_min', s.age_min, 'age_max', s.age_max,
             'target_women_share', s.target_women_share, 'price_paise', s.price_paise,
             'is_test', e.is_test,
             'submitted_at', coalesce(e.pending_submitted_at, e.submitted_at),
             'change_of_live', e.approved_at is not null,
             'changed', case when e.approved_at is not null then (
               select coalesce(jsonb_agg(c.key order by c.key), '[]'::jsonb)
               from jsonb_each(to_jsonb(s)) c
               where c.value is distinct from to_jsonb(e) -> c.key) end,
             -- What it was sent back for before.
             'history', coalesce((
               select jsonb_agg(jsonb_build_object('at', a.created_at,
                        'note', a.meta ->> 'note') order by a.id desc)
               from public.audit_log a
               where a.target_id = e.id::text
                 and a.action in ('event_request_changes', 'event_change_request_changes')),
               '[]'::jsonb))
             order by coalesce(e.pending_submitted_at, e.submitted_at), e.id)
    from public.events e
    join public.partners p on p.id = e.partner_id
    cross join lateral jsonb_populate_record(e, coalesce(e.pending_change, '{}'::jsonb)) s
    where e.cancelled_at is null and e.starts_at > now()
      and case when e.approved_at is null then e.submitted_at is not null
               else e.pending_submitted_at is not null end), '[]'::jsonb);
end $$;
