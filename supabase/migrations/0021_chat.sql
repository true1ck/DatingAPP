-- Chat: one conversation per booked date, sending through the server, a scan
-- for scams with the worst held for staff, closing and erasing on time, and an
-- optional second opinion from a model (off unless switched on).

---------------------------------------------------------------------------
-- Tables
---------------------------------------------------------------------------
-- A held message must look like any other to its sender.
revoke select (delivered_at) on public.messages from authenticated;
alter table public.messages add column released_at timestamptz;
alter table public.conversations add column extended boolean not null default false;

-- No read receipts: only the reader's own unread count comes from this.
create table public.conversation_reads (
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  read_at timestamptz not null default now(),
  primary key (conversation_id, user_id)
);
create index conversation_reads_user_idx on public.conversation_reads (user_id);
alter table public.conversation_reads enable row level security;

-- What the scanner looks for, matched against chat_normalise(body). A message
-- is held when it matches both an 'ask' rule (asks for money) and a 'channel'
-- rule (gives somewhere to send it or to go). Any match shows the recipient a
-- warning. Nobody but the server reads these.
create table public.chat_rules (
  id int generated always as identity primary key,
  flag text not null,
  risk text not null check (risk in ('flag', 'ask', 'channel')),
  pattern text not null,
  first_day_only boolean not null default false,
  is_active boolean not null default true
);
alter table public.chat_rules enable row level security;

insert into public.chat_rules (flag, risk, pattern, first_day_only) values
  ('link', 'channel', $re$(https?://|\mwww\.[a-z0-9-])$re$, false),
  ('link', 'channel',
   $re$\m[a-z0-9-]{2,}\.(com|net|org|io|xyz|link|top|online|shop|site|info|app|gg|ly|co\.in)\M$re$,
   false),
  ('link', 'channel', $re$\m[a-z0-9-]{2,}\.(in|me|co)/$re$, false),
  ('link', 'channel', $re$\m(bit\.ly|wa\.me|t\.me|tinyurl)\M$re$, false),
  ('link', 'channel',
   $re$\m(visit|go to|open|click|check out)\M.{0,12}\m[a-z0-9-]{3,}\.(in|co|me)\M$re$, false),
  ('phone', 'channel', $re$(^|[^0-9])(\+?91|0)?[6-9][0-9]{9}([^0-9]|$)$re$, false),
  ('phone', 'channel', $re$\+[0-9]{10,15}$re$, false),
  ('email', 'channel', $re$[a-z0-9._%+-]+@[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,}$re$, false),
  ('upi', 'channel', $re$[a-z0-9._-]{2,}@[a-z]{2,}(?![a-z0-9]|\.[a-z])$re$, false),
  ('money', 'flag',
   $re$\m(upi|gpay|google ?pay|phone ?pe|paytm|bank account|account number|ifsc|neft|imps|rtgs|wallet)\M$re$,
   false),
  ('money', 'flag', $re$(₹|\mrs\.? ?[0-9]|\minr\M|\m(rupees?|paise|paisa)\M)$re$, false),
  ('money_request', 'ask',
   $re$\m(send|transfer|gpay|g pay|paytm|phonepe|lend|borrow|bhej|bhejo|bhejdo|bhejna|de do|dedo)\M.{0,40}(\m(money|amount|funds|cash|rs|inr|rupees?|paise|paisa)\M|₹|[0-9]{3,})$re$,
   false),
  ('money_request', 'ask',
   $re$(\m(money|amount|paise|paisa|rupees?)\M|₹ ?[0-9]+|\m[0-9]{3,}\M).{0,20}\m(bhej|bhejo|bhejdo|bhejna|de do|dedo|transfer kar|send kar)\M$re$,
   false),
  ('money_request', 'ask',
   $re$\m(need|require)\M.{0,30}\m(money|loan|cash|paise|funds)\M$re$, false),
  ('money_request', 'ask',
   $re$\mwant (some |your |the )?(money|loan|cash|paise|funds)\M$re$, false),
  ('money_request', 'ask',
   $re$\m(paise|paisa|money|loan)\M.{0,15}\m(chahiye|chahie|chaiye)\M$re$, false),
  ('money_request', 'ask',
   $re$\mpay\M.{0,12}\m(me|here|this (number|upi|link|account)|now|the ([a-z]+ )?(fee|amount|deposit|charges?)|via|using)\M$re$,
   false),
  ('money_request', 'ask', $re$\mpay (it |this |that )?to\M$re$, false),
  ('money_request', 'ask',
   $re$\m(crypto|bitcoin|btc|usdt|forex|trading|invest|investment|investing)\M.{0,40}\m(with me|returns?|profits?|guaranteed|double|opportunity|platform|tips?)\M$re$,
   false),
  ('money_request', 'ask',
   $re$\m(returns?|profits?|guaranteed|double your)\M.{0,40}\m(crypto|bitcoin|btc|usdt|forex|trading|investment|investing)\M$re$,
   false),
  ('money_request', 'ask', $re$\m(send|buy|need|share)\M.{0,25}\mgift ?cards?\M$re$, false),
  ('money_request', 'ask',
   $re$\motp\M.{0,30}\m(send|share|tell|bhej|batao|forward|bolo)\M$re$, false),
  ('money_request', 'ask',
   $re$\m(send|share|tell|bhej|batao|forward)\M.{0,30}\motp\M$re$, false),
  ('money_request', 'ask', $re$\mscan\M.{0,30}\m(qr|code)\M$re$, false),
  ('money_request', 'ask',
   $re$\m(help|support)\M.{0,40}\m(financially|with money|with some money|with some cash)\M$re$,
   false),
  ('off_app', 'flag',
   $re$\m(whats ?app|watsapp|whtsapp|wa number|wa no|telegram|tele gram|tg id)\M$re$, true);

-- The optional model check. Rows are added by send_message while it is on.
create table public.chat_screens (
  message_id uuid primary key references public.messages(id) on delete cascade,
  queued_at timestamptz not null default now(),
  claimed_at timestamptz,
  attempts int not null default 0,
  screened_at timestamptz,
  -- 'unclear': the model would not judge it, so a person does.
  verdict text check (verdict in ('ok', 'harassment', 'scam', 'unclear'))
);
create index chat_screens_due_idx on public.chat_screens (queued_at) where screened_at is null;
alter table public.chat_screens enable row level security;

---------------------------------------------------------------------------
-- Who may read
---------------------------------------------------------------------------
-- A banned or deleted member's token stays valid for a while.
create function public.caller_is_open() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles p
                 where p.id = auth.uid() and p.deleted_at is null
                   and p.onboarding_state not in ('banned', 'deleted'));
$$;
grant execute on function public.caller_is_open() to authenticated;

drop policy conversations_participant_read on public.conversations;
create policy conversations_participant_read on public.conversations for select to authenticated
  using ((select auth.uid()) in (a_id, b_id) and (select public.caller_is_open()));

drop policy messages_participant_read on public.messages;
create policy messages_participant_read on public.messages for select to authenticated using (
  deleted_at is null
  and (not held or sender_id = (select auth.uid()))
  and (select public.caller_is_open())
  and exists (select 1 from public.conversations c
              where c.id = conversation_id and (select auth.uid()) in (c.a_id, c.b_id)));

---------------------------------------------------------------------------
-- The scanner
---------------------------------------------------------------------------
-- Undoes the usual ways of slipping a number or an address past a filter.
-- With p_words, "nine eight ..." and "ek do ..." count as digits too.
create function public.chat_normalise(p_text text, p_words boolean default true) returns text
language plpgsql immutable set search_path = '' as $$
declare
  v_numbers constant jsonb := '{"zero":"0","oh":"0","o":"0","one":"1","two":"2","three":"3",
    "four":"4","five":"5","six":"6","seven":"7","eight":"8","nine":"9","shunya":"0","sunya":"0",
    "ek":"1","do":"2","teen":"3","char":"4","chaar":"4","paanch":"5","panch":"5","chhe":"6",
    "chhah":"6","che":"6","cheh":"6","saat":"7","sat":"7","aath":"8","ath":"8","nau":"9"}'::jsonb;
  v text := lower(normalize(coalesce(p_text, ''), nfkc));
  v_out text := '';
  v_run text := '';     -- the run of numbers as written
  v_digits text := '';  -- and as digits
  v_gap text := '';
  v_times int := 1;
  v_token text;
  v_digit text;
begin
  v := regexp_replace(v, '[\u00ad\u200b-\u200f\u2060\ufeff\ufe0f\u20e3]', '', 'g');
  v := translate(v, '०१२३४५६७८९', '0123456789');
  v := regexp_replace(v, '\s*[\[\(]\s*dot\s*[\]\)]\s*', '.', 'g');
  v := regexp_replace(v, '\s+dot\s+(?=(com|in|me|io|net|org|co|app|gg|ly|xyz)\M)', '.', 'g');
  v := regexp_replace(v, '\s*[\[\(]\s*at\s*[\]\)]\s*', '@', 'g');
  v := regexp_replace(v, '\m([a-z])[ .\-_*](?=[a-z]\M)', '\1', 'g');  -- "s e n d"

  -- "nine eight 7 6 ...", "98-76-54", "double nine": one number, when it is
  -- long enough to be a phone or an account. Short ones ("7.30") stay as typed.
  for v_token in
    select m[1] from regexp_matches(v, '([a-z]+|[0-9]+|[^a-z0-9]+)', 'g') as m
  loop
    v_digit := case when v_token ~ '^[0-9]+$' then v_token
                    when p_words then v_numbers ->> v_token end;
    if v_digit is not null then
      v_run := v_run || v_gap || v_token;
      v_digits := v_digits || repeat(v_digit, v_times);
      v_gap := '';
      v_times := 1;
    elsif p_words and v_token in ('double', 'triple') then
      v_run := v_run || v_gap || v_token;
      v_gap := '';
      v_times := case v_token when 'double' then 2 else 3 end;
    elsif v_run <> '' and v_token ~ '^[\s.\-_*(),/|]+$' then
      v_gap := v_gap || v_token;
    else
      v_out := v_out || case when length(v_digits) >= 8 then v_digits else v_run end
        || v_gap || v_token;
      v_run := '';
      v_digits := '';
      v_gap := '';
      v_times := 1;
    end if;
  end loop;
  return v_out || case when length(v_digits) >= 8 then v_digits else v_run end || v_gap;
end $$;

-- {"flags": [..], "hold": bool}. p_first_day: the chat is less than a day old.
create function public.scan_message(p_text text, p_first_day boolean default false) returns jsonb
language sql stable security definer set search_path = '' as $$
  -- Both readings: "bhej do 98..." must not turn "do" into part of the number.
  with body as materialized (
    select public.chat_normalise(p_text) as spelled,
           public.chat_normalise(p_text, false) as typed
  ),
  hits as materialized (
    select r.flag, r.risk from public.chat_rules r, body
    where r.is_active and (p_first_day or not r.first_day_only)
      and (body.spelled ~ r.pattern or body.typed ~ r.pattern)
  )
  select jsonb_build_object(
    'flags', coalesce((select jsonb_agg(f.flag order by f.flag)
                       from (select distinct flag from hits) f), '[]'::jsonb),
    'hold', exists (select 1 from hits where risk = 'ask')
      and exists (select 1 from hits where risk = 'channel'));
$$;

---------------------------------------------------------------------------
-- Conversations
---------------------------------------------------------------------------
create function public.chat_is_open(p_conversation_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select c.closed_at is null and (c.closes_at is null or c.closes_at > now())
      and not public.pair_is_blocked(c.a_id, c.b_id)
      and not exists (select 1 from public.profiles p
                      where p.id in (c.a_id, c.b_id)
                        and (p.deleted_at is not null
                             or p.onboarding_state in ('banned', 'deleted')))
    from public.conversations c where c.id = p_conversation_id), false);
$$;

-- Booking opens the chat, which closes some days after the date. A café
-- cancelling keeps it open; a cancelled date closes it.
create function public.dates_sync_conversation() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_days int := (public.cfg('chat_close_days') #>> '{}')::int;
begin
  if tg_op = 'UPDATE' and new.status = old.status
     and new.slot_id is not distinct from old.slot_id then
    return null;
  end if;
  if new.status = 'booked' and new.slot_id is not null then
    insert into public.conversations (date_id, a_id, b_id, closes_at)
    select new.id, i.a_id, i.b_id, s.starts_at + make_interval(days => v_days)
    from public.introductions i, public.venue_slots s
    where i.id = new.intro_id and s.id = new.slot_id
    on conflict (date_id) do update
      set closes_at = excluded.closes_at, closed_at = null, extended = false;
  elsif new.status = 'cancelled' then
    update public.conversations set closed_at = now()
    where date_id = new.id and closed_at is null;
  elsif new.status = 'pending_slot' then
    update public.conversations set closes_at = null
    where date_id = new.id and closed_at is null;
  end if;
  return null;
end $$;
create trigger dates_sync_conversation after insert or update of status, slot_id on public.dates
  for each row execute function public.dates_sync_conversation();

insert into public.conversations (date_id, a_id, b_id, closes_at)
select d.id, i.a_id, i.b_id,
  s.starts_at + make_interval(days => (public.cfg('chat_close_days') #>> '{}')::int)
from public.dates d
join public.introductions i on i.id = d.intro_id
join public.venue_slots s on s.id = d.slot_id
where d.status in ('booked', 'completed')
on conflict (date_id) do nothing;

-- The "chat" part of a DateCard (0019 has a stand-in until now).
create or replace function public.date_chat_state(
  p_date_id uuid, p_user_id uuid,
  out conversation_id uuid, out chat_open boolean, out unread int
)
language sql stable security definer set search_path = '' as $$
  select c.id,
    c.id is not null and public.chat_is_open(c.id),
    (select count(*)::int from public.messages m
     where m.conversation_id = c.id and m.sender_id <> p_user_id
       and not m.held and m.deleted_at is null
       and coalesce(m.released_at, m.created_at) > coalesce(
         (select r.read_at from public.conversation_reads r
          where r.conversation_id = c.id and r.user_id = p_user_id), '-infinity'))
  from (select 1) as one
  left join public.conversations c
    on c.date_id = p_date_id and p_user_id in (c.a_id, c.b_id);
$$;

---------------------------------------------------------------------------
-- Messages
---------------------------------------------------------------------------
-- The "Message" shape. The warning is for the one who received it.
create function public.chat_message_json(p_message_id uuid, p_viewer uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', m.id,
    'conversation_id', m.conversation_id,
    'sender_id', m.sender_id,
    'body', m.body,
    'created_at', m.created_at,
    'tip', case when m.flagged and m.sender_id <> p_viewer then 'never_send_money' end)
  from public.messages m where m.id = p_message_id;
$$;

-- One push per chat until it is opened or sent; on the date's day it ignores
-- quiet hours.
create function public.notify_new_message(p_conversation_id uuid, p_message_id uuid)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_conv public.conversations;
  v_message public.messages;
  v_to uuid;
  v_today boolean;
begin
  select * into v_conv from public.conversations c where c.id = p_conversation_id;
  select * into v_message from public.messages m where m.id = p_message_id;
  v_to := case when v_conv.a_id = v_message.sender_id then v_conv.b_id else v_conv.a_id end;
  if exists (select 1 from public.notifications n
             where n.user_id = v_to and n.kind = 'new_message' and n.sent_at is null
               and n.payload ->> 'conversation_id' = v_conv.id::text) then
    return;
  end if;
  select (s.starts_at at time zone t.timezone)::date = (now() at time zone t.timezone)::date
  into v_today
  from public.dates d
  join public.venue_slots s on s.id = d.slot_id
  join public.venues v on v.id = s.venue_id
  join public.cities t on t.code = v.city_code
  where d.id = v_conv.date_id and d.status = 'booked';
  perform public.enqueue_notification(v_to, 'new_message',
    jsonb_build_object(
      'name', (select p.first_name from public.profiles p where p.id = v_message.sender_id),
      'conversation_id', v_conv.id, 'date_id', v_conv.date_id, 'dedupe', v_message.id),
    'push', now(), coalesce(v_today, false));
end $$;

create function public.send_message(id uuid, conversation_id uuid, body text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_consented_member();
  v_body text := regexp_replace(coalesce(send_message.body, ''), '^\s+|\s+$', '', 'g');
  v_conv public.conversations;
  v_existing public.messages;
  v_scan jsonb;
  v_flags text[];
  v_held boolean;
begin
  if send_message.id is null or char_length(v_body) not between 1 and 1000 then
    raise exception using errcode = 'P0001', message = 'invalid_message',
      detail = 'Write a message of up to 1,000 characters.';
  end if;
  select * into v_existing from public.messages m where m.id = send_message.id;
  if v_existing.id is not null then
    if v_existing.sender_id = v_uid
       and v_existing.conversation_id = send_message.conversation_id then
      return public.chat_message_json(v_existing.id, v_uid);
    end if;
    raise exception using errcode = 'P0001', message = 'invalid_message',
      detail = 'That message can''t be sent. Try again.';
  end if;

  -- Shared, so the two can write at once while closing has to wait.
  select * into v_conv from public.conversations c
  where c.id = send_message.conversation_id and v_uid in (c.a_id, c.b_id)
  for share;
  if v_conv.id is null then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'That chat isn''t available.';
  end if;
  if not public.chat_is_open(v_conv.id)
     or exists (select 1 from public.profiles p
                where p.id = v_uid and p.suspended_at is not null) then
    raise exception using errcode = 'P0001', message = 'chat_closed',
      detail = 'This chat is closed.';
  end if;
  if not public.consume_rate_limit(v_uid, 'chat_minute', 30, 60)
     or not public.consume_rate_limit(v_uid, 'chat_day', 200, 86400) then
    raise exception using errcode = 'P0001', message = 'rate_limited',
      detail = 'That''s a lot of messages. Wait a little and try again.';
  end if;

  v_scan := public.scan_message(v_body, v_conv.opened_at > now() - interval '24 hours');
  v_flags := array(select jsonb_array_elements_text(v_scan -> 'flags'));
  v_held := (v_scan ->> 'hold')::boolean;
  insert into public.messages
    (id, conversation_id, sender_id, body, flagged, flag_reasons, held, created_at)
  values (send_message.id, v_conv.id, v_uid, v_body, cardinality(v_flags) > 0,
    nullif(v_flags, array[]::text[]), v_held, clock_timestamp())
  on conflict do nothing;
  if not found then
    -- The same message arrived twice at once.
    select * into v_existing from public.messages m where m.id = send_message.id;
    if v_existing.sender_id = v_uid and v_existing.conversation_id = v_conv.id then
      return public.chat_message_json(v_existing.id, v_uid);
    end if;
    raise exception using errcode = 'P0001', message = 'invalid_message',
      detail = 'That message can''t be sent. Try again.';
  end if;

  if v_held then
    perform public.queue_for_review('message', send_message.id, v_uid, 'chat_hold',
      jsonb_build_object('flags', v_flags));
  else
    perform public.notify_new_message(v_conv.id, send_message.id);
  end if;
  if coalesce((public.cfg('chat_ai_screening') #>> '{}')::boolean, false)
     and (cardinality(v_flags) > 0 or random() < 0.1) then
    insert into public.chat_screens (message_id) values (send_message.id);
  end if;
  return public.chat_message_json(send_message.id, v_uid);
end $$;
grant execute on function public.send_message(uuid, uuid, text) to authenticated;

-- The caller's conversation, or not_found.
create function public.my_conversation(p_conversation_id uuid, p_user_id uuid)
returns public.conversations
language plpgsql stable security definer set search_path = '' as $$
declare v_conv public.conversations;
begin
  select * into v_conv from public.conversations c
  where c.id = p_conversation_id and p_user_id in (c.a_id, c.b_id);
  if v_conv.id is null then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'That chat isn''t available.';
  end if;
  return v_conv;
end $$;

create function public.get_conversation(conversation_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_member();
  v_conv public.conversations :=
    public.my_conversation(get_conversation.conversation_id, v_uid);
begin
  return jsonb_build_object(
    'id', v_conv.id,
    'date_id', v_conv.date_id,
    'other', public.member_card(
      case when v_conv.a_id = v_uid then v_conv.b_id else v_conv.a_id end),
    'is_open', public.chat_is_open(v_conv.id)
      and not exists (select 1 from public.profiles p
                      where p.id = v_uid and p.suspended_at is not null),
    'closes_at', v_conv.closes_at,
    'closed_at', v_conv.closed_at,
    'read_only_until', v_conv.closed_at + interval '30 days');
end $$;
grant execute on function public.get_conversation(uuid) to authenticated;

-- Newest first. Rows made at the same instant stay on one page, so passing the
-- last row's created_at as "before" skips none.
create function public.get_messages(
  conversation_id uuid, before timestamptz default null, page_size int default 50
) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_member();
  v_conv public.conversations := public.my_conversation(get_messages.conversation_id, v_uid);
  v_size int := least(greatest(coalesce(get_messages.page_size, 50), 1), 100);
  v_floor timestamptz;
begin
  select m.created_at into v_floor from public.messages m
  where m.conversation_id = v_conv.id and m.deleted_at is null
    and (not m.held or m.sender_id = v_uid)
    and (get_messages.before is null or m.created_at < get_messages.before)
  order by m.created_at desc offset v_size - 1 limit 1;

  return coalesce((
    select jsonb_agg(public.chat_message_json(m.id, v_uid)
      order by m.created_at desc, m.id)
    from public.messages m
    where m.conversation_id = v_conv.id and m.deleted_at is null
      and (not m.held or m.sender_id = v_uid)
      and (get_messages.before is null or m.created_at < get_messages.before)
      and (v_floor is null or m.created_at >= v_floor)), '[]'::jsonb);
end $$;
grant execute on function public.get_messages(uuid, timestamptz, int) to authenticated;

create function public.mark_read(conversation_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_member();
  v_conv public.conversations := public.my_conversation(mark_read.conversation_id, v_uid);
begin
  insert into public.conversation_reads (conversation_id, user_id, read_at)
  values (v_conv.id, v_uid, clock_timestamp())
  on conflict (conversation_id, user_id) do update set read_at = excluded.read_at;
  -- No buzz for something already seen.
  update public.notifications n set sent_at = now(), error = 'read', read_at = now()
  where n.user_id = v_uid and n.kind = 'new_message' and n.sent_at is null
    and n.payload ->> 'conversation_id' = v_conv.id::text;
end $$;
grant execute on function public.mark_read(uuid) to authenticated;

---------------------------------------------------------------------------
-- Review of held and reported messages
---------------------------------------------------------------------------
create or replace function public.admin_moderation_queue() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(item order by created_at)
    from (
      select m.created_at, jsonb_build_object(
        'queue_id', m.id, 'item_type', m.item_type, 'item_id', m.item_id,
        'user_id', m.user_id, 'reason', m.reason, 'created_at', m.created_at,
        'first_name', p.first_name, 'job_title', p.job_title, 'company', p.company,
        'education', p.education,
        'photo_path', (select ph.storage_path from public.photos ph
                       where m.item_type = 'photo' and ph.id = m.item_id),
        'prompt_answer', (select pp.answer from public.profile_prompts pp
                          where m.item_type = 'prompt' and pp.id = m.item_id),
        'note_text', (select r.note from public.intro_responses r
                      where m.item_type = 'note' and r.id = m.item_id),
        'message_text', (select x.body from public.messages x
                         where m.item_type = 'message' and x.id = m.item_id),
        -- The few messages before it, so it can be judged fairly.
        'message_context', (
          select jsonb_agg(jsonb_build_object(
              'from', case when c.sender_id = t.sender_id then 'sender' else 'other' end,
              'body', c.body, 'created_at', c.created_at, 'held', c.held)
            order by c.created_at)
          from public.messages t
          cross join lateral (
            select y.sender_id, y.body, y.created_at, y.held from public.messages y
            where y.conversation_id = t.conversation_id and y.created_at < t.created_at
              and y.deleted_at is null
            order by y.created_at desc limit 5) c
          where m.item_type = 'message' and t.id = m.item_id)
      ) as item
      from public.moderation_queue m
      join public.profiles p on p.id = m.user_id
      where m.status = 'pending' and p.onboarding_state <> 'profile_submitted'
        and m.user_id <> auth.uid()
      order by m.created_at
      limit 100
    ) queue), '[]'::jsonb);
end $$;

-- A third refused message in 30 days puts the sender in front of safety staff.
create function public.count_chat_strikes(p_user_id uuid, p_conversation_id uuid)
returns void
language plpgsql security definer set search_path = '' as $$
declare v_report uuid;
begin
  if (select count(*) from public.moderation_queue q
      where q.item_type = 'message' and q.user_id = p_user_id and q.status = 'rejected'
        and q.decided_by is not null and q.decided_at > now() - interval '30 days') < 3
     or exists (select 1 from public.reports r
                where r.reported_id = p_user_id and r.reporter_id is null
                  and r.context_type = 'chat' and r.category = 'scam'
                  and r.status in ('open', 'in_review')) then
    return;
  end if;
  insert into public.reports
    (reported_id, context_type, context_id, category, details, priority)
  values (p_user_id, 'chat', p_conversation_id, 'scam',
    'Three chat messages refused in 30 days.', 'p1')
  returning id into v_report;
  perform public.raise_alert('chat_scam', 'warn', 'chat_scam:' || p_user_id,
    'A member''s chat messages were refused three times in 30 days.',
    jsonb_build_object('report_id', v_report));
end $$;

create or replace function public.admin_moderate(
  queue_id uuid, decision text, reason text default null
) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_staff uuid := public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  v_item public.moderation_queue;
  v_status public.moderation_status;
  v_reason text := nullif(btrim(coalesce(admin_moderate.reason, '')), '');
  v_message public.messages;
begin
  if admin_moderate.decision is null or admin_moderate.decision not in ('approve', 'reject') then
    raise exception using errcode = 'P0001', message = 'invalid_decision',
      detail = 'Approve or reject.';
  end if;
  v_status := case admin_moderate.decision when 'approve' then 'approved' else 'rejected'
              end::public.moderation_status;

  select * into v_item from public.moderation_queue m
  where m.id = admin_moderate.queue_id for update;
  if v_item.id is null or v_item.status <> 'pending' then
    raise exception using errcode = 'P0001', message = 'not_pending',
      detail = 'Someone else has already decided this.';
  elsif v_item.user_id = v_staff then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Someone else has to review your own content.';
  elsif v_status = 'rejected' and v_reason is null then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, so the member can fix it.';
  end if;

  if v_item.item_type = 'photo' then
    update public.photos set moderation = v_status,
      rejection_reason = case when v_status = 'rejected' then v_reason end
    where id = v_item.item_id;
  elsif v_item.item_type = 'prompt' then
    update public.profile_prompts set moderation = v_status,
      rejection_reason = case when v_status = 'rejected' then v_reason end
    where id = v_item.item_id;
  elsif v_item.item_type = 'note' then
    -- A refused note is simply never shown; the yes stands.
    update public.intro_responses set note_moderation = v_status where id = v_item.item_id;
  elsif v_item.item_type = 'message' then
    if v_status = 'approved' then
      -- A held message is delivered now; the recipient hears it as an update.
      -- Not to someone who has blocked the sender in the meantime.
      update public.messages m set held = false, released_at = clock_timestamp()
      from public.conversations c
      where m.id = v_item.item_id and m.held and c.id = m.conversation_id
        and not public.pair_is_blocked(c.a_id, c.b_id)
      returning m.* into v_message;
      if v_message.id is not null and v_message.deleted_at is null
         and public.chat_is_open(v_message.conversation_id) then
        perform public.notify_new_message(v_message.conversation_id, v_message.id);
      end if;
    else
      -- Never delivered, or taken back out of the chat if it already was.
      update public.messages set held = true where id = v_item.item_id
      returning * into v_message;
    end if;
  end if;

  update public.moderation_queue
  set status = v_status, decided_by = v_staff, decided_at = now()
  where id = v_item.id;
  if v_status = 'rejected' and v_item.item_type in ('photo', 'prompt') then
    perform public.enqueue_notification(v_item.user_id, v_item.item_type || '_rejected',
      '{}'::jsonb, 'push');
  end if;
  if v_status = 'rejected' and v_message.id is not null then
    perform public.count_chat_strikes(v_message.sender_id, v_message.conversation_id);
  end if;
  perform public.audit('staff', 'moderation_' || admin_moderate.decision, v_item.item_type,
    v_item.item_id::text, jsonb_build_object('queue_id', v_item.id, 'reason', v_reason));
end $$;

---------------------------------------------------------------------------
-- Closing and erasing
---------------------------------------------------------------------------
-- At closes_at a chat closes, or stays 30 days more when both said they want to
-- meet again. Messages are erased 30 days after closing.
create function public.chat_close(p_now timestamptz default now()) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_conv public.conversations;
  v_closed int := 0;
  v_extended int := 0;
  v_erased int;
begin
  for v_conv in
    select * from public.conversations c
    where c.closed_at is null and c.closes_at <= p_now
    for update skip locked
  loop
    if not v_conv.extended
       and (select count(*) from public.feedback f
            where f.date_id = v_conv.date_id and f.user_id in (v_conv.a_id, v_conv.b_id)
              and f.meet_again = 'yes') = 2 then
      update public.conversations
      set closes_at = closes_at + interval '30 days', extended = true
      where id = v_conv.id;
      v_extended := v_extended + 1;
    else
      update public.conversations set closed_at = p_now where id = v_conv.id;
      v_closed := v_closed + 1;
    end if;
  end loop;

  with gone as (
    delete from public.messages m using public.conversations c
    where c.id = m.conversation_id and c.closed_at < p_now - interval '30 days'
    returning m.id
  ), unreviewed as (
    delete from public.moderation_queue q using gone
    where q.item_type = 'message' and q.item_id = gone.id and q.status = 'pending'
  )
  select count(*)::int into v_erased from gone;
  return jsonb_build_object('closed', v_closed, 'extended', v_extended, 'erased', v_erased);
end $$;
select cron.schedule('chat-close', '7 * * * *', 'select public.chat_close()');

---------------------------------------------------------------------------
-- The model check (service role only; off unless chat_ai_screening is true)
---------------------------------------------------------------------------
-- What waits to be checked: the message and the few before it, the two people
-- as A (who wrote it) and B. No names or ids go to the processor.
create function public.claim_chat_screen(p_limit int default 20) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_claimed jsonb;
begin
  if not coalesce((public.cfg('chat_ai_screening') #>> '{}')::boolean, false) then
    return '[]'::jsonb;
  end if;
  with due as (
    select s.message_id from public.chat_screens s
    where s.screened_at is null and s.queued_at > now() - interval '24 hours'
      and s.attempts < 3
      and (s.claimed_at is null or s.claimed_at < now() - interval '10 minutes')
    order by s.queued_at
    limit least(greatest(coalesce(p_limit, 20), 1), 50)
    for update skip locked
  ), claimed as (
    update public.chat_screens s set claimed_at = now(), attempts = s.attempts + 1
    from due where s.message_id = due.message_id
    returning s.message_id
  )
  select jsonb_agg(jsonb_build_object(
    'message_id', m.id,
    'transcript', (
      select jsonb_agg(jsonb_build_object(
          'from', case when t.sender_id = m.sender_id then 'A' else 'B' end, 'text', t.body)
        order by t.created_at)
      from (select y.sender_id, y.body, y.created_at from public.messages y
            where y.conversation_id = m.conversation_id and y.created_at <= m.created_at
              and y.deleted_at is null
            order by y.created_at desc limit 6) t)))
  into v_claimed
  from claimed join public.messages m on m.id = claimed.message_id;
  return coalesce(v_claimed, '[]'::jsonb);
end $$;
grant execute on function public.claim_chat_screen(int) to service_role;

create function public.record_chat_screen(p_message_id uuid, p_verdict text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_message public.messages;
begin
  update public.chat_screens set screened_at = now(), verdict = p_verdict
  where message_id = p_message_id and screened_at is null;
  if not found or p_verdict = 'ok' then
    return;
  end if;
  select * into v_message from public.messages m where m.id = p_message_id;
  perform public.queue_for_review('message', p_message_id, v_message.sender_id, 'ai_screen',
    jsonb_build_object('verdict', p_verdict));
end $$;
grant execute on function public.record_chat_screen(uuid, text) to service_role;

select cron.schedule('chat-screen', '* * * * *', $$
  select public.invoke_edge_function('chat-screen')
  where coalesce((public.cfg('chat_ai_screening') #>> '{}')::boolean, false)
    and exists (select 1 from public.chat_screens
                where screened_at is null and attempts < 3
                  and queued_at > now() - interval '24 hours'
                  and (claimed_at is null or claimed_at < now() - interval '10 minutes'))
$$);
