-- The list in the app is not held by quiet hours. A push or a text still waits
-- for 08:00; the notice itself is there at once, stamped when it happened.
-- A notice meant for later (a reminder) still appears only when its time comes.
alter table public.notifications add column listed_at timestamptz;
create index notifications_list_idx on public.notifications
  (user_id, (coalesce(listed_at, scheduled_for)) desc);

-- As before (0018), also keeping when it belongs in the list.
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
    (user_id, kind, channel, payload, scheduled_for, listed_at, title, body, route, critical,
     dedupe_key)
  values (p_user_id, p_kind, v_channel, v_payload, v_when, p_scheduled_for,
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

-- As before (0022), by that time.
create or replace function public.get_notifications(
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
  select coalesce(n.listed_at, n.scheduled_for) into v_floor from public.notifications n
  where n.user_id = v_uid and n.channel in ('push', 'in_app') and n.kind <> 'new_message'
    and coalesce(n.listed_at, n.scheduled_for) <= now()
    and (get_notifications.before is null or coalesce(n.listed_at, n.scheduled_for) < get_notifications.before)
  order by coalesce(n.listed_at, n.scheduled_for) desc offset v_size - 1 limit 1;

  return coalesce((
    select jsonb_agg(jsonb_build_object('id', n.id, 'kind', n.kind, 'title', n.title,
      'body', case when n.kind in ('staff_message', 'report_update')
                   then coalesce(n.payload ->> 'text', n.body) else n.body end,
      'route', n.route, 'at', coalesce(n.listed_at, n.scheduled_for), 'read', n.read_at is not null)
      order by coalesce(n.listed_at, n.scheduled_for) desc, n.id)
    from public.notifications n
    where n.user_id = v_uid and n.channel in ('push', 'in_app') and n.kind <> 'new_message'
      and coalesce(n.listed_at, n.scheduled_for) <= now()
      and (get_notifications.before is null or coalesce(n.listed_at, n.scheduled_for) < get_notifications.before)
      and (v_floor is null or coalesce(n.listed_at, n.scheduled_for) >= v_floor)), '[]'::jsonb);
end $$;

-- As before (0018), by that time.
create or replace function public.mark_notifications_read(ids uuid[] default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := public.require_member();
begin
  update public.notifications n set read_at = now()
  where n.user_id = v_uid and n.read_at is null and coalesce(n.listed_at, n.scheduled_for) <= now()
    and (mark_notifications_read.ids is null or n.id = any (mark_notifications_read.ids));
  return jsonb_build_object('unread', (
    select count(*)::int from public.notifications n
    where n.user_id = v_uid and n.read_at is null and n.channel in ('push', 'in_app')
      and n.kind <> 'new_message' and coalesce(n.listed_at, n.scheduled_for) <= now()));
end $$;
