-- An owner tells the members affected by a breach at once: in the app, by push,
-- by text and by email where there is an address, whatever the hour and their
-- settings, and what was said is kept and audited.
begin;
select no_plan();
-- An installed server has its own template ids; all of this is rolled back.
update public.notification_templates set dlt_template_id = null
where kind = 'breach_notice' and channel = 'sms';

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
create function pg_temp.call(p_who text, p_sql text) returns jsonb language plpgsql as $$
declare v_out jsonb;
begin
  perform tests.authenticate(current_setting('t.' || p_who)::uuid);
  execute p_sql into v_out;
  perform tests.as_postgres();
  return v_out;
end $$;
create function pg_temp.refused(p_who text, p_sql text, p_code text, p_what text)
returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(current_setting('t.' || p_who)::uuid);
  v_out := throws_ok(p_sql, 'P0001', p_code, p_what);
  perform tests.as_postgres();
  return v_out;
end $$;
-- The notices of one kind a member has for one notice.
create function pg_temp.rows(p_notice uuid, p_channel text) returns bigint language sql as $$
  select count(*) from public.notifications n
  where n.kind = 'breach_notice' and n.payload ->> 'notice_id' = p_notice::text
    and n.channel::text = p_channel;
$$;

-- Only the members made here, so that counts are exact.
delete from public.notifications where true;
delete from public.private_details where true;
update public.app_config set value = '{"name": "Priya", "email": "privacy@mila.test"}'
where key = 'privacy_contact';

select set_config('t.owner', tests.create_staff('owner@t930.test', 'owner')::text, true);
select set_config('t.safety', tests.create_staff('safety@t930.test', 'safety')::text, true);
select set_config('t.asha', tests.create_member('919800009301', 'active')::text, true);
select set_config('t.ravi', tests.create_member('919800009302', 'banned', 'man')::text, true);
-- Never agreed to the current notice, and asked for the account to go.
select set_config('t.gone', tests.create_member('919800009303', 'deleted', 'man', 'blr', false)::text, true);
update public.private_details set email = 'Asha@Example.test' where user_id = pg_temp.t('asha');
-- Asha switched off what can be switched off, and has a phone that takes push.
update public.notification_settings set reminders = false, events = false
where user_id = pg_temp.t('asha');
insert into public.devices (user_id, fcm_token, platform)
values (pg_temp.t('asha'), 'token-930', 'android');

select pg_temp.refused('safety', 'select public.admin_breach_preview()', 'not_allowed',
  'only an owner looks');
select pg_temp.refused('asha',
  $$ select public.admin_breach_send('About your data', repeat('x', 60)) $$,
  'not_allowed', 'and only an owner sends');

select set_config('t.preview', pg_temp.call('owner', 'select public.admin_breach_preview()')::text, true);
select is(current_setting('t.preview')::jsonb -> 'members', '3'::jsonb,
  'everyone: banned and deleted too, as what they gave is still held');
select is(current_setting('t.preview')::jsonb -> 'emails', '1'::jsonb, 'one has an address');
select is(current_setting('t.preview')::jsonb -> 'devices', '1'::jsonb, 'one phone takes push');
select is(current_setting('t.preview')::jsonb -> 'sms_template', 'false'::jsonb,
  'and it says the text has no template yet');

-- A list as it might be pasted.
select set_config('t.listed', pg_temp.call('owner', $$ select public.admin_breach_preview(
  array['98000 09301', '+91 98000-09302,', 'ASHA@example.test', '', 'nobody@example.test']) $$)::text, true);
select is(current_setting('t.listed')::jsonb -> 'members', '2'::jsonb,
  'numbers with or without +91 and addresses in any case, each member once');
select is(current_setting('t.listed')::jsonb -> 'unmatched', '["nobody@example.test"]'::jsonb,
  'and what matched nobody is said');
select is(pg_temp.call('owner', format('select public.admin_breach_preview(array[%L])',
  current_setting('t.gone'))) -> 'members', '1'::jsonb, 'an account id works');

select pg_temp.refused('owner', $$ select public.admin_breach_send('Hi', repeat('x', 60)) $$,
  'bad_subject', 'a title is needed');
select pg_temp.refused('owner', $$ select public.admin_breach_send('About your data', 'short') $$,
  'bad_message', 'and something to say');
select pg_temp.refused('owner',
  $$ select public.admin_breach_send('About your data', repeat('म', 1000)) $$,
  'bad_message', 'no more than a push can carry');
select pg_temp.refused('owner',
  $$ select public.admin_breach_send('About your data', repeat('x', 60), array['nobody@x.test']) $$,
  'nobody', 'a list that names nobody sends nothing');

select set_config('t.sent', pg_temp.call('owner', $$ select public.admin_breach_send(
  'About your data', E'On 2 March someone read {names} from our server.\nChange nothing; watch for calls.') $$)::text, true);
select set_config('t.notice', current_setting('t.sent')::jsonb ->> 'id', true);
select is(current_setting('t.sent')::jsonb - 'id',
  '{"members": 3, "texts": 3, "emails": 1}'::jsonb, 'says what was queued');
select is(pg_temp.rows(pg_temp.t('notice'), 'push'), 3::bigint, 'in every member''s app');
select is(pg_temp.rows(pg_temp.t('notice'), 'sms'), 3::bigint, 'a text to every member');
select is(pg_temp.rows(pg_temp.t('notice'), 'email'), 1::bigint, 'an email where there is an address');
select is(
  (select count(*) from public.notifications where kind <> 'breach_notice'
     and user_id in (pg_temp.t('asha'), pg_temp.t('ravi'), pg_temp.t('gone'))), 0::bigint,
  'no second text stands in for the push');
select is(
  (select count(*) from public.notifications n where n.kind = 'breach_notice'
     and n.channel <> 'email' and n.scheduled_for > now()), 0::bigint,
  'the app and the texts do not wait for the morning');

-- What the member reads.
select set_config('t.list', pg_temp.call('asha', 'select public.get_notifications()')::text, true);
select is(current_setting('t.list')::jsonb #>> '{0,title}', 'About your data', 'the title');
select is(current_setting('t.list')::jsonb #>> '{0,body}',
  E'On 2 March someone read {names} from our server.\nChange nothing; watch for calls.\n\nQuestions: privacy@mila.test',
  'the whole message as typed, with whom to ask');
select is(current_setting('t.list')::jsonb #>> '{0,route}', '/you/updates', 'stays in Updates');

-- What the senders are handed.
update public.notification_templates set dlt_template_id = 'dlt-breach'
where kind = 'breach_notice' and channel = 'sms';
create temp table claimed as select public.claim_push(500) as jobs;
select is(
  (select count(*) from claimed, jsonb_array_elements(jobs) j
   where j ->> 'kind' = 'breach_notice' and j ->> 'channel' = 'sms'
     and j #>> '{sms,template_id}' = 'dlt-breach' and j #>> '{sms,phone}' like '+91%'),
  3::bigint, 'the sender gets each number and the template');
select is(
  (select j #>> '{devices,0,token}' from claimed, jsonb_array_elements(jobs) j
   where j ->> 'channel' = 'push' and j ->> 'user_id' = current_setting('t.asha')),
  'token-930', 'and the phone');
select is((select public.claim_emails(100) -> 0 ->> 'email'), 'Asha@Example.test',
  'the email goes to the address given');

-- The text fails, the vendor being down.
update public.notifications set sent_at = now(), error = 'sms_failed'
where kind = 'breach_notice' and channel = 'sms' and user_id = pg_temp.t('ravi');
update public.notifications set sent_at = now()
where kind = 'breach_notice' and channel = 'sms' and user_id <> pg_temp.t('ravi');
select set_config('t.past', pg_temp.call('owner', 'select public.admin_breach_notices()')::text, true);
select is(current_setting('t.past')::jsonb #> '{0,delivery,sms}',
  '{"sent": 2, "failed": 1, "waiting": 0, "why": ["sms_failed"]}'::jsonb, 'how far it got');
select is(current_setting('t.past')::jsonb #>> '{0,by}', 'owner@t930.test', 'and who sent it');
select pg_temp.refused('safety', 'select public.admin_breach_notices()', 'not_allowed',
  'owners only');

select is(pg_temp.call('owner', format('select to_jsonb(public.admin_breach_retry(%L))',
  current_setting('t.notice'))), '1'::jsonb, 'the failed one is tried again');
select is(
  (select count(*) from public.notifications where kind = 'breach_notice' and channel = 'sms'
     and sent_at is null), 1::bigint, 'and only that one');

select pg_temp.refused('owner', $$ select public.admin_breach_send(
  'About your data', E'On 2 March someone read {names} from our server.\nChange nothing; watch for calls.') $$,
  'already_sent', 'a double press sends nothing twice');

select is(
  (select a.meta - 'message' from public.audit_log a
   where a.action = 'breach_notice_sent' and a.target_id = current_setting('t.notice')),
  '{"subject": "About your data", "everyone": true, "members": 3, "texts": 3, "emails": 1}'::jsonb,
  'the audit log has who was told what');
select is(
  (select a.actor_id from public.audit_log a
   where a.action = 'breach_notice_sent' and a.target_id = current_setting('t.notice')),
  pg_temp.t('owner'), 'by name');

-- A thousand emails don't shut out everything else.
select ok(
  (select max(n.scheduled_for) from public.notifications n
   where n.kind = 'breach_notice' and n.channel = 'email') <= now(),
  'the first fifteen emails go at once');

select * from finish();
rollback;
