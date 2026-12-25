-- A breach of members' data: an owner tells everyone affected at once, in the
-- app and by push, by text, and by email where there is an address
-- (docs/runbooks/breach.md). It is sent whatever the hour and whatever a member
-- switched off. What was said, to how many and by whom is kept and audited.

create table public.breach_notices (
  id uuid primary key default gen_random_uuid(),
  subject text not null,
  message text not null,
  everyone boolean not null,
  -- The list it went to, only to tell a double press from a second batch.
  audience_key text not null,
  members int not null,
  texts int not null,
  emails int not null,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
alter table public.breach_notices enable row level security;  -- functions only

create index notifications_breach_idx on public.notifications ((payload ->> 'notice_id'))
  where kind = 'breach_notice';

-- The text to register with the SMS provider. It can't carry what was typed,
-- so it says where to read it. The app and the email carry the whole message.
insert into public.notification_templates (kind, channel, title, body, category) values
  ('breach_notice', 'sms', 'Mila',
   'Mila: a security incident may have affected your data. Read about it in the app under Updates, or write to the privacy contact on our website.',
   'general');

-- A line of a pasted list as it is stored: an account id, an email address or a
-- phone number, with or without +91.
create function public.breach_contact(p_given text) returns text
language sql immutable set search_path = '' as $$
  select case
    when v.given ~ '@' or v.given ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then v.given
    when v.digits ~ '^[0-9]{10}$' then '+91' || v.digits
    when v.digits ~ '^\+?91[0-9]{10}$' then '+' || ltrim(v.digits, '+')
    else v.digits
  end
  from (select lower(btrim(p_given, E' \t\r\n,;')) as given,
               regexp_replace(p_given, '[^0-9+]', '', 'g') as digits) v;
$$;

-- Who a list names. A null list is everybody: every account, closed, banned and
-- waiting to be erased included, as what they gave is still held. Test accounts
-- are nobody on a real server.
create function public.breach_audience(p_people text[])
returns table (user_id uuid, email text, has_device boolean, given text[])
language sql stable security definer set search_path = '' as $$
  -- Matched by equality alone, so that a long list stays quick.
  with listed as materialized (
    select public.breach_contact(x) as value, x as given
    from unnest(p_people) as x
    where btrim(x, E' \t\r\n,;') <> ''
  ), members as materialized (
    select d.user_id, d.phone_e164,
           nullif(lower(coalesce(d.email::text, u.email::text)), '') as email
    from public.private_details d
    join public.profiles p on p.id = d.user_id
    join auth.users u on u.id = d.user_id
    where d.phone_e164 is not null and not (p.is_test and public.is_production())
  ), matched as (
    select k.user_id, array_agg(distinct l.given) as given
    from (
      select m.user_id, m.user_id::text as value from members m
      union all select m.user_id, m.phone_e164 from members m
      union all select m.user_id, m.email from members m
    ) k
    join listed l on l.value = k.value
    group by k.user_id
  )
  select m.user_id, m.email,
         exists (select 1 from public.devices v where v.user_id = m.user_id),
         x.given
  from members m
  left join matched x on x.user_id = m.user_id
  where p_people is null or x.user_id is not null;
$$;

-- Where to ask, added under the message so that it is never forgotten.
create function public.breach_contact_line() returns text
language sql stable security definer set search_path = '' as $$
  select coalesce(E'\n\nQuestions: ' || coalesce(
    nullif(public.cfg('privacy_contact') ->> 'email', ''),
    nullif(public.cfg('support_email') #>> '{}', '')), '');
$$;

-- What a notice would reach, before anything is sent.
create function public.admin_breach_preview(people text[] default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_people text[] := admin_breach_preview.people;
  v_out jsonb;
  v_unmatched text[];
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  if cardinality(v_people) > 100000 then
    raise exception using errcode = 'P0001', message = 'too_many',
      detail = 'Send to at most 100,000 lines at a time.';
  end if;
  with audience as (select * from public.breach_audience(v_people))
  select jsonb_build_object('members', count(*), 'texts', count(*),
      'emails', count(a.email), 'devices', count(*) filter (where a.has_device))
  into v_out from audience a;

  select coalesce(array_agg(x.given), '{}') into v_unmatched
  from (
    select l.given from unnest(v_people) as l(given)
    where btrim(l.given, E' \t\r\n,;') <> ''
    except
    select unnest(a.given) from public.breach_audience(v_people) a
  ) x;

  return v_out || jsonb_build_object(
    'unmatched', to_jsonb(v_unmatched[1:20]),
    'unmatched_count', cardinality(v_unmatched),
    'contact_line', public.breach_contact_line(),
    'sms_template', coalesce((
      select t.dlt_template_id <> '' from public.notification_templates t
      where t.kind = 'breach_notice' and t.channel = 'sms'), false));
end $$;
grant execute on function public.admin_breach_preview(text[]) to authenticated;

create function public.admin_breach_send(
  subject text, message text, people text[] default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner']::public.staff_role[]);
  v_subject text := btrim(coalesce(admin_breach_send.subject, ''), E' \t\r\n');
  v_message text := btrim(replace(coalesce(admin_breach_send.message, ''), E'\r', ''), E' \t\n');
  v_people text[] := admin_breach_send.people;
  v_key text := case when v_people is null then 'everyone' else md5(array_to_string(v_people, ',')) end;
  v_id uuid := gen_random_uuid();
  v_now timestamptz := now();
  v_members int;
  v_emails int;
  v_body text;
begin
  if char_length(v_subject) not between 5 and 80 then
    raise exception using errcode = 'P0001', message = 'bad_subject',
      detail = 'Give a title of 5 to 80 characters.';
  elsif char_length(v_message) < 40 or char_length(v_message) > 1500
        or octet_length(v_message) > 2800 then
    -- A push takes about 4 KB in all.
    raise exception using errcode = 'P0001', message = 'bad_message',
      detail = 'Write 40 to 1,500 characters (fewer in scripts other than English).';
  elsif cardinality(v_people) > 100000 then
    raise exception using errcode = 'P0001', message = 'too_many',
      detail = 'Send to at most 100,000 lines at a time.';
  end if;
  -- One sender at a time, so that a double press finds the first.
  perform pg_advisory_xact_lock(hashtext('mila-breach-notice'));
  v_body := v_message || public.breach_contact_line();
  if exists (select 1 from public.breach_notices n
             where n.subject = v_subject and n.message = v_body and n.audience_key = v_key
               and n.created_at > v_now - interval '10 minutes') then
    raise exception using errcode = 'P0001', message = 'already_sent',
      detail = 'That notice has just been sent.';
  end if;

  select count(*), count(a.email) into v_members, v_emails
  from public.breach_audience(v_people) a;
  if v_members = 0 then
    raise exception using errcode = 'P0001', message = 'nobody',
      detail = 'Nobody on that list has an account here.';
  end if;
  insert into public.breach_notices
    (id, subject, message, everyone, audience_key, members, texts, emails, created_by, created_at)
  values (v_id, v_subject, v_body, v_people is null, v_key, v_members, v_members, v_emails,
    v_staff, v_now);

  -- Written here, not through enqueue_notification: no quiet hours and no
  -- opt-out applies, and the words are kept exactly as typed.
  insert into public.notifications (user_id, kind, channel, payload, scheduled_for, listed_at,
    title, body, route, dedupe_key)
  select a.user_id, 'breach_notice', c.channel,
    jsonb_build_object('notice_id', v_id),
    -- Email goes one at a time, 20 a minute: spread so receipts and café mail
    -- still get through.
    case when c.channel = 'email'
         then v_now + ((a.n - 1) / 15) * interval '1 minute' else v_now end,
    v_now,
    case when c.channel = 'sms' then t.title else v_subject end,
    case when c.channel = 'sms' then t.body else v_body end,
    '/you/updates',
    a.user_id::text || ':breach_notice:' || v_id::text || ':' || c.channel::text
  from (select x.user_id, x.email,
          row_number() over (partition by x.email is null order by x.user_id) as n
        from public.breach_audience(v_people) x) a
  cross join (values ('push'::public.notif_channel), ('sms'), ('email')) c(channel)
  join public.notification_templates t on t.kind = 'breach_notice' and t.channel = 'sms'
  where c.channel <> 'email' or a.email is not null;

  perform public.audit('staff', 'breach_notice_sent', 'breach_notice', v_id::text,
    jsonb_build_object('subject', v_subject, 'message', v_body, 'everyone', v_people is null,
      'members', v_members, 'texts', v_members, 'emails', v_emails));
  return jsonb_build_object('id', v_id, 'members', v_members, 'texts', v_members,
    'emails', v_emails);
end $$;
grant execute on function public.admin_breach_send(text, text, text[]) to authenticated;

-- Sends again the texts and emails that did not go: the vendor was down, or
-- wasn't set up yet. The app already has the message.
create function public.admin_breach_retry(notice_id uuid) returns int
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_id uuid := admin_breach_retry.notice_id;
  v_count int;
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  if not exists (select 1 from public.breach_notices b where b.id = v_id) then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such notice.';
  end if;
  with failed as (
    select x.id, x.channel, row_number() over (partition by x.channel order by x.id) as k
    from (
      select n.id, n.channel from public.notifications n
      where n.kind = 'breach_notice' and n.payload ->> 'notice_id' = v_id::text
        and n.channel in ('sms', 'email') and n.sent_at is not null and n.error is not null
        and n.error not in ('no_phone', 'no_email_address')
      for update
    ) x
  )
  update public.notifications n set sent_at = null, claimed_at = null, next_attempt_at = null,
    attempts = 0, error = null,
    scheduled_for = case when f.channel = 'email'
                         then now() + ((f.k - 1) / 15) * interval '1 minute' else now() end
  from failed f where f.id = n.id;
  get diagnostics v_count = row_count;
  if v_count > 0 then
    perform public.audit('staff', 'breach_notice_retried', 'breach_notice', v_id::text,
      jsonb_build_object('rows', v_count));
  end if;
  return v_count;
end $$;
grant execute on function public.admin_breach_retry(uuid) to authenticated;

-- What has been sent and how far each way got. The rows it counts are kept for
-- 90 days (retention_sweep); the notice itself and the audit log stay.
create function public.admin_breach_notices() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', b.id, 'subject', b.subject, 'message', b.message, 'everyone', b.everyone,
      'members', b.members, 'texts', b.texts, 'emails', b.emails, 'at', b.created_at,
      'by', (select u.email from auth.users u where u.id = b.created_by),
      'delivery', (
        select case when count(*) = 0 then null else jsonb_build_object(
          'read', count(*) filter (where n.channel = 'push' and n.read_at is not null),
          'push', jsonb_build_object(
            'sent', count(*) filter (where n.channel = 'push' and n.sent_at is not null
                                       and n.error is null),
            'waiting', count(*) filter (where n.channel = 'push' and n.sent_at is null)),
          'sms', jsonb_build_object(
            'sent', count(*) filter (where n.channel = 'sms' and n.sent_at is not null
                                       and n.error is null),
            'failed', count(*) filter (where n.channel = 'sms' and n.sent_at is not null
                                         and n.error is not null),
            'waiting', count(*) filter (where n.channel = 'sms' and n.sent_at is null),
            'why', coalesce(to_jsonb(array_agg(distinct n.error)
              filter (where n.channel = 'sms' and n.error is not null)), '[]'::jsonb)),
          'email', jsonb_build_object(
            'sent', count(*) filter (where n.channel = 'email' and n.sent_at is not null
                                       and n.error is null),
            'failed', count(*) filter (where n.channel = 'email' and n.sent_at is not null
                                         and n.error is not null),
            'waiting', count(*) filter (where n.channel = 'email' and n.sent_at is null),
            'why', coalesce(to_jsonb(array_agg(distinct n.error)
              filter (where n.channel = 'email' and n.error is not null)), '[]'::jsonb)))
        end
        from public.notifications n
        where n.kind = 'breach_notice' and n.payload ->> 'notice_id' = b.id::text))
      order by b.created_at desc)
    from public.breach_notices b), '[]'::jsonb);
end $$;
grant execute on function public.admin_breach_notices() to authenticated;
