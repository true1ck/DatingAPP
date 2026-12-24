-- The support desk from both sides: who may answer what, what became of a
-- reply, and a member's own thread of messages.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

create function pg_temp.keep(p_name text, p_id uuid) returns void language sql as $$
  select set_config('t.' || p_name, p_id::text, true);
$$;

create function pg_temp.call(p_who text, p_sql text) returns jsonb language plpgsql as $$
declare v_result jsonb;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  execute p_sql into v_result;
  perform tests.as_postgres();
  return v_result;
end $$;

create function pg_temp.run(p_who text, p_sql text) returns void language plpgsql as $$
begin
  perform tests.authenticate(pg_temp.t(p_who));
  execute p_sql;
  perform tests.as_postgres();
end $$;

create function pg_temp.refused(p_who text, p_sql text, p_code text, p_what text)
returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  v_out := throws_ok(p_sql, 'P0001', p_code, p_what);
  perform tests.as_postgres();
  return v_out;
end $$;

create function pg_temp.request(p_reference text) returns uuid language sql as $$
  select id from public.support_requests where reference = p_reference;
$$;

-- What the staff queue shows the person for one reference, or null.
create function pg_temp.queued(p_who text, p_reference text) returns jsonb language sql as $$
  select x from jsonb_array_elements(
    pg_temp.call(p_who, 'select public.admin_support_queue()')) x
  where x ->> 'reference' = p_reference;
$$;

create function pg_temp.write(p_who text, p_name text, p_topic text, p_text text)
returns void language plpgsql as $$
begin
  perform set_config('t.' || p_name, pg_temp.call(p_who,
    format('select public.contact_support(%L, %L)', p_topic, p_text)) ->> 'reference', true);
end $$;

create function pg_temp.ref(p_name text) returns text language sql as $$
  select current_setting('t.' || p_name);
$$;

grant execute on function pg_temp.t(text), pg_temp.ref(text) to authenticated;

select pg_temp.keep('support', tests.create_staff('sup242@test.invalid', 'support'));
select pg_temp.keep('support2', tests.create_staff('sup242b@test.invalid', 'support'));
select pg_temp.keep('safety', tests.create_staff('saf242@test.invalid', 'safety'));
select pg_temp.keep('reviewer', tests.create_staff('rev242@test.invalid', 'reviewer'));
select pg_temp.keep('asha', tests.create_member('+919724200001', 'active'));
select pg_temp.keep('ravi', tests.create_member('+919724200002', 'active'));
update public.private_details set email = null where user_id = pg_temp.t('asha');
update public.private_details set email = 'ravi242@test.invalid' where user_id = pg_temp.t('ravi');

select pg_temp.write('asha', 'h', 'help', 'My photos will not upload at all.');
select pg_temp.write('ravi', 's', 'safety', 'Someone followed me after a date.');
select pg_temp.write('ravi', 'g', 'grievance', 'I want my complaint looked into.');

select ok((select payload ->> 'text' not like '%email%' from public.notifications
  where user_id = pg_temp.t('asha') and kind = 'staff_message' and channel = 'push'),
  'no email is promised to someone without one');
select ok((select payload ->> 'text' like '%or by email%' from public.notifications
  where user_id = pg_temp.t('ravi') and kind = 'staff_message' and channel = 'push' limit 1),
  'and it is to someone with one');

---------------------------------------------------------------------------
-- Who answers what
---------------------------------------------------------------------------
select ok(pg_temp.queued('safety', pg_temp.ref('s')) is not null, 'safety see safety messages');
select is(pg_temp.queued('safety', pg_temp.ref('h')), null, 'and not the others');
select pg_temp.refused('safety', format(
  'select to_jsonb(public.admin_support_reply(%L, ''Hello there.''))',
  pg_temp.request(pg_temp.ref('h'))), 'not_allowed', 'nor answer them');
select pg_temp.refused('reviewer', 'select public.admin_support_queue()', 'not_allowed',
  'reviewers have no part in support');
select is((select q ->> 'count' from jsonb_array_elements(
    pg_temp.call('safety', 'select public.admin_home()') -> 'queues') q
  where q ->> 'key' = 'support' or q ->> 'queue' = 'support'), '1',
  'their home page counts what is theirs');

---------------------------------------------------------------------------
-- Not two at once
---------------------------------------------------------------------------
select pg_temp.run('support', format('select public.admin_claim(''support'', %L)',
  pg_temp.request(pg_temp.ref('h'))));
select pg_temp.refused('support2', format(
  'select to_jsonb(public.admin_support_reply(%L, ''Try again now.''))',
  pg_temp.request(pg_temp.ref('h'))), 'already_claimed', 'a colleague has it');
select pg_temp.run('support', format(
  'select public.admin_support_reply(%L, ''Which phone are you using?'', false, 0)',
  pg_temp.request(pg_temp.ref('h'))));
select pg_temp.refused('support2', format(
  'select to_jsonb(public.admin_support_reply(%L, ''Try again now.'', false, 0))',
  pg_temp.request(pg_temp.ref('h'))), 'replied_meanwhile',
  'a reply written without seeing the last one is held back');

---------------------------------------------------------------------------
-- Whether it arrived
---------------------------------------------------------------------------
select is(pg_temp.queued('support', pg_temp.ref('h')) #>> '{replies,0,delivery,push}',
  'waiting', 'not sent yet');
update public.notifications set sent_at = now(), error = 'no_device'
where user_id = pg_temp.t('asha') and kind = 'staff_message' and channel = 'push';
select is(pg_temp.queued('support', pg_temp.ref('h')) #>> '{replies,0,delivery,push}',
  'no_phone', 'no phone to send it to');

---------------------------------------------------------------------------
-- The member's side
---------------------------------------------------------------------------
select is((pg_temp.call('asha', 'select public.get_support_threads()') -> 0)
    - 'created_at' - 'messages',
  jsonb_build_object('reference', pg_temp.ref('h'), 'topic', 'help', 'status', 'open'),
  'a member sees their own threads');
select is((select string_agg((m ->> 'from') || ':' || (m ->> 'body'), ' | ')
    from jsonb_array_elements(pg_temp.call('asha',
      'select public.get_support_threads()') #> '{0,messages}') m),
  'you:My photos will not upload at all. | mila:Which phone are you using?',
  'with both sides in order');
select is(jsonb_array_length(pg_temp.call('ravi', 'select public.get_support_threads()')), 2,
  'and nobody else''s');
select pg_temp.refused('ravi', format(
  'select public.reply_support(%L, ''Mine now.'')', pg_temp.ref('h')), 'not_found',
  'nor can they add to another''s');
select pg_temp.refused('asha', format('select public.reply_support(%L, ''  '')',
  pg_temp.ref('h')), 'too_short', 'an empty answer is refused');

select is(pg_temp.call('asha', format('select public.reply_support(%L, %L)',
  lower(pg_temp.ref('h')), 'An old Android one.')) #>> '{messages,2,from}', 'you',
  'they answer');
select is(pg_temp.queued('support', pg_temp.ref('h')) #>> '{replies,1,from}', 'member',
  'staff see the answer');
select isnt(pg_temp.queued('support', pg_temp.ref('h')) ->> 'respond_by', null,
  'and it is waiting again, with a time');
select pg_temp.refused('support', format(
  'select to_jsonb(public.admin_support_reply(%L, ''Thanks.'', false, 1))',
  pg_temp.request(pg_temp.ref('h'))), 'replied_meanwhile',
  'the member''s answer counts too');

-- A closed one comes back.
select pg_temp.run('support', format(
  'select public.admin_support_reply(%L, ''Update the app, please.'', true, 2)',
  pg_temp.request(pg_temp.ref('h'))));
select is(pg_temp.queued('support', pg_temp.ref('h')), null, 'closed');
select pg_temp.run('asha', format(
  'select public.reply_support(%L, ''It still does not work.'')', pg_temp.ref('h')));
select is(pg_temp.queued('support', pg_temp.ref('h')) ->> 'status', 'open',
  'an answer opens it again');

-- A safety thread raises its alert again.
select pg_temp.run('safety', format(
  'select public.admin_support_reply(%L, ''We are on it.'')',
  pg_temp.request(pg_temp.ref('s'))));
select is((select count(*)::int from public.ops_alerts where kind = 'support_safety'
  and resolved_at is null), 0, 'answering clears the alert');
select pg_temp.run('ravi', format(
  'select public.reply_support(%L, ''He is outside now.'')', pg_temp.ref('s')));
select is((select count(*)::int from public.ops_alerts where kind = 'support_safety'
  and resolved_at is null), 1, 'and a new message raises it again');

---------------------------------------------------------------------------
-- Closing without a reply
---------------------------------------------------------------------------
select pg_temp.refused('support', format(
  'select to_jsonb(public.admin_support_close(%L, ''Sent twice.''))',
  pg_temp.request(pg_temp.ref('g'))), 'reply_needed', 'a grievance has to be answered');
select pg_temp.run('support', format(
  'select public.admin_support_close(%L, ''A thank-you only.'')',
  pg_temp.request(pg_temp.ref('h'))));
select is((select x ->> 'close_note' from jsonb_array_elements(pg_temp.call('support',
    'select public.admin_support_closed()')) x where x ->> 'reference' = pg_temp.ref('h')),
  'A thank-you only.', 'closed messages can be read again');

---------------------------------------------------------------------------
-- An appeal made on an old thread
---------------------------------------------------------------------------
update public.support_requests set created_at = now() - interval '2 days'
where reference = pg_temp.ref('h');
update public.profiles set suspended_at = now() - interval '1 day' where id = pg_temp.t('asha');
select is(pg_temp.queued('safety', pg_temp.ref('h')), null, 'from before: not safety''s');
select pg_temp.run('asha', format(
  'select public.reply_support(%L, ''Why am I suspended?'')', pg_temp.ref('h')));
select ok(pg_temp.queued('safety', pg_temp.ref('h')) is not null,
  'what a suspended member writes reaches safety, on whichever thread');
select is((select a #>> '{replies,-1,from}' from jsonb_array_elements(pg_temp.call('safety',
    'select public.admin_restricted_members()')) x, jsonb_array_elements(x -> 'appeals') a
  where x ->> 'user_id' = pg_temp.t('asha')::text and a ->> 'reference' = pg_temp.ref('h')),
  'member', 'and is listed with the appeals');

select ok(public.export_data(pg_temp.t('asha')) #>> '{messages_to_support,0,your_later_messages,0,text}'
  = 'An old Android one.', 'their copy holds what they added');

select * from finish();
rollback;
