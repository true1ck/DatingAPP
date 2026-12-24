begin;
select plan(11);

select set_config('t.reviewer', tests.create_staff('reviewer@t805.test', 'reviewer')::text, true);
select set_config('t.support', tests.create_staff('support@t805.test', 'support')::text, true);
select set_config('t.asha', tests.create_member('919800008051', 'active')::text, true);
select set_config('t.ravi', tests.create_member('919800008052', 'active')::text, true);
select set_config('t.intro', tests.create_intro(current_setting('t.asha')::uuid,
  current_setting('t.ravi')::uuid, 'mutual')::text, true);

select tests.create_date(current_setting('t.intro')::uuid);
select set_config('t.chat', (select c.id::text from public.conversations c
  where c.a_id in (current_setting('t.asha')::uuid, current_setting('t.ravi')::uuid)), true);
insert into public.messages (id, conversation_id, sender_id, body, held)
values ('00000000-0000-4000-8000-000000000805', current_setting('t.chat')::uuid,
  current_setting('t.ravi')::uuid, 'Send me money on this UPI id', true);
with q as (
  insert into public.moderation_queue (item_type, item_id, user_id, reason)
  values ('message', '00000000-0000-4000-8000-000000000805',
    current_setting('t.ravi')::uuid, 'chat_hold') returning id)
select set_config('t.queued', id::text, true) from q;

-- An approved answer, then edited.
insert into public.profile_prompts (id, user_id, prompt_id, answer, position, moderation)
select '00000000-0000-4000-8000-000000000806', current_setting('t.asha')::uuid, p.id,
  'Long walks by the lake', 0, 'approved' from public.prompts p order by p.id limit 1
on conflict (user_id, position) do update set id = excluded.id, answer = excluded.answer,
  prompt_id = excluded.prompt_id, moderation = 'approved';
update public.profile_prompts set answer = 'Ask me about my investments', moderation = 'pending'
where user_id = current_setting('t.asha')::uuid and position = 0;
with q as (
  insert into public.moderation_queue (item_type, item_id, user_id, reason)
  select 'prompt', pp.id, pp.user_id, 'edited' from public.profile_prompts pp
  where pp.user_id = current_setting('t.asha')::uuid and pp.position = 0 returning id)
select set_config('t.edit', id::text, true) from q;

select tests.authenticate(current_setting('t.support')::uuid);
select throws_ok($$ select public.admin_moderate_to_safety(current_setting('t.queued')::uuid,
  'scam', 'Asks for money') $$, 'P0001', 'not_allowed', 'for reviewers');

select tests.authenticate(current_setting('t.reviewer')::uuid);
select is(public.admin_moderation_extras() #>> array[current_setting('t.edit'), 'previous',
  'answer'], 'Long walks by the lake', 'an edit shows what it said before');
select ok(public.admin_moderation_extras() #>> array[current_setting('t.edit'), 'question']
  is not null, 'and the question it answers');
select lives_ok($$ select public.admin_moderate_to_safety(current_setting('t.queued')::uuid,
  'scam', 'Asks for money') $$, 'a held message goes to safety');
select lives_ok($$ select public.admin_moderate_to_safety(current_setting('t.edit')::uuid,
  'scam', 'Reads like a pitch') $$, 'and so does an answer');
select throws_ok($$ select public.admin_moderate(current_setting('t.edit')::uuid, 'approve') $$,
  'P0001', 'with_safety', 'which then waits for them');
select is(public.admin_moderation_extras() #>> array[current_setting('t.edit'), 'safety'],
  'open', 'and says so');

select tests.as_postgres();
select is((select r.context_type || ' ' || r.priority::text from public.reports r
  where r.reported_id = current_setting('t.ravi')::uuid and r.reporter_id is null),
  'chat p1', 'one report about the chat');
select ok((select e.messages @> '[{"body": "Send me money on this UPI id"}]'
  from public.report_evidence e join public.reports r on r.id = e.report_id
  where r.reported_id = current_setting('t.ravi')::uuid), 'with the message copied');
select is((select status::text from public.moderation_queue
  where id = current_setting('t.queued')::uuid), 'rejected', 'and the message stays undelivered');
select is((select moderation::text from public.profile_prompts
  where user_id = current_setting('t.asha')::uuid and position = 0), 'pending',
  'the answer is neither shown nor refused');

select * from finish();
rollback;
