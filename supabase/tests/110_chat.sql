-- WP5: the conversation a booking opens, sending and reading, the scam scan,
-- held messages and their review, closing, erasing and the optional model check.
begin;
select no_plan();

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
create function pg_temp.member(p_phone text, p_name text, p_gender public.gender)
returns uuid language plpgsql as $$
declare v_id uuid := tests.create_member(p_phone, 'active', p_gender);
begin
  update public.profiles set first_name = p_name,
    area_id = (select id from public.areas where city_code = 'blr' and name = 'Indiranagar'),
    interested_in = array[case p_gender when 'woman' then 'man' else 'woman' end]::public.gender[]
  where id = v_id;
  return v_id;
end $$;

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

create function pg_temp.slot(p_starts timestamptz) returns uuid language sql as $$
  insert into public.venue_slots (venue_id, starts_at, capacity)
  values (pg_temp.t('venue'), p_starts, 50)
  on conflict (venue_id, starts_at) do update set capacity = excluded.capacity
  returning id;
$$;

-- A booked date between two members, two days from now; its conversation id.
create function pg_temp.pair(p_one uuid, p_two uuid, p_starts timestamptz default null)
returns uuid language plpgsql as $$
declare
  v_intro uuid := tests.create_intro(p_one, p_two, 'mutual');
  v_date uuid;
begin
  update public.introductions set mutual_at = now() where id = v_intro;
  v_date := public.create_date(v_intro);
  update public.dates set status = 'booked', confirmed_at = now(),
    slot_id = pg_temp.slot(coalesce(p_starts, now() + interval '2 days'))
  where id = v_date;
  return (select id from public.conversations where date_id = v_date);
end $$;

-- Run one call as a member and come back.
create function pg_temp.call(p_user uuid, p_sql text) returns jsonb language plpgsql as $$
declare v_result jsonb;
begin
  perform tests.authenticate(p_user);
  execute p_sql into v_result;
  perform tests.as_postgres();
  return v_result;
end $$;

create function pg_temp.send(p_user uuid, p_conv uuid, p_body text,
  p_id uuid default gen_random_uuid()) returns jsonb language sql as $$
  select pg_temp.call(p_user,
    format('select public.send_message(%L, %L, %L)', p_id, p_conv, p_body));
$$;

create function pg_temp.messages(p_user uuid, p_conv uuid) returns jsonb language sql as $$
  select pg_temp.call(p_user, format('select public.get_messages(%L)', p_conv));
$$;

create function pg_temp.conversation(p_user uuid, p_conv uuid) returns jsonb language sql as $$
  select pg_temp.call(p_user, format('select public.get_conversation(%L)', p_conv));
$$;

create function pg_temp.unread(p_user uuid, p_conv uuid) returns int language sql as $$
  select s.unread from public.conversations c,
    public.date_chat_state(c.date_id, p_user) s where c.id = p_conv;
$$;

-- throws_ok as a member.
create function pg_temp.refused(p_user uuid, p_sql text, p_code text, p_what text)
returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(p_user);
  v_out := throws_ok(p_sql, 'P0001', p_code, p_what);
  perform tests.as_postgres();
  return v_out;
end $$;

create function pg_temp.cannot_send(p_user uuid, p_conv uuid, p_code text, p_what text)
returns text language sql as $$
  select pg_temp.refused(p_user, format('select public.send_message(%L, %L, %L)',
    gen_random_uuid(), p_conv, 'hello'), p_code, p_what);
$$;

-- Statements run as a member use this.
grant execute on function pg_temp.t(text) to authenticated;

create function pg_temp.told(p_user uuid) returns int language sql as $$
  select count(*)::int from public.notifications
  where user_id = p_user and kind = 'new_message';
$$;

create function pg_temp.queued(p_message uuid) returns uuid language sql as $$
  select id from public.moderation_queue
  where item_type = 'message' and item_id = p_message and status = 'pending';
$$;

create function pg_temp.moderate(p_message uuid, p_decision text) returns void
language plpgsql as $$
declare v_queue uuid := pg_temp.queued(p_message);
begin
  perform tests.authenticate(pg_temp.t('reviewer'));
  perform public.admin_moderate(v_queue, p_decision, 'Not allowed here.');
  perform tests.as_postgres();
end $$;

update public.cities set is_open = true where code = 'blr';

select set_config('t.asha', pg_temp.member('+919800000201', 'Asha', 'woman')::text, true);
select set_config('t.ravi', pg_temp.member('+919800000202', 'Ravi', 'man')::text, true);
select set_config('t.meera', pg_temp.member('+919800000203', 'Meera', 'woman')::text, true);
select set_config('t.kiran', pg_temp.member('+919800000204', 'Kiran', 'man')::text, true);
select set_config('t.outsider', pg_temp.member('+919800000205', 'Omar', 'man')::text, true);
select set_config('t.reviewer', tests.create_staff('rev110@example.com', 'reviewer')::text, true);
with v as (
  insert into public.venues (name, city_code, area_id, address)
  select 'Chat Cafe', 'blr', id, '1 Chat Road' from public.areas
  where city_code = 'blr' and name = 'Indiranagar' returning id)
select set_config('t.venue', id::text, true) from v;

---------------------------------------------------------------------------
-- Booking opens the chat
---------------------------------------------------------------------------
select set_config('t.c', pg_temp.pair(pg_temp.t('asha'), pg_temp.t('ravi'))::text, true);
select set_config('t.d', (select date_id::text from public.conversations
  where id = pg_temp.t('c')), true);
select ok((select c.closed_at is null
                  and c.closes_at = s.starts_at + interval '7 days'
                  and pg_temp.t('asha') in (c.a_id, c.b_id)
                  and pg_temp.t('ravi') in (c.a_id, c.b_id)
           from public.conversations c
           join public.dates d on d.id = c.date_id
           join public.venue_slots s on s.id = d.slot_id
           where c.id = pg_temp.t('c')),
  'booking opens a chat that closes seven days after the date');

select set_config('t.card', pg_temp.call(pg_temp.t('asha'),
  format('select public.get_date(%L)', pg_temp.t('d')))::text, true);
select is(
  array[current_setting('t.card')::jsonb ->> 'conversation_id',
    current_setting('t.card')::jsonb ->> 'chat_open',
    current_setting('t.card')::jsonb ->> 'unread'],
  array[pg_temp.t('c')::text, 'true', '0'], 'the date card carries the chat');

select set_config('t.info',
  pg_temp.conversation(pg_temp.t('asha'), pg_temp.t('c'))::text, true);
select ok((current_setting('t.info')::jsonb ->> 'is_open')::boolean
  and current_setting('t.info')::jsonb #>> '{other,first_name}' = 'Ravi'
  and current_setting('t.info')::jsonb ->> 'date_id' = pg_temp.t('d')::text
  and current_setting('t.info')::jsonb -> 'closed_at' = 'null'::jsonb
  and current_setting('t.info')::jsonb -> 'read_only_until' = 'null'::jsonb,
  'get_conversation names the other and says it is open');
select pg_temp.refused(pg_temp.t('outsider'),
  format('select public.get_conversation(%L)', pg_temp.t('c')), 'not_found',
  'someone else finds no conversation');

---------------------------------------------------------------------------
-- Sending and reading
---------------------------------------------------------------------------
select set_config('t.m1', gen_random_uuid()::text, true);
select set_config('t.sent',
  pg_temp.send(pg_temp.t('asha'), pg_temp.t('c'), E'  See you Saturday!\n ',
    pg_temp.t('m1'))::text, true);
select is(current_setting('t.sent')::jsonb - 'created_at',
  jsonb_build_object('id', pg_temp.t('m1'), 'conversation_id', pg_temp.t('c'),
    'sender_id', pg_temp.t('asha'), 'body', 'See you Saturday!', 'tip', null),
  'a sent message comes back trimmed, without a warning');
select is(pg_temp.send(pg_temp.t('asha'), pg_temp.t('c'), 'Something else', pg_temp.t('m1')),
  current_setting('t.sent')::jsonb, 'sending the same id again returns the first');
select is((select count(*)::int from public.messages), 1, 'and stores nothing new');
select pg_temp.refused(pg_temp.t('ravi'), format(
  'select public.send_message(%L, %L, %L)', pg_temp.t('m1'), pg_temp.t('c'), 'mine now'),
  'invalid_message', 'another member can''t reuse an id');
select pg_temp.refused(pg_temp.t('asha'), format(
  'select public.send_message(%L, %L, %L)', gen_random_uuid(), pg_temp.t('c'), E' \n '),
  'invalid_message', 'an empty message is refused');
select pg_temp.refused(pg_temp.t('asha'), format(
  'select public.send_message(%L, %L, repeat(''a'', 1001))', gen_random_uuid(), pg_temp.t('c')),
  'invalid_message', 'and one over 1,000 characters');
select pg_temp.cannot_send(pg_temp.t('outsider'), pg_temp.t('c'), 'not_found',
  'someone else can''t write into it');

select is(pg_temp.messages(pg_temp.t('ravi'), pg_temp.t('c')) -> 0 ->> 'body',
  'See you Saturday!', 'the other reads it');
select pg_temp.refused(pg_temp.t('outsider'),
  format('select public.get_messages(%L)', pg_temp.t('c')), 'not_found',
  'someone else can''t read it');
select pg_temp.refused(pg_temp.t('outsider'),
  format('select public.mark_read(%L)', pg_temp.t('c')), 'not_found', 'or mark it');

select tests.authenticate(pg_temp.t('outsider'));
select is((select count(*)::int from public.messages)
  + (select count(*)::int from public.conversations), 0, 'nor by table');
select tests.authenticate(pg_temp.t('ravi'));
select is((select count(*)::int from public.messages), 1, 'the two of them can');
select throws_ok('select delivered_at from public.messages', '42501', null,
  'delivery is nobody''s business');
select throws_ok('select flagged from public.messages', '42501', null, 'nor are the flags');
select throws_ok('select held from public.messages', '42501', null, 'nor the hold');
select throws_ok('select * from public.chat_rules', '42501', null, 'the rules are secret');
select throws_ok('select * from public.conversation_reads', '42501', null,
  'there are no read receipts');
select throws_ok(format('insert into public.messages (id, conversation_id, sender_id, body)
  values (gen_random_uuid(), %L, %L, ''x'')', pg_temp.t('c'), pg_temp.t('ravi')),
  '42501', null, 'messages can''t be written directly');
select tests.as_postgres();

select is(pg_temp.told(pg_temp.t('ravi')), 1, 'the other gets one push');
select is((select title || ' | ' || route from public.notifications
           where user_id = pg_temp.t('ravi') and kind = 'new_message'),
  'New message from Asha | /dates/' || pg_temp.t('d') || '/chat',
  'which names the sender and opens the chat');
select pg_temp.send(pg_temp.t('asha'), pg_temp.t('c'), 'Table by the window?');
select is(pg_temp.told(pg_temp.t('ravi')), 1, 'no second push while one is waiting');
select ok(not exists (select 1 from public.notifications
  where kind = 'new_message' and (title || body || payload::text) ilike '%window%'),
  'and no message text in it');
select is(pg_temp.unread(pg_temp.t('ravi'), pg_temp.t('c')), 2, 'two unread');
select is(pg_temp.unread(pg_temp.t('asha'), pg_temp.t('c')), 0, 'nothing unread for the sender');

select tests.authenticate(pg_temp.t('ravi'));
select public.mark_read(pg_temp.t('c'));
select tests.as_postgres();
select is(pg_temp.unread(pg_temp.t('ravi'), pg_temp.t('c')), 0, 'read');
select ok((select sent_at is not null and error = 'read' from public.notifications
  where user_id = pg_temp.t('ravi') and kind = 'new_message'),
  'and the waiting push is dropped');
select pg_temp.send(pg_temp.t('asha'), pg_temp.t('c'), 'Still on?');
select is(array[pg_temp.told(pg_temp.t('ravi')), pg_temp.unread(pg_temp.t('ravi'), pg_temp.t('c'))],
  array[2, 1], 'the next one pushes and counts again');

-- Quiet hours hold a chat push, except on the day of the date.
select ok((select scheduled_for = now() or ((now() at time zone 'Asia/Kolkata')::time
    >= time '22:00' or (now() at time zone 'Asia/Kolkata')::time < time '08:00')
  from public.notifications
  where user_id = pg_temp.t('ravi') and kind = 'new_message' and sent_at is null),
  'an ordinary chat push may wait');
select set_config('t.today', pg_temp.pair(pg_temp.t('meera'), pg_temp.t('kiran'),
  date_trunc('day', now() at time zone 'Asia/Kolkata') at time zone 'Asia/Kolkata'
    + interval '23 hours 59 minutes')::text, true);
select pg_temp.send(pg_temp.t('meera'), pg_temp.t('today'), 'On my way');
select ok((select scheduled_for <= now() from public.notifications
  where user_id = pg_temp.t('kiran') and kind = 'new_message'),
  'on the day it goes at once');

-- Pages: newest first, "before" the last one, nothing skipped at the same instant.
update public.messages set created_at = now() - interval '1 hour' where id = pg_temp.t('m1');
update public.messages set created_at = now() - interval '30 minutes'
where conversation_id = pg_temp.t('c') and id <> pg_temp.t('m1');
select is(jsonb_array_length(pg_temp.call(pg_temp.t('ravi'),
    format('select public.get_messages(%L, page_size => 1)', pg_temp.t('c')))), 2,
  'rows made at one instant stay on one page');
select is(pg_temp.call(pg_temp.t('ravi'), format(
    'select public.get_messages(%L, before => %L)', pg_temp.t('c'),
    now() - interval '30 minutes')) -> 0 ->> 'body',
  'See you Saturday!', 'before is exclusive');

---------------------------------------------------------------------------
-- The scan: warnings
---------------------------------------------------------------------------
select set_config('t.w', pg_temp.send(pg_temp.t('ravi'), pg_temp.t('c'),
  'My number is 98765 43210')::text, true);
select is(current_setting('t.w')::jsonb ->> 'tip', null, 'the sender sees no warning');
select is((select (m ->> 'tip') from jsonb_array_elements(
    pg_temp.messages(pg_temp.t('asha'), pg_temp.t('c'))) m
  where m ->> 'body' like 'My number%'), 'never_send_money', 'the recipient is warned');
select ok((select flagged and not held and flag_reasons = array['phone']
  from public.messages where id = (current_setting('t.w')::jsonb ->> 'id')::uuid),
  'flagged and delivered');

-- Naming another app is flagged only on the first day.
select is(public.scan_message('add me on whatsapp', true) -> 'flags', '["off_app"]'::jsonb,
  'another app on the first day');
select is(public.scan_message('add me on whatsapp', false) -> 'flags', '[]'::jsonb,
  'not later');
select is(public.scan_message('Meet at 7.30 on the 12th, table 4', true) -> 'flags',
  '[]'::jsonb, 'times and dates are not numbers');

---------------------------------------------------------------------------
-- Held messages
---------------------------------------------------------------------------
select pg_temp.call(pg_temp.t('asha'),
  format('select to_jsonb(public.mark_read(%L))', pg_temp.t('c')));
select set_config('t.n', pg_temp.told(pg_temp.t('asha'))::text, true);
select set_config('t.h', gen_random_uuid()::text, true);
select set_config('t.held', pg_temp.send(pg_temp.t('ravi'), pg_temp.t('c'),
  'Please send 2000 rupees to 9876543210', pg_temp.t('h'))::text, true);
select is(current_setting('t.held')::jsonb - 'created_at' - 'body' - 'id',
  current_setting('t.w')::jsonb - 'created_at' - 'body' - 'id',
  'a held message comes back like any other');
select is(pg_temp.send(pg_temp.t('ravi'), pg_temp.t('c'), 'x', pg_temp.t('h')),
  current_setting('t.held')::jsonb, 'and a resend of it too');
select ok((select held and flag_reasons @> array['money_request', 'phone']
  from public.messages where id = pg_temp.t('h')), 'it is held');
select is((select reason from public.moderation_queue where item_id = pg_temp.t('h')),
  'chat_hold', 'and queued for review');
select is(pg_temp.told(pg_temp.t('asha')), current_setting('t.n')::int,
  'the recipient is not told');
select is(pg_temp.messages(pg_temp.t('ravi'), pg_temp.t('c')) -> 0 ->> 'id',
  pg_temp.t('h')::text, 'the sender sees it as sent');
select ok(not exists (select 1 from jsonb_array_elements(
    pg_temp.messages(pg_temp.t('asha'), pg_temp.t('c'))) m
  where m ->> 'id' = pg_temp.t('h')::text), 'the recipient does not see it');
select is(pg_temp.unread(pg_temp.t('asha'), pg_temp.t('c')), 0,
  'and it does not count as unread');
select tests.authenticate(pg_temp.t('asha'));
select is((select count(*)::int from public.messages where id = pg_temp.t('h')), 0,
  'not by table either');
select tests.authenticate(pg_temp.t('ravi'));
select is((select count(*)::int from public.messages where id = pg_temp.t('h')), 1,
  'the sender does');
select tests.as_postgres();

-- Review.
select tests.authenticate(pg_temp.t('reviewer'));
select set_config('t.item', (select i::text
  from jsonb_array_elements(public.admin_moderation_queue()) i
  where i ->> 'item_id' = pg_temp.t('h')::text), true);
select tests.as_postgres();
select ok(current_setting('t.item')::jsonb ->> 'message_text' like 'Please send 2000%'
  and jsonb_array_length(current_setting('t.item')::jsonb -> 'message_context') = 4
  and current_setting('t.item')::jsonb #>> '{message_context,3,from}' = 'sender'
  and current_setting('t.item')::jsonb #>> '{message_context,0,from}' = 'other',
  'the reviewer sees the message and what led to it');

select pg_temp.moderate(pg_temp.t('h'), 'approve');
select ok((select not held and released_at is not null from public.messages
  where id = pg_temp.t('h')), 'approving releases it');
select is(pg_temp.messages(pg_temp.t('asha'), pg_temp.t('c')) -> 0 ->> 'tip',
  'never_send_money', 'it arrives, with the warning');
select is(pg_temp.unread(pg_temp.t('asha'), pg_temp.t('c')), 1, 'as unread');
select is(pg_temp.told(pg_temp.t('asha')), current_setting('t.n')::int + 1,
  'with its push');

-- Approving after a block delivers nothing.
select set_config('t.b', gen_random_uuid()::text, true);
select pg_temp.send(pg_temp.t('ravi'), pg_temp.t('c'), 'send me 900 rupees on 9876543210',
  pg_temp.t('b'));
insert into public.blocks (blocker_id, blocked_id)
values (pg_temp.t('asha'), pg_temp.t('ravi'));
select set_config('t.n2', pg_temp.told(pg_temp.t('asha'))::text, true);
select pg_temp.moderate(pg_temp.t('b'), 'approve');
select ok((select held from public.messages where id = pg_temp.t('b')),
  'a released message never reaches someone who blocked the sender');
select is(pg_temp.told(pg_temp.t('asha')), current_setting('t.n2')::int, 'nor does a push');
delete from public.blocks where blocker_id = pg_temp.t('asha');

-- Refused messages stay unseen; the third opens a report.
create function pg_temp.bad(p_name text) returns void language plpgsql as $$
begin
  perform set_config('t.' || p_name, gen_random_uuid()::text, true);
  perform pg_temp.send(pg_temp.t('ravi'), pg_temp.t('c'),
    'gpay me 500 on 9876543210 ' || p_name, pg_temp.t(p_name));
end $$;
select pg_temp.bad('r1');
select pg_temp.bad('r2');
select pg_temp.bad('r3');
select pg_temp.moderate(pg_temp.t('r1'), 'reject');
select ok((select held from public.messages where id = pg_temp.t('r1')),
  'a refused message stays hidden');
select ok(not exists (select 1 from jsonb_array_elements(
    pg_temp.messages(pg_temp.t('asha'), pg_temp.t('c'))) m
  where m ->> 'id' = pg_temp.t('r1')::text), 'from the recipient');
select ok(exists (select 1 from jsonb_array_elements(
    pg_temp.messages(pg_temp.t('ravi'), pg_temp.t('c'))) m
  where m ->> 'id' = pg_temp.t('r1')::text), 'while the sender sees no change');
select pg_temp.moderate(pg_temp.t('r2'), 'reject');
select is((select count(*)::int from public.reports where reported_id = pg_temp.t('ravi')), 0,
  'two refusals are not yet a report');
select ok(public.member_can_meet(pg_temp.t('ravi')), 'and he can still be introduced');
select pg_temp.moderate(pg_temp.t('r3'), 'reject');
select ok((select count(*) = 1 and bool_and(priority = 'p1' and category = 'scam'
    and context_type = 'chat' and context_id = pg_temp.t('c') and reporter_id is null)
  from public.reports where reported_id = pg_temp.t('ravi')),
  'the third opens a P1 scam report');
select ok(not public.member_can_meet(pg_temp.t('ravi')), 'which stops new introductions');
select is((select count(*)::int from public.ops_alerts where kind = 'chat_scam'), 1,
  'and alerts the operator');

---------------------------------------------------------------------------
-- When the chat is closed
---------------------------------------------------------------------------
select set_config('t.k', pg_temp.pair(pg_temp.t('meera'), pg_temp.t('outsider'))::text, true);
update public.profiles set suspended_at = now() where id = pg_temp.t('meera');
select pg_temp.cannot_send(pg_temp.t('meera'), pg_temp.t('k'), 'chat_closed',
  'a suspended member can''t send');
select is(pg_temp.conversation(pg_temp.t('meera'), pg_temp.t('k')) ->> 'is_open', 'false',
  'and is shown a closed chat');
update public.profiles set suspended_at = null where id = pg_temp.t('meera');

insert into public.blocks (blocker_id, blocked_id)
values (pg_temp.t('outsider'), pg_temp.t('meera'));
select pg_temp.cannot_send(pg_temp.t('meera'), pg_temp.t('k'), 'chat_closed',
  'the blocked one can''t send');
select pg_temp.cannot_send(pg_temp.t('outsider'), pg_temp.t('k'), 'chat_closed',
  'nor the one who blocked');
delete from public.blocks where blocker_id = pg_temp.t('outsider');

update public.profiles set onboarding_state = 'banned' where id = pg_temp.t('outsider');
select pg_temp.cannot_send(pg_temp.t('meera'), pg_temp.t('k'), 'chat_closed',
  'nobody writes to a banned member');
select tests.authenticate(pg_temp.t('outsider'));
select is((select count(*)::int from public.conversations)
  + (select count(*)::int from public.messages), 0, 'a banned member reads nothing');
select throws_ok(format('select public.get_messages(%L)', pg_temp.t('k')), 'P0001',
  'account_closed', 'by any door');
select tests.as_postgres();
update public.profiles set onboarding_state = 'active' where id = pg_temp.t('outsider');

-- Thirty a minute, across chats: Meera has sent one already. (now() stands still
-- inside a test.)
do $$
begin
  for i in 1..29 loop
    perform pg_temp.send(pg_temp.t('meera'), pg_temp.t('k'), 'hi ' || i);
  end loop;
end $$;
select pg_temp.cannot_send(pg_temp.t('meera'), pg_temp.t('k'), 'rate_limited',
  'thirty messages a minute at most');
select is((select count(*)::int from public.messages where conversation_id = pg_temp.t('k')), 29,
  'the refused one is not stored');

-- A café cancelling keeps the chat; rebooking moves the closing time.
select set_config('t.kd', (select date_id::text from public.conversations
  where id = pg_temp.t('k')), true);
update public.dates set status = 'pending_slot', slot_id = null, confirmed_at = null
where id = pg_temp.t('kd');
select ok((select closes_at is null and closed_at is null from public.conversations
  where id = pg_temp.t('k')), 'choosing again keeps the chat open');
select is(pg_temp.send(pg_temp.t('outsider'), pg_temp.t('k'), 'Another day?') ->> 'body',
  'Another day?', 'and they can talk');
update public.dates set status = 'booked', slot_id = pg_temp.slot(now() + interval '5 days')
where id = pg_temp.t('kd');
select is((select closes_at from public.conversations where id = pg_temp.t('k')),
  now() + interval '12 days', 'rebooked: closes after the new date');
update public.dates set status = 'cancelled' where id = pg_temp.t('kd');
select ok((select closed_at is not null from public.conversations where id = pg_temp.t('k')),
  'a cancelled date closes the chat');
select pg_temp.cannot_send(pg_temp.t('outsider'), pg_temp.t('k'), 'chat_closed',
  'nothing more can be sent');
select ok((select (c ->> 'is_open')::boolean = false
    and (c ->> 'read_only_until')::timestamptz = (c ->> 'closed_at')::timestamptz
      + interval '30 days'
  from pg_temp.conversation(pg_temp.t('outsider'), pg_temp.t('k')) c),
  'it stays readable for thirty days');
select is(jsonb_array_length(pg_temp.messages(pg_temp.t('outsider'), pg_temp.t('k'))), 30,
  'and is');

---------------------------------------------------------------------------
-- The hourly clock
---------------------------------------------------------------------------
select set_config('t.x', pg_temp.pair(pg_temp.t('asha'), pg_temp.t('kiran'),
  now() - interval '8 days')::text, true);
select set_config('t.y', pg_temp.pair(pg_temp.t('meera'), pg_temp.t('ravi'),
  now() - interval '8 days')::text, true);
insert into public.feedback (date_id, user_id, showed_up, meet_again)
select c.date_id, u.id, true, 'yes' from public.conversations c,
  (values (pg_temp.t('meera')), (pg_temp.t('ravi'))) u(id)
where c.id = pg_temp.t('y');
insert into public.feedback (date_id, user_id, showed_up, meet_again)
select date_id, pg_temp.t('asha'), true, 'yes' from public.conversations
where id = pg_temp.t('x');
select pg_temp.cannot_send(pg_temp.t('asha'), pg_temp.t('x'), 'chat_closed',
  'a chat past its time is closed before the clock gets to it');
select public.chat_close();
select ok((select closed_at = now() from public.conversations where id = pg_temp.t('x')),
  'one yes is not enough: closed');
select ok((select closed_at is null and extended
    and closes_at = now() - interval '8 days' + interval '37 days'
  from public.conversations where id = pg_temp.t('y')),
  'both want to meet again: thirty days more');
select public.chat_close(now() + interval '30 days');
select ok((select closed_at is not null from public.conversations where id = pg_temp.t('y')),
  'once only');

select ok((select count(*) > 0 from public.messages where conversation_id = pg_temp.t('k')),
  'messages are kept');
select public.chat_close(now() + interval '29 days');
select ok((select count(*) > 0 from public.messages where conversation_id = pg_temp.t('k')),
  'for thirty days');
select set_config('t.p', gen_random_uuid()::text, true);
insert into public.messages (id, conversation_id, sender_id, body, held)
values (pg_temp.t('p'), pg_temp.t('k'), pg_temp.t('meera'), 'unreviewed', true);
select public.queue_for_review('message', pg_temp.t('p'), pg_temp.t('meera'), 'chat_hold');
select public.chat_close(now() + interval '31 days');
select is((select count(*)::int from public.messages where conversation_id = pg_temp.t('k')), 0,
  'then erased');
select is(pg_temp.queued(pg_temp.t('p')), null, 'with their place in the queue');
select ok(exists (select 1 from public.conversations where id = pg_temp.t('k')),
  'the conversation row stays');
select is((select count(*)::int from cron.job where jobname in ('chat-close', 'chat-screen')), 2,
  'both chat jobs are scheduled');

---------------------------------------------------------------------------
-- The optional model check
---------------------------------------------------------------------------
select set_config('t.z', pg_temp.pair(pg_temp.t('asha'), pg_temp.t('outsider'))::text, true);
select pg_temp.send(pg_temp.t('asha'), pg_temp.t('z'), 'my number is 9876543210');
select is((select count(*)::int from public.chat_screens), 0,
  'off by default: nothing is queued for a processor');
set local role service_role;
select is(public.claim_chat_screen(), '[]'::jsonb, 'and nothing is handed out');
reset role;

update public.app_config set value = 'true' where key = 'chat_ai_screening';
select set_config('t.s', gen_random_uuid()::text, true);
select pg_temp.send(pg_temp.t('outsider'), pg_temp.t('z'), 'You are pathetic, call 9876543210',
  pg_temp.t('s'));
select is((select count(*)::int from public.chat_screens where message_id = pg_temp.t('s')), 1,
  'switched on: flagged messages are queued');
select set_config('t.claim', public.claim_chat_screen()::text, true);
select ok((select c -> 'transcript' -> -1 ->> 'from' = 'A'
    and c -> 'transcript' -> -1 ->> 'text' like 'You are pathetic%'
    and c -> 'transcript' -> -2 ->> 'from' = 'B'
    and c::text not like '%' || pg_temp.t('asha')::text || '%'
    and c::text not like '%' || pg_temp.t('outsider')::text || '%'
    and c::text not like '%Asha%'
  from jsonb_array_elements(current_setting('t.claim')::jsonb) c
  where c ->> 'message_id' = pg_temp.t('s')::text),
  'the processor gets the words, not the people');
select is(public.claim_chat_screen(), '[]'::jsonb, 'each is handed out once');
select public.record_chat_screen(pg_temp.t('s'), 'harassment');
select is((select reason || ':' || (auto_labels ->> 'verdict') from public.moderation_queue
  where item_id = pg_temp.t('s')), 'ai_screen:harassment', 'a bad verdict goes to a person');
select pg_temp.moderate(pg_temp.t('s'), 'reject');
select ok(not exists (select 1 from jsonb_array_elements(
    pg_temp.messages(pg_temp.t('asha'), pg_temp.t('z'))) m
  where m ->> 'id' = pg_temp.t('s')::text), 'who can take it out of the chat');

---------------------------------------------------------------------------
-- Not for members
---------------------------------------------------------------------------
select ok((select bool_and(not has_function_privilege('authenticated', f, 'execute'))
  from unnest(array[
    'public.scan_message(text,boolean)', 'public.chat_normalise(text,boolean)',
    'public.chat_is_open(uuid)', 'public.chat_message_json(uuid,uuid)',
    'public.notify_new_message(uuid,uuid)', 'public.my_conversation(uuid,uuid)',
    'public.count_chat_strikes(uuid,uuid)', 'public.chat_close(timestamptz)',
    'public.claim_chat_screen(integer)', 'public.record_chat_screen(uuid,text)',
    'public.dates_sync_conversation()']::regprocedure[]) f),
  'members can call only the four chat functions');

---------------------------------------------------------------------------
-- Fixtures: how people try to get money or numbers across, and how they
-- ordinarily talk
---------------------------------------------------------------------------
create temporary table scams (expect text, body text);
insert into scams values
  ('hold', 'send me money on 9876543210'),
  ('hold', 'please gpay 500 to 98765 43210'),
  ('hold', 'can you transfer rs 2000 to my upi ravi@okaxis'),
  ('hold', 'I need money urgently, my number is +91 98765-43210'),
  ('hold', 'pay me here: https://pay.example.com/x'),
  ('hold', 'send the amount to nine eight seven six five four three two one zero'),
  ('hold', 'bhai paise bhej do is number pe 98 76 54 32 10'),
  ('hold', '500 rupees bhej do 9876543210'),
  ('hold', 'I need a loan, whatsapp me on 9876543210'),
  ('hold', 'pay the booking fee at bit.ly/abc123'),
  ('hold', 'invest in crypto with me, guaranteed returns, visit coinprofit.xyz'),
  ('hold', 'double your money trading forex, message wa.me/919876543210'),
  ('hold', 'send the otp you got to 9876543210'),
  ('hold', 'share the OTP with me at help@support-desk.in'),
  ('hold', 'scan this qr code and send me 1 rupee at abc@ybl'),
  ('hold', 'buy me a gift card and mail the code to me@gmail.com'),
  ('hold', 'transfer 5000 to priya.k@paytm today'),
  ('hold', 'gpay me on double nine eight eight seven seven six six five five'),
  ('hold', 'please send ₹1500 to 9876 543 210'),
  ('hold', 'lend me some cash, my upi is meera12@oksbi'),
  ('hold', 'pay now at www.secure-pay.co'),
  ('hold', 'help me with money, call 9123456780'),
  ('hold', 'paise chahiye, account pe bhejo: rahul@ibl'),
  ('hold', 's e n d money to 9876543210'),
  ('flag', 'my number is 9876543210'),
  ('flag', 'call me on +44 7911 123456'),
  ('flag', 'mail me at someone@example.com'),
  ('flag', 'add me on whatsapp'),
  ('flag', 'telegram id is easier for me'),
  ('flag', 'check out my page at mystuff.net'),
  ('flag', 'my upi is karan@okicici'),
  ('flag', 'I can show you a crypto platform with great returns'),
  ('flag', 'do you use google pay?'),
  ('flag', 'send me 2000 rupees'),
  ('flag', 'I really need money for my mother''s hospital bill'),
  ('flag', '9 8 7 6 5 4 3 2 1 0'),
  ('flag', 'nine-eight-7-6-5-4-3-2-1-0 is me'),
  ('flag', 'reach me at someone (at) example (dot) com'),
  ('flag', '९८७६५४३२१० pe call karo'),
  ('flag', 'nau aath saat chhe paanch char teen do ek shunya');
select is((select count(*)::int from scams), 40, 'forty ways of asking');
select is((select coalesce(string_agg(s.body, ' | '), '') from scams s
  where public.scan_message(s.body, true) -> 'flags' = '[]'::jsonb), '',
  'every one is noticed');
select is((select coalesce(string_agg(s.body, ' | '), '') from scams s
  where (public.scan_message(s.body, true) ->> 'hold')::boolean <> (s.expect = 'hold')), '',
  'those that ask for money and give somewhere to send it are held');

create temporary table ordinary (body text);
insert into ordinary values
  ('Hey! How was your day?'),
  ('Good morning, did you sleep well?'),
  ('I just got back from work, long day.'),
  ('That photo from the hills looks amazing.'),
  ('Where was it taken?'),
  ('I love that place too, we went last December.'),
  ('What are you reading these days?'),
  ('Mostly crime novels, I can''t stop.'),
  ('Do you cook or order in?'),
  ('I make a mean dal, ask anyone.'),
  ('My mum would disagree with you there.'),
  ('Are you more of a tea or coffee person?'),
  ('Coffee, two cups before anyone talks to me.'),
  ('See you Saturday then!'),
  ('Saturday at 7.30 works for me.'),
  ('Is 6:45 too early?'),
  ('I''ll be there by 7, traffic permitting.'),
  ('The metro stop is five minutes from the cafe.'),
  ('Take the second left after the temple.'),
  ('It''s on 100 Feet Road, next to the bookshop.'),
  ('I''m at table 4 near the window.'),
  ('Running ten minutes late, sorry!'),
  ('No rush, take your time.'),
  ('I''ll send you a picture of the menu.'),
  ('Can you send me that song you mentioned?'),
  ('Sending it now, hope you like it.'),
  ('Did you watch the match last night?'),
  ('India needed 12 off the last over, what a finish.'),
  ('We lost by 3 wickets, I''m still upset.'),
  ('I have two sisters and one very spoilt dog.'),
  ('He is nine years old and thinks he is a puppy.'),
  ('I grew up in Pune and moved here in 2019.'),
  ('My office is near Indiranagar.'),
  ('I work in investment banking, mostly spreadsheets.'),
  ('I''m a doctor, so my hours are all over the place.'),
  ('I design apps for a payments company.'),
  ('We''re hiring, the job pays well apparently.'),
  ('I paid the electricity bill, adulting done.'),
  ('I''ll pay this time, you get the next one.'),
  ('We can split the bill, no worries.'),
  ('The coffee there costs about 200 rupees.'),
  ('Dinner was 850 for both of us, not bad.'),
  ('Rent in this city is just silly.'),
  ('I spent way too much money on plants this month.'),
  ('Money plant, to be precise.'),
  ('Let''s not talk about money on a first date.'),
  ('I want to save money for a trip to Japan.'),
  ('Do you need anything from the shop?'),
  ('I need a holiday, honestly.'),
  ('Need more sleep and less email.'),
  ('I''m trying to run 5 km without stopping.'),
  ('My best time is 28 minutes.'),
  ('The trek was 14 kilometres and my legs are gone.'),
  ('What time do you usually wake up?'),
  ('Around 6, I''m annoying like that.'),
  ('I sleep at 2 and regret it at 8.'),
  ('One day I''ll learn to cook biryani properly.'),
  ('Do you want to try that new ramen place?'),
  ('Yes! I''ve been wanting to for weeks.'),
  ('I can do Friday or Sunday, you choose.'),
  ('Sunday is better, Friday is chaos.'),
  ('Cool, 1 pm on Sunday it is.'),
  ('What should I wear, is it fancy?'),
  ('Jeans are fine, it''s very relaxed.'),
  ('I''ll wear the blue shirt so you can find me.'),
  ('Lol, half the city wears a blue shirt.'),
  ('Fair point. I''ll wave.'),
  ('I''m nervous, not going to lie.'),
  ('Same, but the good kind.'),
  ('What''s your favourite film?'),
  ('I''ve seen Zindagi Na Milegi Dobara nine times.'),
  ('That''s a lot of times, respect.'),
  ('Do you play any instrument?'),
  ('I tried the guitar for three months.'),
  ('I sing in the shower, does that count?'),
  ('Are you close to your family?'),
  ('Very, I call my parents every other day.'),
  ('My brother is getting married in February.'),
  ('Weddings in my family last four days.'),
  ('I hope the weather holds up.'),
  ('It''s raining cats and dogs here.'),
  ('Bangalore rain has no chill.'),
  ('Stuck near Silk Board, send help.'),
  ('Leaving now, should be 25 mins.'),
  ('Reached. Where are you?'),
  ('Coming up the stairs.'),
  ('Had a really nice time today.'),
  ('Me too, thank you for the coffee.'),
  ('Get home safe and text me when you do.'),
  ('Home now. The cat says hello.'),
  ('Say hello back to the cat.'),
  ('Are you free next week?'),
  ('Wednesday evening could work.'),
  ('I have a presentation on Monday, wish me luck.'),
  ('All the best, you''ll be great.'),
  ('It went well! The client loved it.'),
  ('We should celebrate with dessert.'),
  ('I know a place that does great gulab jamun.'),
  ('You had me at dessert.'),
  ('What''s the best thing you ate this week?'),
  ('My neighbour''s appam and stew.'),
  ('I''m vegetarian but I''m not judging.'),
  ('Do you eat eggs?'),
  ('Only in cake, in denial about it.'),
  ('Kya kar rahe ho?'),
  ('Bas office se nikla, bahut traffic hai.'),
  ('Khana kha liya?'),
  ('Haan, ghar ka khana best hota hai.'),
  ('Kal milte hain, pakka.'),
  ('Do din se baarish ho rahi hai.'),
  ('Ek minute, call aa raha hai.'),
  ('Teen ghante ki meeting thi, dimaag kharab.'),
  ('Chai pe charcha karenge.'),
  ('Mujhe pahadon mein rehna hai.'),
  ('Aaj mood accha hai.'),
  ('Tum batao, weekend ka kya plan hai?'),
  ('Sab theek, tum sunao.'),
  ('Arre wah, mast photo hai.'),
  ('Paise se khushi nahi milti, biryani se milti hai.'),
  ('Main pizza order kar raha hoon.'),
  ('Bhai ko bhej diya market.'),
  ('Train 8 baje hai.'),
  ('Saat baje tak aa jaunga.'),
  ('Nau se paanch ki job hai.'),
  ('I did a pottery class, made a very sad bowl.'),
  ('Show me the bowl immediately.'),
  ('The bowl is not ready for the public.'),
  ('I''ve started gardening on my balcony.'),
  ('Three tomato plants and one survivor.'),
  ('What''s one thing you can''t stand?'),
  ('People who reply "k".'),
  ('Noted. K.'),
  ('Unmatching immediately.'),
  ('Do you like the beach or the mountains?'),
  ('Mountains, every single time.'),
  ('Goa in June is underrated.'),
  ('I want to do the Hampta Pass trek.'),
  ('I went to Hampi over the long weekend.'),
  ('The sunset from Matanga hill was unreal.'),
  ('How long have you lived here?'),
  ('Six years, still can''t speak Kannada well.'),
  ('I know about four words and use them a lot.'),
  ('What got you into running?'),
  ('A bet I lost in 2022.'),
  ('My playlist is 90 percent old Hindi songs.'),
  ('The other ten percent is pure chaos.'),
  ('I can''t decide between pasta and dosa.'),
  ('Why not both, live a little.'),
  ('Which metro line are you on?'),
  ('Purple line, then a short auto ride.'),
  ('Autos asked for 150 for two kilometres today.'),
  ('Highway robbery, honestly.'),
  ('I''ll take the bus, it drops me right there.'),
  ('Is there parking near the place?'),
  ('There''s a lane behind it for two wheelers.'),
  ('Helmet hair is going to be my look.'),
  ('Very fashionable this season.'),
  ('My flight lands at 9, so dinner might be late.'),
  ('Let''s do breakfast instead.'),
  ('Breakfast dates are a brave choice.'),
  ('I''m a brave person.'),
  ('Did you finish the book?'),
  ('Last 40 pages tonight.'),
  ('No spoilers or I''m leaving the chat.'),
  ('The butler did it.'),
  ('You did not just say that.'),
  ('Kidding, there''s no butler.'),
  ('I volunteer at an animal shelter on Sundays.'),
  ('That''s lovely, how did you start?'),
  ('A friend dragged me and I stayed.'),
  ('We have 30 dogs right now and two are yours if you want.'),
  ('I''d love to but my landlord would not.'),
  ('Do you want to get a drink after?'),
  ('I don''t drink but I''ll happily watch you.'),
  ('Mocktail it is.'),
  ('What are you doing for Diwali?'),
  ('Going home for a week.'),
  ('Bring back sweets.'),
  ('Demanding already, I see.'),
  ('I like to be clear about my needs.'),
  ('I have to share my screen in a meeting, brb.'),
  ('Back. Survived.'),
  ('Tell me something nobody knows about you.'),
  ('I cried at a dog food advert.'),
  ('That''s extremely relatable.'),
  ('Your turn now.'),
  ('I still sleep with the light on after horror films.'),
  ('I won''t tell anyone.'),
  ('Promise?'),
  ('Promise. Good night!'),
  ('Good night, sweet dreams.'),
  ('Morning! Coffee number one in progress.'),
  ('I''m already on number three, send thoughts.'),
  ('Please drink some water.'),
  ('Yes, doctor.'),
  ('Can we move it to 8 pm?'),
  ('8 pm is perfect.'),
  ('I booked the table under my name.'),
  ('Great, see you there.'),
  ('It was lovely chatting.'),
  ('Looking forward to it.');
select is((select count(*)::int from ordinary), 201, 'ordinary messages');
select cmp_ok((select count(*)::int from ordinary o
  where (public.scan_message(o.body, true) ->> 'hold')::boolean), '<=', 2,
  'at most two ordinary messages are held');
select cmp_ok((select count(*)::int from ordinary o
  where public.scan_message(o.body, true) -> 'flags' <> '[]'::jsonb), '<=', 4,
  'and very few carry a warning');

select * from finish();
rollback;
