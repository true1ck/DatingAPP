-- Safety, feedback, moderation, notifications, consent and data requests.

create table public.date_checkins (
  id uuid primary key default gen_random_uuid(),
  date_id uuid not null references public.dates(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  due_at timestamptz not null,
  answered_at timestamptz,
  answer text check (answer in ('all_good', 'need_help')),
  escalated_at timestamptz,
  unique (date_id, user_id)
);
alter table public.date_checkins enable row level security;
create policy date_checkins_own_read on public.date_checkins for select to authenticated
  using (user_id = (select auth.uid()));
create policy date_checkins_safety_read on public.date_checkins for select to authenticated
  using (public.is_staff(array['owner', 'safety']::public.staff_role[]));
grant select on public.date_checkins to authenticated;

create table public.share_links (
  token text primary key default public.random_token(18),
  date_id uuid not null references public.dates(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  expires_at timestamptz not null,
  revoked_at timestamptz,
  created_at timestamptz not null default now()
);
alter table public.share_links enable row level security;
-- Owner only. The other person on the date must never get this link: the page
-- shows the owner's check-in status.
create policy share_links_own_read on public.share_links for select to authenticated
  using (user_id = (select auth.uid()));
grant select on public.share_links to authenticated;

create table public.feedback (
  date_id uuid not null references public.dates(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  showed_up boolean not null,
  meet_again text check (meet_again in ('yes', 'not_sure', 'no')),
  matched_profile text check (matched_profile in ('yes', 'mostly', 'no')),
  felt_safe boolean,
  comment text check (char_length(comment) <= 500),
  created_at timestamptz not null default now(),
  primary key (date_id, user_id)
);
alter table public.feedback enable row level security;
create policy feedback_own_read on public.feedback for select to authenticated
  using (user_id = (select auth.uid()));
create policy feedback_safety_read on public.feedback for select to authenticated
  using (public.is_staff(array['owner', 'safety']::public.staff_role[]));
grant select on public.feedback to authenticated;

create table public.reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid references public.profiles(id) on delete set null,
  reported_id uuid references public.profiles(id) on delete set null,
  context_type text not null
    check (context_type in ('profile', 'intro', 'chat', 'date', 'event', 'feedback')),
  context_id uuid,
  category text not null check (category in (
    'fake', 'harassment', 'scam', 'safety', 'underage', 'inappropriate', 'no_show', 'other')),
  details text check (char_length(details) <= 1000),
  priority public.report_priority not null default 'p2',
  status public.report_status not null default 'open',
  assigned_to uuid references auth.users(id) on delete set null,
  resolution text,
  created_at timestamptz not null default now(),
  resolved_at timestamptz
);
create index reports_open_idx on public.reports (status, priority, created_at);
create index reports_reported_idx on public.reports (reported_id, status);
alter table public.reports enable row level security;
create policy reports_own_read on public.reports for select to authenticated
  using (reporter_id = (select auth.uid()));
create policy reports_safety_read on public.reports for select to authenticated
  using (public.is_staff(array['owner', 'safety']::public.staff_role[]));
grant select (id, reporter_id, reported_id, context_type, context_id, category, details, status,
  created_at) on public.reports to authenticated;

create table public.blocks (
  blocker_id uuid not null references public.profiles(id) on delete cascade,
  blocked_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);
create index blocks_blocked_idx on public.blocks (blocked_id);
alter table public.blocks enable row level security;
create policy blocks_own_read on public.blocks for select to authenticated
  using (blocker_id = (select auth.uid()));
grant select on public.blocks to authenticated;

create table public.moderation_queue (
  id uuid primary key default gen_random_uuid(),
  item_type text not null
    check (item_type in ('profile', 'photo', 'prompt', 'note', 'message', 'event')),
  item_id uuid not null,
  user_id uuid references public.profiles(id) on delete set null,
  reason text not null,
  auto_labels jsonb,
  status public.moderation_status not null default 'pending',
  decided_by uuid references auth.users(id) on delete set null,
  decided_at timestamptz,
  created_at timestamptz not null default now()
);
create index moderation_queue_pending_idx on public.moderation_queue (created_at)
  where status = 'pending';
alter table public.moderation_queue enable row level security;
create policy moderation_staff_read on public.moderation_queue for select to authenticated
  using (public.is_staff(array['owner', 'reviewer', 'safety']::public.staff_role[]));
grant select on public.moderation_queue to authenticated;

create table public.devices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  fcm_token text not null unique,
  platform text not null check (platform in ('ios', 'android')),
  app_version text,
  last_seen_at timestamptz not null default now()
);
create index devices_user_idx on public.devices (user_id);
alter table public.devices enable row level security;
create policy devices_own_read on public.devices for select to authenticated
  using (user_id = (select auth.uid()));
grant select on public.devices to authenticated;

create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null,
  channel public.notif_channel not null,
  payload jsonb not null,
  scheduled_for timestamptz not null default now(),
  sent_at timestamptz,
  read_at timestamptz,
  error text
);
create index notifications_due_idx on public.notifications (scheduled_for) where sent_at is null;
create index notifications_user_idx on public.notifications (user_id, scheduled_for desc);
alter table public.notifications enable row level security;
create policy notifications_own_read on public.notifications for select to authenticated
  using (user_id = (select auth.uid()));
create policy notifications_own_update on public.notifications for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
grant select on public.notifications to authenticated;
grant update (read_at) on public.notifications to authenticated;

-- Quiet hours are 22:00 to 08:00 IST; anything scheduled inside them moves to
-- 08:00. Pass p_urgent for date-day messages, which are exempt.
create function public.enqueue_notification(
  p_user_id uuid, p_kind text, p_payload jsonb default '{}',
  p_channel public.notif_channel default 'push',
  p_scheduled_for timestamptz default now(), p_urgent boolean default false
) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_local timestamp := p_scheduled_for at time zone 'Asia/Kolkata';
  v_when timestamptz := p_scheduled_for;
  v_id uuid;
begin
  if not p_urgent and p_channel <> 'in_app' then
    if v_local::time >= time '22:00' then
      v_when := (v_local::date + 1 + time '08:00') at time zone 'Asia/Kolkata';
    elsif v_local::time < time '08:00' then
      v_when := (v_local::date + time '08:00') at time zone 'Asia/Kolkata';
    end if;
  end if;
  insert into public.notifications (user_id, kind, channel, payload, scheduled_for)
  values (p_user_id, p_kind, p_channel, p_payload, v_when)
  returning id into v_id;
  return v_id;
end $$;

create table public.consents (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  purpose text not null check (purpose in ('core_service', 'analytics', 'marketing', 'research')),
  notice_version text not null,
  granted boolean not null,
  created_at timestamptz not null default now()
);
create index consents_user_idx on public.consents (user_id, purpose, created_at desc);
alter table public.consents enable row level security;
create policy consents_own_read on public.consents for select to authenticated
  using (user_id = (select auth.uid()));
grant select on public.consents to authenticated;

create table public.data_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references public.profiles(id) on delete set null,
  kind public.data_request_kind not null,
  status text not null default 'pending'
    check (status in ('pending', 'processing', 'done', 'failed')),
  file_path text,
  requested_at timestamptz not null default now(),
  completed_at timestamptz
);
alter table public.data_requests enable row level security;
create policy data_requests_own_read on public.data_requests for select to authenticated
  using (user_id = (select auth.uid()));
create policy data_requests_support_read on public.data_requests for select to authenticated
  using (public.is_staff(array['owner', 'support']::public.staff_role[]));
grant select on public.data_requests to authenticated;

-- HMAC of a phone number that may not sign up again yet (under-age refusals).
create table public.blocked_phones (
  phone_hash text primary key,
  reason text not null,
  expires_at timestamptz not null,
  created_at timestamptz not null default now()
);
alter table public.blocked_phones enable row level security;  -- server only
