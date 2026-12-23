-- WP9, privacy and support: the copy of a member's data, account deletion and
-- restore, erasure after 30 days or after a year of silence, consent choices and
-- the support inbox.
--
-- Rules every function here keeps:
--   * an export holds what the member gave and what was worked out about them,
--     and nothing about anybody else;
--   * erasure removes files first and the database in one transaction, so a
--     night that fails halfway is simply finished the next night;
--   * money records and safety records stay, without the person.

---------------------------------------------------------------------------
-- Schema
---------------------------------------------------------------------------
alter table public.profiles
  add column deleted_from_state public.onboarding_state,
  -- When the nightly job may erase the account. Null: not asked for.
  add column erase_after timestamptz,
  -- Set while the job works, after which nothing can be brought back.
  add column erasing_at timestamptz,
  add column inactive_notice smallint not null default 0,
  add column inactive_notice_at timestamptz;
create index profiles_erase_idx on public.profiles (erase_after) where erase_after is not null;

alter table public.data_requests
  add column claimed_at timestamptz,
  add column attempts int not null default 0,
  add column error text check (char_length(error) <= 300),
  -- The public address the member reached us on, for the links inside the copy.
  add column base_url text;
create unique index data_requests_one_open_export on public.data_requests (user_id)
  where kind = 'export' and status in ('pending', 'processing');

-- What a backup must not bring back: `mila restore` replays these.
create table public.erasures (
  user_id_hash text primary key,
  erased_at timestamptz not null default now()
);
alter table public.erasures enable row level security;  -- server only

-- Keys that never leave the database.
create table public.server_secrets (
  name text primary key,
  value text not null
);
alter table public.server_secrets enable row level security;
revoke all on public.server_secrets from service_role;
insert into public.server_secrets (name, value)
values ('phone_key', encode(extensions.gen_random_bytes(32), 'hex'));

-- A block somebody made must outlive the account it names, or deleting and
-- joining again would undo it. The number is kept only as a keyed hash.
create table public.erased_blocks (
  phone_key text not null,
  blocker_id uuid not null references public.profiles(id) on delete cascade,
  expires_at timestamptz not null default now() + interval '12 months',
  primary key (phone_key, blocker_id)
);
alter table public.erased_blocks enable row level security;  -- server only

create table public.support_requests (
  id uuid primary key default gen_random_uuid(),
  reference text not null unique,
  user_id uuid references public.profiles(id) on delete set null,
  topic text not null check (topic in ('help', 'payment', 'safety', 'grievance', 'privacy')),
  message text not null check (char_length(message) between 10 and 2000),
  status text not null default 'open' check (status in ('open', 'closed')),
  -- When an answer is owed; null once one has been given.
  respond_by timestamptz,
  replied_at timestamptz,
  closed_at timestamptz,
  created_at timestamptz not null default now()
);
alter table public.support_requests enable row level security;  -- through the RPCs only
create index support_requests_open_idx on public.support_requests (respond_by)
  where status = 'open';
create index support_requests_user_idx on public.support_requests (user_id);

create table public.support_replies (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.support_requests(id) on delete cascade,
  staff_id uuid references auth.users(id) on delete set null,
  text text not null check (char_length(text) between 1 and 2000),
  created_at timestamptz not null default now()
);
alter table public.support_replies enable row level security;  -- through the RPCs only
create index support_replies_request_idx on public.support_replies (request_id);

insert into public.notification_templates (kind, channel, title, body, category, critical)
values ('staff_message', 'email', 'A message from the Mila team', '{text}', 'general', false)
on conflict (kind, channel) do nothing;

---------------------------------------------------------------------------
-- Consent choices
---------------------------------------------------------------------------
create function public.get_consents() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_uid uuid := public.require_member();
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object('purpose', c.purpose, 'granted', c.granted,
             'notice_version', c.notice_version, 'at', c.created_at) order by c.purpose)
    from (select distinct on (x.purpose) x.purpose, x.granted, x.notice_version, x.created_at
          from public.consents x where x.user_id = v_uid
          order by x.purpose, x.created_at desc, x.id desc) c), '[]'::jsonb);
end $$;
grant execute on function public.get_consents() to authenticated;

create function public.set_consent(purpose text, granted boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_member();
  v_version text := public.cfg('consent_notice_version') #>> '{}';
begin
  if set_consent.purpose = 'core_service' then
    raise exception using errcode = 'P0001', message = 'use_delete',
      detail = 'We can''t run your account without this. You can delete it instead.';
  elsif set_consent.purpose is null or set_consent.granted is null
     or set_consent.purpose not in ('analytics', 'marketing', 'research') then
    raise exception using errcode = 'P0001', message = 'invalid_purpose',
      detail = 'Unknown consent option.';
  end if;
  if set_consent.granted is distinct from (
       select c.granted from public.consents c
       where c.user_id = v_uid and c.purpose = set_consent.purpose
       order by c.created_at desc, c.id desc limit 1) then
    insert into public.consents (user_id, purpose, notice_version, granted, created_at)
    values (v_uid, set_consent.purpose, v_version, set_consent.granted, clock_timestamp());
  end if;
  if set_consent.purpose = 'marketing' then
    update public.private_details d set marketing_opt_in = set_consent.granted
    where d.user_id = v_uid;
  end if;
end $$;
grant execute on function public.set_consent(text, boolean) to authenticated;

---------------------------------------------------------------------------
-- The copy of your data
---------------------------------------------------------------------------
create function public.request_export(p_user_id uuid, p_base_url text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_state public.onboarding_state;
  v_id uuid;
begin
  -- The row lock also makes two taps at once take turns.
  select p.onboarding_state into v_state from public.profiles p
  where p.id = p_user_id for update;
  if v_state is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  elsif v_state in ('banned', 'deleted') then
    raise exception using errcode = 'P0001', message = 'account_closed',
      detail = 'This account is closed. Write to us and we''ll send your data.';
  elsif exists (select 1 from public.data_requests d
                where d.user_id = p_user_id and d.kind = 'export'
                  and d.status in ('pending', 'processing')) then
    raise exception using errcode = 'P0001', message = 'request_pending',
      detail = 'Your copy is already being prepared.';
  elsif exists (select 1 from public.data_requests d
                where d.user_id = p_user_id and d.kind = 'export' and d.status = 'done'
                  and d.requested_at > now() - interval '24 hours') then
    raise exception using errcode = 'P0001', message = 'rate_limited',
      detail = 'You can ask for one copy a day.';
  elsif not public.consume_rate_limit(p_user_id, 'export', 5, 86400) then
    raise exception using errcode = 'P0001', message = 'rate_limited',
      detail = 'Try again tomorrow.';
  end if;
  insert into public.data_requests (user_id, kind, base_url)
  values (p_user_id, 'export', p_base_url)
  returning id into v_id;
  perform public.audit('member', 'export_requested', 'data_request', v_id::text,
    jsonb_build_object('user_id', p_user_id));
  return jsonb_build_object('request_id', v_id, 'status', 'pending');
end $$;
grant execute on function public.request_export(uuid, text) to service_role;

-- How long a finished copy stays.
create function public.export_expires_at(p_completed_at timestamptz) returns timestamptz
language sql immutable set search_path = '' as $$
  select p_completed_at + interval '7 days';
$$;

create function public.get_export() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_uid uuid := public.require_member();
begin
  return (
    select jsonb_strip_nulls(jsonb_build_object(
      'request_id', d.id, 'status', d.status, 'requested_at', d.requested_at,
      'expires_at', case when d.status = 'done'
                         then public.export_expires_at(d.completed_at) end))
    from public.data_requests d
    where d.user_id = v_uid and d.kind = 'export'
    order by d.requested_at desc limit 1);
end $$;
grant execute on function public.get_export() to authenticated;

-- Work for export-build. A claim that was never finished is taken up again.
create function public.claim_exports(p_limit int default 5) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_claimed jsonb;
begin
  -- Given up on: the member can ask again.
  update public.data_requests d set status = 'failed', completed_at = now()
  where d.kind = 'export' and d.status = 'processing' and d.attempts >= 3
    and d.claimed_at < now() - interval '10 minutes';
  with due as (
    select d.id from public.data_requests d
    where d.kind = 'export' and d.user_id is not null and d.attempts < 3
      and (d.status = 'pending'
           or (d.status = 'processing' and d.claimed_at < now() - interval '10 minutes'))
    order by d.requested_at
    limit least(greatest(coalesce(p_limit, 5), 1), 20)
    for update skip locked
  ), claimed as (
    update public.data_requests d
    set status = 'processing', claimed_at = now(), attempts = d.attempts + 1
    from due where d.id = due.id
    returning d.id, d.user_id, d.base_url
  )
  select jsonb_agg(jsonb_build_object('request_id', c.id, 'user_id', c.user_id,
           'base_url', coalesce(nullif(rtrim(public.cfg('api_url') #>> '{}', '/'), ''),
                                c.base_url)))
  into v_claimed from claimed c;
  return coalesce(v_claimed, '[]'::jsonb);
end $$;
grant execute on function public.claim_exports(int) to service_role;

create function public.finish_export(p_request_id uuid, p_file_path text, p_error text)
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
    perform public.enqueue_notification(v_row.user_id, 'export_ready',
      jsonb_build_object('dedupe', v_row.id::text));
  elsif v_row.status = 'failed' then
    perform public.raise_alert('export_failed', 'warn', 'export_failed:' || v_row.id,
      'A member''s copy of their data could not be made.',
      jsonb_build_object('request_id', v_row.id));
  end if;
end $$;
grant execute on function public.finish_export(uuid, text, text) to service_role;

-- The file behind export-download. Only its owner gets an answer.
create function public.export_file(p_user_id uuid, p_request_id uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
declare v_row public.data_requests;
begin
  select * into v_row from public.data_requests d
  where d.id = p_request_id and d.user_id = p_user_id and d.kind = 'export';
  if v_row.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such copy.';
  elsif v_row.status <> 'done' or v_row.file_path is null
     or public.export_expires_at(v_row.completed_at) <= now() then
    raise exception using errcode = 'P0001', message = 'not_ready',
      detail = 'This copy isn''t ready, or has expired. Ask for a new one.';
  end if;
  return v_row.file_path;
end $$;
grant execute on function public.export_file(uuid, uuid) to service_role;

create function public.exports_due_for_deletion(p_limit int default 500) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('request_id', x.id, 'file_path', x.file_path)),
                  '[]'::jsonb)
  from (select d.id, d.file_path from public.data_requests d
        where d.kind = 'export' and d.file_path is not null
          and public.export_expires_at(d.completed_at) <= now()
        order by d.completed_at
        limit least(greatest(coalesce(p_limit, 500), 1), 1000)) x;
$$;
grant execute on function public.exports_due_for_deletion(int) to service_role;

create function public.mark_exports_deleted(p_ids uuid[]) returns void
language sql security definer set search_path = '' as $$
  update public.data_requests d set file_path = null where d.id = any (p_ids);
$$;
grant execute on function public.mark_exports_deleted(uuid[]) to service_role;

-- Everything held about one member. Other people appear only as "your
-- introduction on 24 December": no name, note, message or id of theirs, and
-- nothing they reported. Photos are paths here; export-build turns them into
-- links.
create function public.export_data(p_user_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_p public.profiles;
  v_d public.private_details;
  v_out jsonb;
begin
  select * into v_p from public.profiles p where p.id = p_user_id;
  if v_p.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  end if;
  select * into v_d from public.private_details d where d.user_id = p_user_id;

  v_out := jsonb_build_object(
    'generated_at', now(),
    'about_this_file', 'What Mila holds about you: what you gave us and what we worked out '
      || 'from it. Other people appear only by the date you were introduced.',
    'account', jsonb_build_object(
      'id', v_p.id, 'phone', v_d.phone_e164, 'email', v_d.email,
      'legal_name', v_d.legal_name, 'identity_document_last_4', v_d.doc_last4,
      'marketing_messages', v_d.marketing_opt_in, 'joined_at', v_p.created_at,
      'state', v_p.onboarding_state, 'last_active_at', v_p.last_active_at,
      'paused_at', v_p.paused_at),
    'profile', jsonb_build_object(
      'first_name', v_p.first_name, 'gender', v_p.gender, 'interested_in', v_p.interested_in,
      'birth_date', v_p.birth_date,
      'city', (select c.name from public.cities c where c.code = v_p.city_code),
      'area', (select a.name from public.areas a where a.id = v_p.area_id),
      'intent', v_p.intent, 'job_title', v_p.job_title, 'company', v_p.company,
      'education', v_p.education, 'height_cm', v_p.height_cm, 'languages', v_p.languages,
      'religion', v_p.religion, 'diet', v_p.diet, 'smoking', v_p.smoking,
      'drinking', v_p.drinking, 'has_children', v_p.has_children,
      'wants_children', v_p.wants_children, 'photos_hidden_until_mutual', v_p.private_photos,
      'submitted_at', v_p.profile_submitted_at, 'note_from_our_reviewers', v_p.review_note),
    'worked_out_about_you', jsonb_build_object(
      'reliability_score', v_p.reliability, 'unanswered_weeks', v_p.ignored_weeks,
      'paused_after_no_show_until', v_p.cooldown_until, 'invites_left', v_p.invites_left,
      'profile_checked_by_us', v_p.is_reviewed, 'on_hold_since', v_p.suspended_at,
      'matching', 'Your written answers are also stored as a list of numbers used to '
        || 'compare people. It holds nothing you did not write.'),
    'photos', coalesce((
      select jsonb_agg(jsonb_build_object('storage_path', ph.storage_path,
               'position', ph.position, 'added_at', ph.created_at, 'review', ph.moderation,
               'rejection_reason', ph.rejection_reason, 'face_found', ph.has_face,
               'matches_selfie', ph.matches_selfie) order by ph.position)
      from public.photos ph where ph.user_id = p_user_id), '[]'::jsonb),
    'prompt_answers', coalesce((
      select jsonb_agg(jsonb_build_object('question', q.question, 'answer', pp.answer,
               'written_at', pp.created_at, 'review', pp.moderation,
               'rejection_reason', pp.rejection_reason) order by pp.position)
      from public.profile_prompts pp join public.prompts q on q.id = pp.prompt_id
      where pp.user_id = p_user_id), '[]'::jsonb));

  v_out := v_out || jsonb_build_object(
    'interview_answers', coalesce((
      select jsonb_agg(jsonb_build_object('question', q.question,
               'answer', case
                 when a.written is not null then to_jsonb(a.written)
                 when a.scale_value is not null then to_jsonb(a.scale_value)
                 else (select coalesce(jsonb_agg(o ->> 'label'), '[]'::jsonb)
                       from jsonb_array_elements(q.options) o
                       where o ->> 'id' = any (a.choice_ids))
               end,
               'answered_at', a.updated_at) order by q.sort, q.id)
      from public.interview_answers a
      join public.interview_questions q on q.id = a.question_id
      where a.user_id = p_user_id), '[]'::jsonb),
    'preferences', coalesce((
      select jsonb_agg(jsonb_build_object('about', x.attribute, 'importance', x.importance,
               'value', x.value) order by x.attribute)
      from public.preferences x where x.user_id = p_user_id), '[]'::jsonb),
    'consents', coalesce((
      select jsonb_agg(jsonb_build_object('purpose', c.purpose, 'granted', c.granted,
               'notice_version', c.notice_version, 'at', c.created_at) order by c.created_at)
      from public.consents c where c.user_id = p_user_id), '[]'::jsonb),
    'identity_checks', coalesce((
      select jsonb_agg(jsonb_build_object('provider', v.provider, 'result', v.status,
               'document', v.doc_kind, 'started_at', v.created_at,
               'completed_at', v.completed_at, 'liveness_passed', v.liveness_passed,
               'face_match_score', v.face_match_score, 'name_matched', v.name_match,
               'date_of_birth', v.dob, 'failure_reason', v.failure_reason,
               'selfie_deleted_at', v.selfie_deleted_at) order by v.created_at)
      from public.verifications v where v.user_id = p_user_id), '[]'::jsonb),
    'devices', coalesce((
      select jsonb_agg(jsonb_build_object('platform', x.platform, 'app_version', x.app_version,
               'last_seen_at', x.last_seen_at) order by x.last_seen_at)
      from public.devices x where x.user_id = p_user_id), '[]'::jsonb),
    'notification_settings', (
      select jsonb_build_object('reminders', s.reminders, 'events', s.events)
      from public.notification_settings s where s.user_id = p_user_id),
    -- Titles can name the other person, so only what was sent and when.
    'notifications', coalesce((
      select jsonb_agg(jsonb_build_object('kind', n.kind, 'channel', n.channel,
               'at', n.scheduled_for, 'read_at', n.read_at) order by n.scheduled_for)
      from public.notifications n where n.user_id = p_user_id), '[]'::jsonb));

  v_out := v_out || jsonb_build_object(
    'introductions', coalesce((
      select jsonb_agg(jsonb_build_object(
               'introduced_on', (i.sent_at at time zone 'Asia/Kolkata')::date,
               'both_said_yes_at', i.mutual_at,
               'your_answer', (
                 select jsonb_build_object('answer', r.kind, 'your_note', r.note,
                          'reason_for_passing', r.pass_reason, 'at', r.responded_at)
                 from public.intro_responses r
                 where r.intro_id = i.id and r.user_id = p_user_id)) order by i.sent_at)
      from public.introductions i
      where p_user_id in (i.a_id, i.b_id) and i.sent_at is not null), '[]'::jsonb),
    'dates', coalesce((
      select jsonb_agg(jsonb_build_object(
               'introduced_on', (i.sent_at at time zone 'Asia/Kolkata')::date,
               'at', s.starts_at, 'venue', w.name, 'status', d.status,
               'you_cancelled', coalesce(d.cancelled_by = p_user_id, false),
               'check_ins', (
                 select coalesce(jsonb_agg(jsonb_build_object('due_at', c.due_at,
                          'answered_at', c.answered_at, 'answer', c.answer)
                          order by c.due_at), '[]'::jsonb)
                 from public.date_checkins c
                 where c.date_id = d.id and c.user_id = p_user_id),
               'your_feedback', (
                 select jsonb_build_object('showed_up', f.showed_up,
                          'meet_again', f.meet_again, 'matched_profile', f.matched_profile,
                          'felt_safe', f.felt_safe, 'comment', f.comment,
                          'no_show', f.no_show_outcome, 'at', f.created_at)
                 from public.feedback f
                 where f.date_id = d.id and f.user_id = p_user_id),
               'shared_with_a_friend', (
                 select coalesce(jsonb_agg(jsonb_build_object('at', l.created_at,
                          'expires_at', l.expires_at) order by l.created_at), '[]'::jsonb)
                 from public.share_links l
                 where l.date_id = d.id and l.user_id = p_user_id)) order by d.created_at)
      from public.dates d
      join public.introductions i on i.id = d.intro_id
      left join public.venue_slots s on s.id = d.slot_id
      left join public.venues w on w.id = s.venue_id
      where p_user_id in (i.a_id, i.b_id)), '[]'::jsonb),
    'messages_you_sent', coalesce((
      select jsonb_agg(jsonb_build_object('at', m.created_at, 'text', m.body,
               'held_for_review', m.held) order by m.created_at)
      from public.messages m where m.sender_id = p_user_id), '[]'::jsonb),
    'people_you_blocked', coalesce((
      select jsonb_agg(jsonb_build_object('at', b.created_at) order by b.created_at)
      from public.blocks b where b.blocker_id = p_user_id), '[]'::jsonb),
    -- Yours only. Reports about you are never listed: they would show who made them.
    'reports_you_made', coalesce((
      select jsonb_agg(jsonb_build_object('at', r.created_at, 'about', r.context_type,
               'category', r.category, 'what_you_wrote', r.details, 'status', r.status)
               order by r.created_at)
      from public.reports r where r.reporter_id = p_user_id), '[]'::jsonb));

  v_out := v_out || jsonb_build_object(
    'events', coalesce((
      select jsonb_agg(jsonb_build_object('title', e.title, 'starts_at', e.starts_at,
               'status', r.status, 'ticket_code', r.ticket_code,
               'reserved_at', r.created_at, 'checked_in_at', r.checked_in_at,
               'people_you_picked', (select count(*) from public.event_picks k
                 where k.event_id = e.id and k.picker_id = p_user_id)) order by e.starts_at)
      from public.event_rsvps r join public.events e on e.id = r.event_id
      where r.user_id = p_user_id), '[]'::jsonb),
    'communities', coalesce((
      select jsonb_agg(jsonb_build_object('name', n.name, 'code', m.code,
               'joined_at', m.attributed_at) order by m.attributed_at)
      from public.partner_members m join public.partners n on n.id = m.partner_id
      where m.user_id = p_user_id), '[]'::jsonb),
    'invites_you_made', coalesce((
      select jsonb_agg(jsonb_build_object('code', v.code, 'made_at', v.created_at,
               'expires_at', v.expires_at, 'used', v.redeemed_at is not null)
               order by v.created_at)
      from public.invites v where v.inviter_id = p_user_id), '[]'::jsonb),
    'waiting_list', (
      select jsonb_build_object('city', w.city_code, 'joined_at', w.created_at,
               'admitted_at', w.admitted_at, 'source', w.source)
      from public.waitlist w where w.phone_e164 = v_d.phone_e164),
    'payments', coalesce((
      select jsonb_agg(jsonb_build_object('for', y.purpose, 'amount_paise', y.amount_paise,
               'status', y.status, 'receipt_number', y.invoice_number, 'at', y.created_at,
               'refunds', (
                 select coalesce(jsonb_agg(jsonb_build_object('amount_paise', f.amount_paise,
                          'reason', f.reason, 'status', f.status, 'at', f.created_at)
                          order by f.created_at), '[]'::jsonb)
                 from public.refunds f where f.payment_id = y.id)) order by y.created_at)
      from public.payments y where y.user_id = p_user_id), '[]'::jsonb),
    'messages_to_support', coalesce((
      select jsonb_agg(jsonb_build_object('reference', q.reference, 'topic', q.topic,
               'message', q.message, 'sent_at', q.created_at, 'status', q.status,
               'replies', (
                 select coalesce(jsonb_agg(jsonb_build_object('text', a.text,
                          'at', a.created_at) order by a.created_at), '[]'::jsonb)
                 from public.support_replies a where a.request_id = q.id))
               order by q.created_at)
      from public.support_requests q where q.user_id = p_user_id), '[]'::jsonb),
    'data_requests', coalesce((
      select jsonb_agg(jsonb_build_object('kind', x.kind, 'status', x.status,
               'requested_at', x.requested_at) order by x.requested_at)
      from public.data_requests x where x.user_id = p_user_id), '[]'::jsonb));
  return v_out;
end $$;
grant execute on function public.export_data(uuid) to service_role;

---------------------------------------------------------------------------
-- Deleting and bringing back
---------------------------------------------------------------------------
create function public.is_staff_account(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.staff_roles r
                 where r.user_id = p_user_id and r.revoked_at is null);
$$;

-- What both ways in share: the account closes now and is erased at p_erase_after.
create function public.schedule_erasure(p_user_id uuid, p_erase_after timestamptz) returns void
language plpgsql security definer set search_path = '' as $$
declare v_state public.onboarding_state;
begin
  select p.onboarding_state into v_state from public.profiles p
  where p.id = p_user_id for update;
  if v_state in ('banned', 'deleted') then
    -- Already closed; a ban stays a ban.
    update public.profiles p set erase_after = p_erase_after where p.id = p_user_id;
    return;
  end if;
  update public.profiles p set onboarding_state = 'deleted', deleted_from_state = v_state,
    deleted_at = now(), erase_after = p_erase_after
  where p.id = p_user_id;
  perform public.close_member(p_user_id, 'delete');
end $$;

create function public.delete_account(p_user_id uuid, p_even_with_date boolean default false)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_row public.profiles;
  v_after timestamptz;
begin
  select * into v_row from public.profiles p where p.id = p_user_id for update;
  if v_row.id is null then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'This account has no member profile to delete.';
  elsif v_row.onboarding_state = 'banned' then
    raise exception using errcode = 'P0001', message = 'account_closed',
      detail = 'This account is closed. Write to us to have it erased.';
  elsif v_row.onboarding_state = 'deleted' then
    -- Safe to repeat.
    return jsonb_build_object('hard_delete_on',
      (coalesce(v_row.erase_after, now()) at time zone 'Asia/Kolkata')::date);
  elsif public.is_staff_account(p_user_id) then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'This account also has a staff role. Ask an owner to remove it first.';
  elsif not coalesce(p_even_with_date, false) and exists (
      select 1 from public.introductions i
      join public.dates d on d.intro_id = i.id and d.status = 'booked'
      join public.venue_slots s on s.id = d.slot_id and s.starts_at > now()
      where p_user_id in (i.a_id, i.b_id)) then
    raise exception using errcode = 'P0001', message = 'active_date_soon',
      detail = 'You have a date booked. Deleting your account cancels it.';
  end if;

  v_after := now() + make_interval(days => (public.cfg('hard_delete_after_days') #>> '{}')::int);
  perform public.schedule_erasure(p_user_id, v_after);
  perform public.audit('member', 'account_deleted', 'profile', p_user_id::text, '{}'::jsonb);
  return jsonb_build_object('hard_delete_on', (v_after at time zone 'Asia/Kolkata')::date);
end $$;
grant execute on function public.delete_account(uuid, boolean) to service_role;

create function public.restore_my_account() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_row public.profiles;
  v_state public.onboarding_state;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_signed_in', detail = 'Sign in again.';
  end if;
  select * into v_row from public.profiles p where p.id = v_uid for update;
  if v_row.id is null or v_row.onboarding_state <> 'deleted' then
    raise exception using errcode = 'P0001', message = 'not_deleted',
      detail = 'This account isn''t set to be deleted.';
  elsif v_row.erasing_at is not null then
    raise exception using errcode = 'P0001', message = 'too_late',
      detail = 'This account is already being erased.';
  end if;
  v_state := coalesce(v_row.deleted_from_state, 'phone_verified');
  -- Introductions, dates and chats that were closed stay closed.
  update public.profiles p set onboarding_state = v_state, deleted_at = null,
    deleted_from_state = null, erase_after = null, inactive_notice = 0,
    inactive_notice_at = null, last_active_at = now()
  where p.id = v_uid;
  perform public.audit('member', 'account_restored', 'profile', v_uid::text, '{}'::jsonb);
  return jsonb_build_object('state', v_state);
end $$;
grant execute on function public.restore_my_account() to authenticated;

-- 0016's router, with the way back for a deleted account.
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
            then jsonb_build_object('hard_delete_on',
                   (v_erase at time zone 'Asia/Kolkata')::date)
            else '{}'::jsonb end;
end $$;

---------------------------------------------------------------------------
-- Erasing
---------------------------------------------------------------------------
create function public.phone_key(p_phone text) returns text
language sql stable security definer set search_path = '' as $$
  select encode(extensions.hmac(p_phone, s.value, 'sha256'), 'hex')
  from public.server_secrets s where s.name = 'phone_key';
$$;

-- Somebody joining again with a number that was blocked stays blocked.
create function public.restore_erased_blocks() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.phone_e164 is not null then
    insert into public.blocks (blocker_id, blocked_id)
    select b.blocker_id, new.user_id from public.erased_blocks b
    where b.phone_key = public.phone_key(new.phone_e164) and b.expires_at > now()
      and b.blocker_id <> new.user_id
    on conflict do nothing;
  end if;
  return null;
end $$;
create trigger private_details_blocks after insert on public.private_details
  for each row execute function public.restore_erased_blocks();

-- An open safety case keeps the account until staff have dealt with it.
create function public.erasure_is_held(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.reports r
                 where r.reported_id = p_user_id and r.priority in ('p0', 'p1')
                   and r.status in ('open', 'in_review'))
      or exists (select 1 from public.date_checkins c
                 join public.dates d on d.id = c.date_id
                 join public.introductions i on i.id = d.intro_id
                 where p_user_id in (i.a_id, i.b_id)
                   and c.escalated_at is not null and c.resolved_at is null);
$$;

-- Work for hard-delete. A claim lapses after an hour, so a failed night is
-- tried again.
create function public.claim_erasures(p_limit int default 20) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_claimed jsonb;
begin
  if exists (select 1 from public.profiles p
             where p.erase_after <= now() and public.erasure_is_held(p.id)) then
    perform public.raise_alert('erasure_held', 'warn', 'erasure_held',
      'An account due for erasure has an open safety case. Close the case.', null);
  else
    perform public.resolve_alert('erasure_held');
  end if;
  with due as (
    select p.id from public.profiles p
    where p.erase_after <= now() and p.onboarding_state in ('deleted', 'banned')
      and (p.erasing_at is null or p.erasing_at < now() - interval '1 hour')
      and not public.erasure_is_held(p.id) and not public.is_staff_account(p.id)
    order by p.erasing_at nulls first, p.erase_after
    limit least(greatest(coalesce(p_limit, 20), 1), 100)
    for update skip locked
  ), claimed as (
    update public.profiles p set erasing_at = now()
    from due where p.id = due.id
    returning p.id
  )
  select jsonb_agg(c.id) into v_claimed from claimed c;
  return coalesce(v_claimed, '[]'::jsonb);
end $$;
grant execute on function public.claim_erasures(int) to service_role;

-- Everything in the database, in one transaction; hard-delete removes the files
-- first. Payments, refunds, the partner ledger, reports and the audit log stay,
-- without the person.
create function public.erase_member(p_user_id uuid) returns boolean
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

  -- Other people's copies of notices that name this member.
  delete from public.notifications n
  where n.payload ->> 'intro_id' = any (v_intros)
     or n.payload ->> 'date_id' = any (v_dates)
     or n.payload ->> 'conversation_id' = any (v_chats);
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
grant execute on function public.erase_member(uuid) to service_role;

---------------------------------------------------------------------------
-- A year of silence
---------------------------------------------------------------------------
-- Told 7 days before and again 48 hours before; then the account closes and the
-- next nightly run erases it. Signing in at any point starts the year again.
create function public.inactivity_clock(p_now timestamptz default now()) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_after interval := make_interval(
    months => (public.cfg('inactivity_erase_months') #>> '{}')::int);
  v_row record;
  v_first int := 0;
  v_second int := 0;
  v_closed int := 0;
begin
  update public.profiles p set inactive_notice = 0, inactive_notice_at = null
  where p.inactive_notice > 0 and p.last_active_at >= p.inactive_notice_at;

  for v_row in
    select p.id, p.inactive_notice, p.inactive_notice_at, p.last_active_at from public.profiles p
    where p.onboarding_state not in ('banned', 'deleted')
      and p.last_active_at + v_after <= p_now + interval '7 days'
    order by p.last_active_at
    limit 500
    for update skip locked
  loop
    continue when public.is_staff_account(v_row.id);
    if v_row.inactive_notice = 0 then
      update public.profiles p set inactive_notice = 1, inactive_notice_at = p_now
      where p.id = v_row.id;
      v_first := v_first + 1;
    elsif v_row.inactive_notice = 1
        and greatest(v_row.last_active_at + v_after,
                     v_row.inactive_notice_at + interval '7 days') <= p_now + interval '48 hours'
    then
      update public.profiles p set inactive_notice = 2, inactive_notice_at = p_now
      where p.id = v_row.id;
      v_second := v_second + 1;
    elsif v_row.inactive_notice = 2 and v_row.last_active_at + v_after <= p_now
        and v_row.inactive_notice_at <= p_now - interval '48 hours' then
      perform public.schedule_erasure(v_row.id, p_now);
      perform public.audit('system', 'account_erased_for_inactivity', 'profile',
        v_row.id::text, '{}'::jsonb);
      v_closed := v_closed + 1;
      continue;
    else
      continue;
    end if;
    perform public.enqueue_notification(v_row.id, 'account_erase_notice',
      jsonb_build_object('dedupe', 'push:' || v_row.last_active_at || ':'
        || (v_row.inactive_notice + 1)), 'push', p_now);
    perform public.enqueue_notification(v_row.id, 'account_erase_notice',
      jsonb_build_object('dedupe', 'sms:' || v_row.last_active_at || ':'
        || (v_row.inactive_notice + 1)), 'sms', p_now);
  end loop;
  return jsonb_build_object('first_notice', v_first, 'second_notice', v_second,
    'closed', v_closed);
end $$;

---------------------------------------------------------------------------
-- Support
---------------------------------------------------------------------------
-- Also for a banned account: this is how it appeals.
create function public.contact_support(topic text, message text) returns jsonb
language plpgsql security definer set search_path = '' as $$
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
  v_text := 'We have your message, reference ' || v_reference || '. We will answer here'
    || ' or by email.';
  -- At once: they are holding the phone.
  perform public.enqueue_notification(v_uid, 'staff_message',
    jsonb_build_object('text', v_text, 'reference', v_reference, 'dedupe', v_id::text),
    'push', now(), true);
  select d.email::text into v_email from public.private_details d where d.user_id = v_uid;
  if v_email is not null then
    perform public.enqueue_notification(v_uid, 'staff_message',
      jsonb_build_object('text', v_text, 'dedupe', 'email:' || v_id), 'email');
  end if;
  return jsonb_build_object('reference', v_reference);
end $$;
grant execute on function public.contact_support(text, text) to authenticated;

create function public.admin_support_queue() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'support']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(item order by respond_by nulls last, created_at)
    from (
      select q.respond_by, q.created_at, jsonb_build_object(
        'request_id', q.id, 'reference', q.reference, 'topic', q.topic,
        'message', q.message, 'status', q.status, 'created_at', q.created_at,
        'respond_by', q.respond_by, 'overdue', coalesce(q.respond_by < now(), false),
        'member', (
          select jsonb_build_object('id', p.id, 'first_name', p.first_name,
                   'state', p.onboarding_state, 'phone_e164', d.phone_e164, 'email', d.email)
          from public.profiles p
          left join public.private_details d on d.user_id = p.id
          where p.id = q.user_id),
        'replies', (
          select coalesce(jsonb_agg(jsonb_build_object('text', a.text, 'at', a.created_at,
                   'by', a.staff_id) order by a.created_at), '[]'::jsonb)
          from public.support_replies a where a.request_id = q.id)) as item
      from public.support_requests q
      where q.status = 'open'
      order by q.respond_by nulls last, q.created_at
      limit 200
    ) x), '[]'::jsonb);
end $$;
grant execute on function public.admin_support_queue() to authenticated;

create function public.admin_support_reply(request_id uuid, text text, close boolean default false)
returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'support']::public.staff_role[]);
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
  if v_row.id is null or v_row.status <> 'open' then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'That message is already closed.';
  end if;
  insert into public.support_replies (request_id, staff_id, text)
  values (v_row.id, v_staff, v_text) returning id into v_reply;
  update public.support_requests q set replied_at = now(), respond_by = null,
    status = case when v_close then 'closed' else q.status end,
    closed_at = case when v_close then now() end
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
  perform public.resolve_alert('support:' || v_row.id);
  perform public.audit('staff', 'support_replied', 'support_request', v_row.id::text,
    jsonb_build_object('closed', v_close));
end $$;
grant execute on function public.admin_support_reply(uuid, text, boolean) to authenticated;

create function public.admin_data_requests() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'support']::public.staff_role[]);
  return jsonb_build_object(
    'exports', coalesce((
      select jsonb_agg(item order by requested_at desc) from (
        select d.requested_at, jsonb_build_object('request_id', d.id, 'user_id', d.user_id,
          'first_name', p.first_name, 'status', d.status, 'requested_at', d.requested_at,
          'completed_at', d.completed_at, 'error', d.error) as item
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
grant execute on function public.admin_data_requests() to authenticated;

-- For a person who asked through support and cannot use the button, a banned
-- account above all. A ban's block on the number stays.
create function public.admin_erase_member(user_id uuid, reason text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_reason text := btrim(coalesce(admin_erase_member.reason, ''), E' \t\r\n');
  v_uid uuid := admin_erase_member.user_id;
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  if char_length(v_reason) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 500 characters.';
  elsif not exists (select 1 from public.profiles p where p.id = v_uid) then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  elsif public.is_staff_account(v_uid) then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Remove the staff role first.';
  end if;
  perform public.schedule_erasure(v_uid, now());
  perform public.audit('staff', 'member_erasure_ordered', 'profile', v_uid::text,
    jsonb_build_object('reason', v_reason));
  return jsonb_build_object('hard_delete_on', (now() at time zone 'Asia/Kolkata')::date);
end $$;
grant execute on function public.admin_erase_member(uuid, text) to authenticated;

-- 0025's staff home, with the support inbox counted among the data requests.
create or replace function public.admin_home() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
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
  end if;

  return jsonb_build_object(
    'queues', v_queues,
    'alerts', coalesce((
      select jsonb_agg(jsonb_build_object('id', a.id, 'kind', a.kind, 'severity', a.severity,
               'text', a.text, 'at', a.created_at) order by a.severity, a.created_at)
      from public.ops_alerts a where a.resolved_at is null and a.acked_at is null),
      '[]'::jsonb));
end $$;

---------------------------------------------------------------------------
-- Schedules
---------------------------------------------------------------------------
select cron.schedule('inactivity-clock', '13 4 * * *', 'select public.inactivity_clock()');
select cron.schedule('export-build', '* * * * *', $$
  select public.invoke_edge_function('export-build')
  where exists (select 1 from public.data_requests d
                where d.kind = 'export' and d.status in ('pending', 'processing'))
$$);
-- 02:13 in India.
select cron.schedule('hard-delete', '43 20 * * *', $$
  select public.invoke_edge_function('hard-delete')
$$);
