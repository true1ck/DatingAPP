-- WP2, notifications: templates, the outbox push-send and email-send work from,
-- the in-app list, opt-outs, and scheduled calls that no longer put the cron
-- secret into the database's request queue.

---------------------------------------------------------------------------
-- Templates. {name} and friends are filled from the payload when the row is
-- made. An 'sms' row is the text to register with the SMS provider; set its
-- dlt_template_id once DLT has approved it.
---------------------------------------------------------------------------
create table public.notification_templates (
  kind text not null check (kind ~ '^[a-z_]{1,40}$'),
  channel public.notif_channel not null default 'push',
  title text not null,
  body text not null,
  route text,
  category text not null default 'general'
    check (category in ('general', 'reminders', 'events', 'safety')),
  critical boolean not null default false,
  dlt_template_id text,
  primary key (kind, channel)
);
alter table public.notification_templates enable row level security;  -- functions only

insert into public.notification_templates (kind, title, body, route, category, critical) values
  ('verified', 'You''re verified', 'Your ID check passed. Finish your profile next.',
   '/onboarding/basics', 'general', false),
  ('verification_failed', 'We couldn''t verify you', 'Open Mila to try again.',
   '/onboarding/verify', 'general', false),
  ('profile_approved', 'Your profile is approved', 'You''re in. Open Mila to see what''s next.',
   '/intros', 'general', true),
  ('profile_changes', 'One thing to change', 'A reviewer left a note on your profile.',
   '/onboarding/review', 'general', false),
  ('photo_rejected', 'A photo needs changing', 'Open your profile to see which one and why.',
   '/you/edit', 'general', false),
  ('prompt_rejected', 'An answer needs changing', 'Open your profile to see which one and why.',
   '/you/edit', 'general', false),
  ('waitlist_admitted', 'Your turn', 'There''s a place for you now. Verify to join.',
   '/onboarding/verify', 'general', true),
  ('weekly_drop', 'You have a new introduction', 'Take your time: it stays open for 48 hours.',
   '/intros', 'general', false),
  ('event_match', 'An introduction from your event', 'It stays open for 48 hours.',
   '/intros', 'general', false),
  ('no_strong_match', 'No introduction this week',
   'We''d rather skip a week than send a weak match. We''ll look again next week.',
   '/intros', 'general', false),
  ('musts_too_narrow', 'Your must-haves are very narrow',
   'Loosening one would give us more people to consider.', '/you/preferences', 'general', false),
  -- Never says whether the other person has answered.
  ('intro_reminder', 'Your introduction to {name} is closing',
   'Answer before {time} if you''d like to meet.', '/intros/{intro_id}', 'reminders', false),
  ('intro_mutual', '{name} said yes too', 'Pick a café and a time for your date.',
   '/dates/book/{intro_id}', 'general', false),
  ('slot_held', '{name} picked a time', 'Confirm it before the hold runs out.',
   '/dates/book/{intro_id}', 'general', false),
  ('slot_released', 'That time was released', 'Pick another to keep your date.',
   '/dates/book/{intro_id}', 'general', false),
  ('booking_lapsed', 'That hold ran out', 'Open Mila to see new times.',
   '/dates/book/{intro_id}', 'general', false),
  ('slots_ready', 'Times are ready', 'Pick when you''d like to meet {name}.',
   '/dates/book/{intro_id}', 'general', false),
  ('date_booked', 'Your date is booked', 'Open Mila for the time and place.',
   '/dates/{date_id}', 'general', false),
  ('date_changed', 'Your date changed', 'Open Mila to see the new details.',
   '/dates/{date_id}', 'general', true),
  ('date_cancelled', 'Your date was cancelled', 'Open Mila to see what happens next.',
   '/dates/{date_id}', 'general', true),
  ('payment_refunded', 'Your refund has started', 'Open Mila for the details.',
   '/dates/{date_id}', 'general', false),
  ('date_reminder', 'Your date is coming up', 'Check the time and place before you go.',
   '/dates/{date_id}', 'reminders', false),
  ('checkin_due', 'Are you okay?', 'Check in so we know your date is going well.',
   '/dates/{date_id}/today', 'safety', false),
  ('checkin_followup', 'Please check in', 'We haven''t heard from you. Open Mila now.',
   '/dates/{date_id}/today', 'safety', true),
  ('feedback_due', 'How did it go?', 'A minute of feedback helps your next introduction.',
   '/dates/{date_id}/feedback', 'reminders', false),
  ('new_message', 'New message from {name}', 'Open the chat to read it.',
   '/dates/{date_id}/chat', 'general', false),
  ('event_reminder', '{title} is coming up', 'Check the time and place before you go.',
   '/events/{event_id}', 'events', false),
  ('event_spot', 'You have a spot', 'A place opened up for {title}.',
   '/events/{event_id}', 'events', false),
  ('event_cancelled', '{title} was cancelled', 'Open Mila for other events.',
   '/events/{event_id}', 'events', false),
  ('picks_open', 'Who would you like to meet?', 'Picks are open for {title}.',
   '/events/{event_id}/picks', 'events', false),
  ('paused_for_inactivity', 'Introductions are paused',
   'Two weeks went unanswered. Resume whenever you''re ready.', '/you', 'general', false),
  ('report_update', 'An update on your report', 'Open Mila to read it.',
   '/you/updates', 'general', false),
  ('staff_message', 'A message from the Mila team', 'Open Mila to read it.',
   '/you/updates', 'general', false),
  ('account_erase_notice', 'Your account will be erased soon',
   'Sign in before then if you want to keep it.', '/you/updates', 'general', true),
  ('export_ready', 'Your data is ready', 'Open Mila to download it.',
   '/you/privacy', 'general', false);

-- Text messages for what must not be missed. Register these with DLT, then set
-- each dlt_template_id to the SMS provider's template id.
insert into public.notification_templates (kind, channel, title, body, category, critical) values
  ('profile_approved', 'sms', 'Mila', 'Mila: your profile is approved. Open the app.',
   'general', true),
  ('waitlist_admitted', 'sms', 'Mila', 'Mila: your turn has come. Open the app to join.',
   'general', true),
  ('checkin_due', 'sms', 'Mila', 'Mila: are you okay? Open the app to check in.',
   'safety', false),
  ('checkin_followup', 'sms', 'Mila', 'Mila: please check in. Open the app now.',
   'safety', true),
  ('date_changed', 'sms', 'Mila', 'Mila: your date changed. Open the app for details.',
   'general', true),
  ('date_cancelled', 'sms', 'Mila', 'Mila: your date was cancelled. Open the app.',
   'general', true),
  ('account_erase_notice', 'sms', 'Mila',
   'Mila: your account will be erased soon. Sign in to keep it.', 'general', true);

---------------------------------------------------------------------------
-- Opt-outs. Safety check-ins have none.
---------------------------------------------------------------------------
create table public.notification_settings (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  reminders boolean not null default true,
  events boolean not null default true
);
alter table public.notification_settings enable row level security;
create policy notification_settings_own_read on public.notification_settings
  for select to authenticated using (user_id = (select auth.uid()));
create policy notification_settings_own_update on public.notification_settings
  for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
grant select on public.notification_settings to authenticated;
grant update (reminders, events) on public.notification_settings to authenticated;

create function public.create_notification_settings() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.notification_settings (user_id) values (new.id) on conflict do nothing;
  return new;
end $$;
create trigger profiles_notification_settings after insert on public.profiles
  for each row execute function public.create_notification_settings();
insert into public.notification_settings (user_id) select id from public.profiles
on conflict do nothing;

---------------------------------------------------------------------------
-- The outbox
---------------------------------------------------------------------------
alter table public.notifications
  add column title text,
  add column body text,
  add column route text,
  add column critical boolean not null default false,
  add column dedupe_key text unique,
  add column claimed_at timestamptz,
  add column attempts int not null default 0,
  add column next_attempt_at timestamptz,
  add column fallback_sent_at timestamptz;

drop index public.notifications_due_idx;
create index notifications_due_idx on public.notifications (critical desc, scheduled_for)
  where sent_at is null and channel in ('push', 'sms');
create index notifications_email_due_idx on public.notifications (scheduled_for)
  where sent_at is null and channel = 'email';

-- Members read and mark their list through functions only.
drop policy notifications_own_read on public.notifications;
drop policy notifications_own_update on public.notifications;
revoke select on public.notifications from authenticated;
revoke update (read_at) on public.notifications from authenticated;

---------------------------------------------------------------------------
-- Making a notification
---------------------------------------------------------------------------
-- Fills {key} from the data; a placeholder with no value disappears.
create function public.render_text(p_text text, p_data jsonb) returns text
language plpgsql immutable set search_path = '' as $$
declare
  v_out text := p_text;
  v_row record;
begin
  for v_row in select d.key, d.value from jsonb_each_text(coalesce(p_data, '{}'::jsonb)) as d
  loop
    v_out := replace(v_out, '{' || v_row.key || '}', coalesce(v_row.value, ''));
  end loop;
  return btrim(regexp_replace(regexp_replace(v_out, '\{[a-z_]+\}', '', 'g'), ' {2,}', ' ', 'g'));
end $$;

-- Quiet hours are 22:00 to 08:00 IST; anything scheduled inside them moves to
-- 08:00. Safety messages, p_urgent ones and the in-app list are exempt. A
-- member who turned a category off still finds it in the list. Put a "dedupe"
-- value in the payload to make a repeat call return the first row.
create or replace function public.enqueue_notification(
  p_user_id uuid, p_kind text, p_payload jsonb default '{}',
  p_channel public.notif_channel default 'push',
  p_scheduled_for timestamptz default now(), p_urgent boolean default false
) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_payload jsonb := coalesce(p_payload, '{}'::jsonb);
  v_template public.notification_templates;
  v_channel public.notif_channel := p_channel;
  v_local timestamp := p_scheduled_for at time zone 'Asia/Kolkata';
  v_when timestamptz := p_scheduled_for;
  v_category text;
  v_route text;
  v_dedupe text;
  v_id uuid;
begin
  select * into v_template from public.notification_templates t
  where t.kind = p_kind
    and t.channel = case when p_channel in ('sms', 'email') then p_channel else 'push' end;
  if not found then
    select * into v_template from public.notification_templates t
    where t.kind = p_kind and t.channel = 'push';
  end if;
  v_category := coalesce(v_template.category, 'general');

  if v_channel = 'push' and exists (
      select 1 from public.notification_settings s
      where s.user_id = p_user_id
        and ((v_category = 'reminders' and not s.reminders)
          or (v_category = 'events' and not s.events))) then
    v_channel := 'in_app';
  end if;

  if not p_urgent and v_channel <> 'in_app' and v_category <> 'safety' then
    if v_local::time >= time '22:00' then
      v_when := (v_local::date + 1 + time '08:00') at time zone 'Asia/Kolkata';
    elsif v_local::time < time '08:00' then
      v_when := (v_local::date + time '08:00') at time zone 'Asia/Kolkata';
    end if;
  end if;

  -- A route with a gap in it would open nothing, so it becomes the list.
  v_route := coalesce(v_template.route, '/you/updates');
  if exists (select 1 from regexp_matches(v_route, '\{([a-z_]+)\}', 'g') as m
             where coalesce(v_payload ->> m[1], '') = '') then
    v_route := '/you/updates';
  end if;
  v_dedupe := p_user_id::text || ':' || p_kind || ':' || (v_payload ->> 'dedupe');

  insert into public.notifications
    (user_id, kind, channel, payload, scheduled_for, title, body, route, critical, dedupe_key)
  values (p_user_id, p_kind, v_channel, v_payload, v_when,
    public.render_text(coalesce(v_template.title, 'Mila'), v_payload),
    public.render_text(coalesce(v_template.body, 'You have an update.'), v_payload),
    public.render_text(v_route, v_payload),
    coalesce(v_template.critical, false) or coalesce(v_payload ->> 'critical', '') = 'true',
    v_dedupe)
  on conflict (dedupe_key) do nothing
  returning id into v_id;
  if v_id is null then
    select n.id into v_id from public.notifications n where n.dedupe_key = v_dedupe;
  end if;
  return v_id;
end $$;

-- One row with the channel push now; it falls back to SMS like other critical ones.
create or replace function public.notify_admitted(p_phone text, p_joined_at timestamptz)
returns void
language sql security definer set search_path = '' as $$
  -- Someone admitted the moment they joined is looking at the screen already.
  select public.enqueue_notification(d.user_id, 'waitlist_admitted', '{}'::jsonb, 'push')
  from public.private_details d
  where d.phone_e164 = p_phone and p_joined_at < now() - interval '1 minute';
$$;

-- Rows made before there were templates.
update public.notifications n set
  title = public.render_text(t.title, n.payload),
  body = public.render_text(t.body, n.payload),
  route = case when t.route !~ '\{' then t.route else '/you/updates' end
from public.notification_templates t
where t.kind = n.kind and t.channel = 'push' and n.title is null;
update public.notifications set title = 'Mila', body = 'You have an update.',
  route = '/you/updates'
where title is null;

---------------------------------------------------------------------------
-- The member's list
---------------------------------------------------------------------------
create function public.get_notifications(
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
  select n.scheduled_for into v_floor from public.notifications n
  where n.user_id = v_uid and n.channel in ('push', 'in_app') and n.kind <> 'new_message'
    and n.scheduled_for <= now()
    and (get_notifications.before is null or n.scheduled_for < get_notifications.before)
  order by n.scheduled_for desc offset v_size - 1 limit 1;

  return coalesce((
    select jsonb_agg(jsonb_build_object('id', n.id, 'kind', n.kind, 'title', n.title,
      'body', n.body, 'route', n.route, 'at', n.scheduled_for, 'read', n.read_at is not null)
      order by n.scheduled_for desc, n.id)
    from public.notifications n
    where n.user_id = v_uid and n.channel in ('push', 'in_app') and n.kind <> 'new_message'
      and n.scheduled_for <= now()
      and (get_notifications.before is null or n.scheduled_for < get_notifications.before)
      and (v_floor is null or n.scheduled_for >= v_floor)), '[]'::jsonb);
end $$;
grant execute on function public.get_notifications(timestamptz, int) to authenticated;

create function public.mark_notifications_read(ids uuid[] default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := public.require_member();
begin
  update public.notifications n set read_at = now()
  where n.user_id = v_uid and n.read_at is null and n.scheduled_for <= now()
    and (mark_notifications_read.ids is null or n.id = any (mark_notifications_read.ids));
  return jsonb_build_object('unread', (
    select count(*)::int from public.notifications n
    where n.user_id = v_uid and n.read_at is null and n.channel in ('push', 'in_app')
      and n.kind <> 'new_message' and n.scheduled_for <= now()));
end $$;
grant execute on function public.mark_notifications_read(uuid[]) to authenticated;

create function public.unregister_device(fcm_token text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := public.require_member();
begin
  delete from public.devices d
  where d.user_id = v_uid and d.fcm_token = unregister_device.fcm_token;
end $$;
grant execute on function public.unregister_device(text) to authenticated;

---------------------------------------------------------------------------
-- Sending (service role only)
---------------------------------------------------------------------------
-- Hands due push and SMS rows to push-send. A claim is a three-minute lease,
-- so a second sender skips them and a sender that dies doesn't lose them.
create function public.claim_push(p_limit int default 200) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_claimed jsonb;
begin
  -- News that is days old is not worth a buzz; it stays in the list.
  update public.notifications n set sent_at = now(), error = 'stale'
  where n.channel in ('push', 'sms') and n.sent_at is null
    and n.scheduled_for < now() - case when n.critical then interval '72 hours'
                                       else interval '24 hours' end;

  with due as (
    select n.id from public.notifications n
    where n.channel in ('push', 'sms') and n.sent_at is null and n.scheduled_for <= now()
      and (n.next_attempt_at is null or n.next_attempt_at <= now())
      and (n.claimed_at is null or n.claimed_at < now() - interval '3 minutes')
    order by n.critical desc, n.scheduled_for
    limit least(greatest(coalesce(p_limit, 200), 1), 500)
    for update skip locked
  ), claimed as (
    update public.notifications n set claimed_at = now(), attempts = n.attempts + 1
    from due where n.id = due.id
    returning n.*
  )
  select jsonb_agg(jsonb_build_object(
    'id', c.id, 'user_id', c.user_id, 'kind', c.kind, 'channel', c.channel,
    'title', c.title, 'body', c.body, 'route', c.route, 'critical', c.critical,
    -- Messages about one chat or one check-in replace each other on the phone.
    'collapse', case
      when c.kind = 'new_message' then 'chat:' || (c.payload ->> 'conversation_id')
      when c.kind in ('checkin_due', 'checkin_followup')
        then 'checkin:' || (c.payload ->> 'date_id')
    end,
    'devices', coalesce((
      select jsonb_agg(jsonb_build_object('token', d.fcm_token, 'platform', d.platform))
      from public.devices d where d.user_id = c.user_id), '[]'::jsonb),
    'sms', case when c.critical or c.channel = 'sms' then jsonb_build_object(
      -- A test number can't receive one, so production doesn't try.
      'phone', (select pd.phone_e164 from public.private_details pd
                join public.profiles p on p.id = pd.user_id
                where pd.user_id = c.user_id
                  and not (p.is_test and public.is_production())),
      'template_id', t.dlt_template_id,
      'variables', coalesce((
        select jsonb_object_agg(m[1], coalesce(c.payload ->> m[1], ''))
        from regexp_matches(t.body, '\{([a-z_]+)\}', 'g') as m), '{}'::jsonb)) end)
    order by c.critical desc, c.scheduled_for, c.id)
  into v_claimed
  from claimed c
  left join public.notification_templates t on t.kind = c.kind and t.channel = 'sms';

  return coalesce(v_claimed, '[]'::jsonb);
end $$;
grant execute on function public.claim_push(int) to service_role;

-- [{"id", "result": "done"|"retry", "error"?, "fallback"?, "dead_tokens"?}]
-- A retry waits 1, 5, 15, then 60 minutes; the fifth failure is the last.
create function public.record_sends(p_results jsonb) returns void
language plpgsql security definer set search_path = '' as $$
begin
  update public.notifications n set
    sent_at = case when r.result = 'retry' and n.attempts < 5 then null else now() end,
    claimed_at = case when r.result = 'retry' and n.attempts < 5 then null else n.claimed_at end,
    next_attempt_at = case when r.result = 'retry' and n.attempts < 5 then now()
      + (array[1, 5, 15, 60])[least(greatest(n.attempts, 1), 4)] * interval '1 minute' end,
    error = r.error,
    fallback_sent_at = case when r.fallback then now() else n.fallback_sent_at end
  from jsonb_to_recordset(p_results)
    as r(id uuid, result text, error text, fallback boolean)
  where n.id = r.id and n.sent_at is null;

  delete from public.devices d
  where d.fcm_token in (
    select jsonb_array_elements_text(x -> 'dead_tokens')
    from jsonb_array_elements(p_results) as x
    where jsonb_typeof(x -> 'dead_tokens') = 'array');

  if exists (select 1 from jsonb_array_elements(p_results) as x
             where x ->> 'error' in ('sms_not_configured', 'sms_no_template')) then
    perform public.raise_alert('sms_fallback_off', 'warn', 'sms-fallback',
      'Messages that must not be missed cannot be sent by SMS: set up the SMS templates.');
  end if;
  if exists (select 1 from jsonb_array_elements(p_results) as x
             where x ->> 'error' = 'push_auth_failed') then
    perform public.raise_alert('push_auth_failed', 'warn', 'push-auth',
      'Push notifications are being refused: check FCM_SERVICE_ACCOUNT.');
  end if;
end $$;
grant execute on function public.record_sends(jsonb) to service_role;

-- Receipts and notices for email-send. Members sign in by phone, so the
-- address is the one they gave, if any.
create function public.claim_emails(p_limit int default 20) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_claimed jsonb;
begin
  with due as (
    select n.id from public.notifications n
    where n.channel = 'email' and n.sent_at is null and n.scheduled_for <= now()
      and (n.next_attempt_at is null or n.next_attempt_at <= now())
      and (n.claimed_at is null or n.claimed_at < now() - interval '3 minutes')
    order by n.scheduled_for
    limit least(greatest(coalesce(p_limit, 20), 1), 100)
    for update skip locked
  ), claimed as (
    update public.notifications n set claimed_at = now(), attempts = n.attempts + 1
    from due where n.id = due.id
    returning n.*
  )
  select jsonb_agg(jsonb_build_object(
    'id', c.id, 'kind', c.kind, 'subject', c.title, 'text', c.body,
    'email', coalesce(
      (select pd.email::text from public.private_details pd where pd.user_id = c.user_id),
      (select u.email::text from auth.users u where u.id = c.user_id)))
    order by c.scheduled_for, c.id)
  into v_claimed
  from claimed c;
  return coalesce(v_claimed, '[]'::jsonb);
end $$;
grant execute on function public.claim_emails(int) to service_role;

---------------------------------------------------------------------------
-- Scheduled calls
---------------------------------------------------------------------------
-- pg_net keeps a request in a table any database login can read, so the cron
-- secret no longer travels in it. Each call carries a signature over its time,
-- function and body instead, good for five minutes.
create or replace function public.invoke_edge_function(p_name text, p_body jsonb default '{}')
returns bigint
language plpgsql security definer set search_path = '' as $$
declare
  v_url text;
  v_secret text;
  v_at text := floor(extract(epoch from clock_timestamp()))::bigint::text;
begin
  select decrypted_secret into v_url from vault.decrypted_secrets where name = 'project_url';
  select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'cron_secret';
  if v_url is null or v_secret is null then
    return null;
  end if;
  return net.http_post(
    url := v_url || '/functions/v1/' || p_name,
    headers := jsonb_build_object('content-type', 'application/json', 'x-cron-signature',
      v_at || '.' || encode(extensions.hmac(
        convert_to(v_at || '.' || p_name || '.' || p_body::text, 'UTF8'),
        convert_to(v_secret, 'UTF8'), 'sha256'), 'hex')),
    body := p_body,
    timeout_milliseconds := 30000);
end $$;

-- One run of push-send takes at most 1,000 rows: the function runtime limits
-- the CPU one worker may use. Running every ten seconds, a drop of 10,000 is
-- out in under two minutes, and a single message within seconds.
select cron.schedule('notify', '10 seconds', $$
  select public.invoke_edge_function('push-send')
  where exists (select 1 from public.notifications
                where sent_at is null and channel in ('push', 'sms') and scheduled_for <= now()
                  and (next_attempt_at is null or next_attempt_at <= now())
                  and (claimed_at is null or claimed_at < now() - interval '3 minutes'))
$$);
select cron.schedule('notify-email', '* * * * *', $$
  select public.invoke_edge_function('email-send')
  where exists (select 1 from public.notifications
                where sent_at is null and channel = 'email' and scheduled_for <= now())
$$);

---------------------------------------------------------------------------
-- Ignoring, corrected (0017): a blocked pair, or one with a banned, deleted or
-- reported member, could not be answered either, so it counts against nobody.
---------------------------------------------------------------------------
create or replace function public.settle_run(p_run_id uuid) returns void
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
  if not coalesce((public.cfg('count_ignored_intros') #>> '{}')::boolean, false) then
    update public.match_runs set settled_at = now() where id = any (v_runs);
    return;
  end if;

  for v_member in
    select m.id,
      bool_or(exists (
        select 1 from public.intro_responses r
        where r.intro_id = i.id and r.user_id = m.id)) as answered,
      coalesce(bool_or((i.status = 'expired'
          or (i.status = 'closed' and i.closed_at >= i.sent_at + interval '24 hours'))
        and public.member_can_meet(i.a_id) and public.member_can_meet(i.b_id)
        and not public.pair_is_blocked(i.a_id, i.b_id)), false) as had_chance
    from public.introductions i,
         lateral (values (i.a_id), (i.b_id)) as m(id)
    where i.run_id = any (v_runs) and i.sent_at is not null
    group by m.id
  loop
    if v_member.answered then
      update public.profiles
      set reliability = least(1.0, reliability + 0.05), ignored_weeks = 0
      where id = v_member.id;
    elsif v_member.had_chance then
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
