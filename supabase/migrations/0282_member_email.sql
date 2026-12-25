-- Members sign in by phone, so no screen ever asked for an address, and the
-- receipts and notices queued for email went nowhere. A member can now give
-- one under You. It is used only once confirmed with a code sent to it: a
-- mistyped address would otherwise hand a stranger their receipts and our
-- answers.

-- An address waiting for its code. One at a time.
create table public.email_checks (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  email extensions.citext not null,
  code_hash text not null,
  tries smallint not null default 0,
  expires_at timestamptz not null
);
alter table public.email_checks enable row level security;  -- functions only

select cron.schedule('forget-email-checks', '37 3 * * *', $$
  delete from public.email_checks where expires_at < now() - interval '1 day'
$$);

insert into public.notification_templates (kind, channel, title, body, category, critical)
values
  ('email_code', 'email', 'Your Mila email code',
   '{code} is the code to confirm this address for your Mila account. It works for 30 '
   || 'minutes. If you did not ask for it, ignore this message.', 'general', true),
  ('export_ready', 'email', 'Your copy of your data is ready',
   'The copy of your data that you asked for is ready. In Mila, open You, then Privacy, to '
   || 'download it. It stays there for 7 days.', 'general', false),
  ('account_erase_notice', 'email', 'Your Mila account will be deleted',
   'Your Mila account has not been used for a long time, so it will be deleted on {date}. '
   || 'Open the app before then to keep it.', 'general', true);

-- Whether this server can send email at all. A server that has not said is
-- taken to be able to.
create function public.email_available() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((public.cfg('host_services') ->> 'email')::boolean, true);
$$;
revoke execute on function public.email_available() from public, anon, authenticated;

create function public.my_email() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_uid uuid := public.require_member();
begin
  return jsonb_build_object(
    'email', (select d.email::text from public.private_details d where d.user_id = v_uid),
    'pending', (select c.email::text from public.email_checks c
                where c.user_id = v_uid and c.expires_at > now()),
    'available', public.email_available());
end $$;
grant execute on function public.my_email() to authenticated;

-- Sends a code to the address. It becomes the member's when they type it back.
create function public.start_email(email text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_consented_member();
  v_email text := lower(btrim(coalesce(start_email.email, ''), E' \t\r\n'));
  v_code text;
  v_payload jsonb;
begin
  if char_length(v_email) > 254
     or v_email !~ '^[^[:space:]@<>"'',;]+@[^[:space:]@<>"'',;]+\.[^[:space:]@<>"'',;]+$' then
    raise exception using errcode = 'P0001', message = 'invalid_email',
      detail = 'Check the address: it doesn''t look like one.';
  elsif not public.email_available() then
    raise exception using errcode = 'P0001', message = 'email_unavailable',
      detail = 'Email isn''t switched on yet.';
  elsif exists (select 1 from public.private_details d where d.user_id = v_uid
                and d.email operator(extensions.=) v_email::extensions.citext) then
    delete from public.email_checks c where c.user_id = v_uid;
    return jsonb_build_object('confirmed', true);
  end if;
  -- Five codes an hour from one account, and five a day to one address, whoever
  -- asks: the address may be someone else's.
  if not public.consume_rate_limit(v_uid, 'email_code', 5, 3600)
     or (select count(*) from public.notifications n
         where n.kind = 'email_code' and n.payload ->> 'to_email' = v_email
           and n.scheduled_for > now() - interval '1 day') >= 5 then
    raise exception using errcode = 'P0001', message = 'rate_limited',
      detail = 'Too many codes. Try again later.';
  end if;
  v_code := lpad((('x' || encode(extensions.gen_random_bytes(4), 'hex'))::bit(32)::bigint
                  % 1000000)::text, 6, '0');
  insert into public.email_checks as c (user_id, email, code_hash, expires_at)
  values (v_uid, v_email, encode(sha256(convert_to(v_uid::text || v_code, 'utf8')), 'hex'),
    now() + interval '30 minutes')
  on conflict (user_id) do update set email = excluded.email, code_hash = excluded.code_hash,
    expires_at = excluded.expires_at, tries = 0;
  v_payload := jsonb_build_object('code', v_code, 'to_email', v_email);
  -- At once: someone is waiting for it, whatever the hour.
  insert into public.notifications (user_id, kind, channel, payload, scheduled_for, title,
    body, critical)
  select v_uid, t.kind, 'email', v_payload, now(), public.render_text(t.title, v_payload),
    public.render_text(t.body, v_payload), true
  from public.notification_templates t
  where t.kind = 'email_code' and t.channel = 'email';
  return jsonb_build_object('confirmed', false);
end $$;
grant execute on function public.start_email(text) to authenticated;

-- A wrong code is answered, not raised, so that the try is counted.
create function public.confirm_email(code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_consented_member();
  v_row public.email_checks;
begin
  select * into v_row from public.email_checks c where c.user_id = v_uid for update;
  if v_row.user_id is null or v_row.expires_at <= now() then
    return public.api_error(400, 'code_expired', 'That code has run out. Ask for a new one.');
  elsif v_row.tries >= 5 then
    return public.api_error(429, 'too_many_tries', 'Too many wrong codes. Ask for a new one.');
  elsif v_row.code_hash <> encode(sha256(convert_to(
      v_uid::text || btrim(coalesce(confirm_email.code, '')), 'utf8')), 'hex') then
    update public.email_checks c set tries = c.tries + 1 where c.user_id = v_uid;
    return public.api_error(400, 'code_invalid',
      'That isn''t the code. Check the email and try again.');
  end if;
  update public.private_details d set email = v_row.email where d.user_id = v_uid;
  delete from public.email_checks c where c.user_id = v_uid;
  return jsonb_build_object('email', v_row.email::text);
end $$;
grant execute on function public.confirm_email(text) to authenticated;

create function public.remove_email() returns void
language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := public.require_member();
begin
  update public.private_details d set email = null where d.user_id = v_uid;
  delete from public.email_checks c where c.user_id = v_uid;
end $$;
grant execute on function public.remove_email() to authenticated;

-- The table lets a signed-in member write the column themselves. Only a closed
-- account still does, to say where an appeal is to be answered.
create function public.email_only_once_confirmed() returns trigger
language plpgsql set search_path = '' as $$
begin
  if current_user = 'authenticated' and new.email is not null
     and new.email is distinct from old.email
     and not exists (select 1 from public.profiles p
                     where p.id = new.user_id and p.onboarding_state = 'banned') then
    raise exception using errcode = 'P0001', message = 'email_unconfirmed',
      detail = 'Add the address under You, then confirm it with the code we send.';
  end if;
  return new;
end $$;
create trigger private_details_email_confirmed before update of email on public.private_details
  for each row execute function public.email_only_once_confirmed();

-- As before (0028), also sending mail that names its own address: the code, to
-- an address that isn't the member's yet.
create or replace function public.claim_emails(p_limit int default 20) returns jsonb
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
    'email', coalesce(c.payload ->> 'to_email',
      (select pd.email::text from public.private_details pd where pd.user_id = c.user_id),
      (select u.email::text from auth.users u where u.id = c.user_id)))
    order by c.scheduled_for, c.id)
  into v_claimed
  from claimed c;
  return coalesce(v_claimed, '[]'::jsonb);
end $$;

-- A copy that is ready is also said by email. The copy itself is not sent: it
-- holds chats and identity details, and is downloaded in the app.
create function public.email_export_ready() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.private_details d
             join public.profiles p on p.id = d.user_id
             where d.user_id = new.user_id and d.email is not null
               and p.onboarding_state not in ('banned', 'deleted')) then
    perform public.enqueue_notification(new.user_id, 'export_ready',
      jsonb_build_object('dedupe', 'email:' || new.id), 'email', now(), true);
  end if;
  return null;
end $$;
create trigger data_requests_email_ready after update of status on public.data_requests
  for each row when (new.kind = 'export' and new.status = 'done' and old.status <> 'done')
  execute function public.email_export_ready();

-- As before (0026), with the warning by email too.
create or replace function public.inactivity_clock(p_now timestamptz default now()) returns jsonb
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
    if exists (select 1 from public.private_details d
               where d.user_id = v_row.id and d.email is not null) then
      perform public.enqueue_notification(v_row.id, 'account_erase_notice',
        jsonb_build_object('dedupe', 'email:' || v_row.last_active_at || ':'
            || (v_row.inactive_notice + 1),
          -- The day it can first happen: the clock runs once a day.
          'date', to_char(greatest(v_row.last_active_at + v_after,
              p_now + case when v_row.inactive_notice = 0 then interval '7 days'
                           else interval '48 hours' end) at time zone 'Asia/Kolkata',
            'FMDD FMMonth YYYY')), 'email', p_now);
    end if;
  end loop;
  return jsonb_build_object('first_notice', v_first, 'second_notice', v_second,
    'closed', v_closed);
end $$;
