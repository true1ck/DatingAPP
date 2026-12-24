-- A reviewer's "send to safety" is told as theirs, with the person the messages
-- were written to; safety can open a report again; the reviewer hears the end.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
create function pg_temp.call(p_who text, p_sql text) returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(current_setting('t.' || p_who)::uuid);
  begin
    execute p_sql into v_out;
  exception when sqlstate 'P0001' then
    get stacked diagnostics v_out = message_text;
  end;
  perform tests.as_postgres();
  return v_out;
end $$;
create function pg_temp.report(p_id uuid) returns jsonb language sql as $$
  select pg_temp.call('safety', format('select public.admin_report(%L)', p_id))::jsonb;
$$;
create function pg_temp.sent() returns jsonb language sql as $$
  select pg_temp.call('reviewer', 'select public.admin_sent_to_safety()')::jsonb;
$$;

select set_config('t.safety', tests.create_staff('safety@t832.test', 'safety')::text, true);
select set_config('t.reviewer', tests.create_staff('reviewer@t832.test', 'reviewer')::text, true);
select set_config('t.support', tests.create_staff('support@t832.test', 'support')::text, true);
select set_config('t.asha', tests.create_member('919800008321', 'active', 'woman')::text, true);
select set_config('t.vikram', tests.create_member('919800008322', 'active', 'man')::text, true);
select set_config('t.farida', tests.create_member('919800008323', 'profile_submitted')::text, true);
update public.profiles set first_name = 'Asha' where id = pg_temp.t('asha');
update public.profiles set first_name = 'Vikram' where id = pg_temp.t('vikram');
update public.profiles set first_name = 'Farida', profile_submitted_at = now()
where id = pg_temp.t('farida');
select set_config('t.intro', tests.create_intro(pg_temp.t('asha'), pg_temp.t('vikram'),
  'mutual')::text, true);
select tests.create_date(pg_temp.t('intro'));
select set_config('t.chat', (select c.id::text from public.conversations c
  where c.a_id in (pg_temp.t('asha'), pg_temp.t('vikram'))), true);
insert into public.messages (id, conversation_id, sender_id, body, held)
values ('00000000-0000-4000-8000-000000000832', pg_temp.t('chat'), pg_temp.t('vikram'),
  'Send me money on this UPI id', true);
with q as (
  insert into public.moderation_queue (item_type, item_id, user_id, reason)
  values ('message', '00000000-0000-4000-8000-000000000832', pg_temp.t('vikram'), 'chat_hold')
  returning id)
select set_config('t.queued', id::text, true) from q;

---------------------------------------------------------------------------
-- From a held message
---------------------------------------------------------------------------
select set_config('t.scam', pg_temp.call('reviewer', format(
  'select public.admin_moderate_to_safety(%L, ''scam'', ''Asks her for money'')',
  pg_temp.t('queued')))::jsonb ->> 'report_id', true);
select is(pg_temp.report(pg_temp.t('scam')) #>> '{raised_by_staff,by}', 'reviewer@t832.test',
  'raised by a reviewer, not automatically');
select is((select x #>> '{queue_ids,0}' from jsonb_array_elements(pg_temp.sent()) x
  where x ->> 'report_id' = current_setting('t.scam')), current_setting('t.queued'),
  'listed with the item it came from');
select is(pg_temp.report(pg_temp.t('scam')) #>> '{other_person,first_name}', 'Asha',
  'the one the message was written to is named');
select is(pg_temp.report(pg_temp.t('scam')) #>> '{other_person,phone_e164}', '+919800008321',
  'with the number to ring');
select is((select x #>> '{raised_by_staff,by}' from jsonb_array_elements(pg_temp.call('safety',
  'select public.admin_safety_queue()')::jsonb) x where x ->> 'id' = current_setting('t.scam')),
  'reviewer@t832.test', 'the queue says so too');

-- One the server raised, to which a reviewer only added, stays the server's.
insert into public.reports (reported_id, context_type, context_id, category, details, priority,
  created_at)
values (pg_temp.t('asha'), 'profile', pg_temp.t('asha'), 'fake', 'Raised by itself', 'p2',
  now() - interval '1 hour');
select is((select public.report_raised_by_staff(r) from public.reports r
  where r.reported_id = pg_temp.t('asha')), null, 'an automatic one is not a reviewer''s');

---------------------------------------------------------------------------
-- From a profile, dismissed by mistake and opened again
---------------------------------------------------------------------------
select set_config('t.age', pg_temp.call('reviewer', format(
  'select public.admin_review_flag(%L, ''underage'', ''May be under age'')',
  pg_temp.t('farida')))::jsonb ->> 'report_id', true);
select is(pg_temp.report(pg_temp.t('age')) #>> '{raised_by_staff,by}', 'reviewer@t832.test',
  'a flagged profile is the reviewer''s');
select is((select x ->> 'open' from jsonb_array_elements(pg_temp.sent()) x
  where x ->> 'report_id' = current_setting('t.age')), 'true', 'the reviewer sees it waiting');

select is(pg_temp.call('safety', format(
  'select public.admin_report_reopen(%L, ''Too early'')', pg_temp.t('age'))), 'not_closed',
  'an open report is not reopened');
select pg_temp.call('safety', format(
  'select public.admin_report_action(%L, ''dismiss'', ''Pressed by mistake'')', pg_temp.t('age')));
select is((select x ->> 'decision' || ' by ' || (x ->> 'decided_by')
  from jsonb_array_elements(pg_temp.sent()) x where x ->> 'report_id' = current_setting('t.age')),
  'dismiss by safety@t832.test', 'the reviewer sees what safety decided');
select ok((select not (x ? 'note') and x::text !~ 'mistake'
  from jsonb_array_elements(pg_temp.sent()) x where x ->> 'report_id' = current_setting('t.age')),
  'the decision, not safety''s note');

select is(pg_temp.call('reviewer', format(
  'select public.admin_report_reopen(%L, ''Not dismissed'')', pg_temp.t('age'))), 'not_allowed',
  'only safety reopens');
select is(pg_temp.call('safety', format(
  'select public.admin_report_reopen(%L, ''no'')', pg_temp.t('age'))), 'note_required', 'say why');
select is(pg_temp.call('safety', format(
  'select public.admin_report_reopen(%L, ''Dismissed by mistake'')', pg_temp.t('age')))::jsonb
  ->> 'status', 'in_review', 'safety opens it again');
select is((select status::text || ' ' || (resolved_at is null)::text || ' '
  || (assigned_to = pg_temp.t('safety'))::text from public.reports where id = pg_temp.t('age')),
  'in_review true true', 'open, and theirs');
select matches((select text from public.report_notes where report_id = pg_temp.t('age')),
  'Reopened: Dismissed by mistake.*dismiss: Pressed by mistake', 'with what it had been');
select is(pg_temp.call('reviewer', format(
  'select public.admin_review_profile(%L, ''approve'')', pg_temp.t('farida'))), 'with_safety',
  'and the profile waits for safety again');

-- A claim about who turned up moved money: it stays decided.
with r as (
  insert into public.reports (reporter_id, reported_id, context_type, category, status,
    resolution, resolved_at, priority)
  values (pg_temp.t('asha'), pg_temp.t('vikram'), 'date', 'no_show', 'actioned',
    'no_show uphold: Heard both', now(), 'p2') returning id)
select set_config('t.noshow', id::text, true) from r;
select is(pg_temp.call('safety', format(
  'select public.admin_report_reopen(%L, ''Try again'')', pg_temp.t('noshow'))),
  'final_decision', 'a no-show decision is not reopened');

select ok(not has_function_privilege('authenticated', 'public.report_other_person(public.reports)',
  'execute'), 'who a report is about is read only through the safety pages');

select * from finish();
rollback;
