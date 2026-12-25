-- WP9: the copy of your data, deletion, restore, erasure, a year of silence,
-- consent choices and the support inbox.
begin;
select no_plan();
-- An installed server has its own address set; all of this is rolled back.
update public.app_config set value = 'null' where key = 'api_url';

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
create function pg_temp.call(p_user uuid, p_sql text) returns jsonb language plpgsql as $$
declare v_result jsonb;
begin
  perform tests.authenticate(p_user);
  execute p_sql into v_result;
  perform tests.as_postgres();
  return v_result;
end $$;

create function pg_temp.run(p_user uuid, p_sql text) returns void language plpgsql as $$
begin
  perform tests.authenticate(p_user);
  execute p_sql;
  perform tests.as_postgres();
end $$;

create function pg_temp.refused(p_user uuid, p_sql text, p_code text, p_what text)
returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(p_user);
  v_out := throws_ok(p_sql, 'P0001', p_code, p_what);
  perform tests.as_postgres();
  return v_out;
end $$;

create function pg_temp.v(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

create function pg_temp.keep(p_name text, p_id uuid) returns void language sql as $$
  select set_config('t.' || p_name, p_id::text, true);
$$;

create function pg_temp.member(
  p_name text, p_phone text, p_first text, p_gender public.gender
) returns uuid language plpgsql as $$
declare v_id uuid := tests.create_member(p_phone, 'active', p_gender);
begin
  update public.profiles set first_name = p_first, job_title = p_first || ' Works',
    company = p_first || ' Company', education = p_first || ' College',
    area_id = (select id from public.areas where city_code = 'blr' and name = 'Indiranagar'),
    interested_in = array['man', 'woman']::public.gender[], intent = 'serious'
  where id = v_id;
  update public.private_details set email = lower(p_first) || '@example.test',
    legal_name = p_first || ' Legalname', doc_last4 = '4321',
    phone_e164 = p_phone where user_id = v_id;
  perform pg_temp.keep(p_name, v_id);
  return v_id;
end $$;

select pg_temp.member('a', '+919100060001', 'Zelphine', 'woman');
select pg_temp.member('b', '+919100060002', 'Bartholomew', 'man');
select pg_temp.member('c', '+919100060003', 'Chidambar', 'man');
select pg_temp.keep('owner', tests.create_staff('owner@privacy.test', 'owner'));
select pg_temp.keep('support', tests.create_staff('support@privacy.test', 'support'));
select pg_temp.keep('reviewer', tests.create_staff('reviewer@privacy.test', 'reviewer'));

---------------------------------------------------------------------------
-- A life in the app for A, touching every table that can name a member
---------------------------------------------------------------------------
do $$
declare
  a uuid := pg_temp.v('a');
  b uuid := pg_temp.v('b');
  c uuid := pg_temp.v('c');
  v_partner uuid;
  v_event uuid;
  v_run uuid;
  v_venue uuid;
  v_slot uuid;
  v_intro uuid;
  v_date uuid;
  v_chat uuid;
  v_message uuid;
  v_report uuid;
  v_payment uuid;
  v_request uuid;
  v_waiting uuid;
begin
  insert into public.verifications (user_id, provider, provider_ref, status, doc_kind, dob)
  values (a, 'manual', 'ref-zel', 'passed', 'aadhaar', date '1997-05-01');
  insert into public.photos (user_id, storage_path, position, moderation)
  values (a, a || '/checked/one.jpg', 0, 'approved'),
         (b, b || '/checked/barty.jpg', 0, 'approved');
  perform public.mark_photos_checked(a);
  insert into public.selfie_checks (user_id, reason, due_by, done_at, passed)
  values (a, 'yearly', now(), now(), true);
  insert into public.date_cancellations (user_id, date_id, late)
  values (a, gen_random_uuid(), true);
  insert into public.profile_prompts (user_id, prompt_id, answer, position, moderation)
  select a, id, 'zel-prompt-answer', 1, 'approved' from public.prompts order by sort limit 1;
  insert into public.profile_prompts (user_id, prompt_id, answer, position, moderation)
  select b, id, 'barty-prompt-answer', 1, 'approved' from public.prompts order by sort limit 1;
  insert into public.held_profile_text (user_id, job_title) values (a, 'zel-old-title');
  insert into public.interview_answers (user_id, question_id, choice_ids)
  values (a, 'marriage_timeline', array['1_2y']);
  insert into public.preferences (user_id, attribute, importance, value)
  values (a, 'age', 'nice', '{"min": 27, "max": 34}');
  insert into public.consents (user_id, purpose, notice_version, granted)
  values (a, 'analytics', 'v1', true);
  insert into public.devices (user_id, fcm_token, platform, app_version)
  values (a, 'zel-push-token-' || repeat('x', 30), 'android', '1.0.0');

  insert into public.partners (name, kind, city_code, contact_email, share_months)
  values ('Reading Circle', 'community', 'blr', 'host@privacy.test', 6)
  returning id into v_partner;
  insert into public.events (partner_id, city_code, title, starts_at, ends_at, capacity,
    approved_at, submitted_at)
  values (v_partner, 'blr', 'Poetry night', now() + interval '10 days',
    now() + interval '10 days 2 hours', 20, now(), now())
  returning id into v_event;
  insert into public.partner_codes (code, partner_id, event_id) values ('POEMS', v_partner, v_event);
  insert into public.partner_members (user_id, partner_id, code, share_until)
  values (a, v_partner, 'POEMS', now() + interval '6 months');
  insert into public.event_rsvps (event_id, user_id, status) values
    (v_event, a, 'going'), (v_event, b, 'going');
  insert into public.event_picks (event_id, picker_id, picked_id) values
    (v_event, a, b), (v_event, b, a);

  insert into public.match_runs (city_code, kind, params, status)
  values ('blr', 'weekly', '{}', 'sent') returning id into v_run;
  insert into public.match_run_pool (run_id, user_id) values (v_run, a), (v_run, b);
  insert into public.pair_scores (run_id, a_id, b_id, score_ab, score_ba, mutual, final, parts)
  values (v_run, least(a, b), greatest(a, b), 0.8, 0.7, 0.75, 0.75, '{}');
  insert into public.drop_views (user_id, run_id) values (a, v_run);

  insert into public.venues (name, city_code, area_id, address)
  select 'Kettle Cafe', 'blr', id, '9 Test Road' from public.areas
  where city_code = 'blr' and name = 'Indiranagar' returning id into v_venue;
  insert into public.venue_slots (venue_id, starts_at, capacity)
  values (v_venue, now() - interval '3 days', 5) returning id into v_slot;
  v_intro := tests.create_intro(a, b, 'mutual');
  update public.introductions set mutual_at = now(), note_for_a = 'Bartholomew likes hills',
    note_for_b = 'Zelphine likes rivers' where id = v_intro;
  insert into public.intro_responses (intro_id, user_id, kind, target_type, note,
    note_moderation) values
    (v_intro, a, 'yes', 'photo', 'zel-note-text', 'approved'),
    (v_intro, b, 'yes', 'photo', 'barty-note-text', 'approved');
  insert into public.dates (intro_id, offered_slot_ids, mutual_at, book_by, held_by, payer_id,
    picked_by, cancelled_by, account_closed_by)
  values (v_intro, '{}', now(), now() + interval '72 hours', a, a, a, a, a) returning id into v_date;
  update public.dates set status = 'booked', confirmed_at = now(), slot_id = v_slot
  where id = v_date;
  -- Holding a time clears it, so it is set once the date is booked.
  update public.dates set released_by = a where id = v_date;
  select id into v_chat from public.conversations where date_id = v_date;
  insert into public.messages (id, conversation_id, sender_id, body)
  values (gen_random_uuid(), v_chat, a, 'zel-says-hello') returning id into v_message;
  insert into public.messages (id, conversation_id, sender_id, body)
  values (gen_random_uuid(), v_chat, b, 'barty-says-hi');
  insert into public.conversation_reads (conversation_id, user_id, read_at)
  values (v_chat, a, now()) on conflict do nothing;
  delete from public.date_checkins where date_id = v_date;
  insert into public.date_checkins (date_id, user_id, due_at, answered_at, answer, escalated_at,
    reason, priority, resolved_at, outcome)
  values (v_date, a, now() - interval '3 days', now() - interval '3 days', 'need_help',
    now() - interval '3 days', 'need_help', 'p0', now() - interval '2 days', 'safe');
  insert into public.share_links (date_id, user_id, expires_at)
  values (v_date, a, now() + interval '1 day');
  insert into public.cafe_attendance (date_id, user_id, came) values (v_date, a, true),
    (v_date, b, false);
  insert into public.feedback (date_id, user_id, showed_up, meet_again, comment) values
    (v_date, a, true, 'yes', 'zel-feedback-comment'),
    (v_date, b, true, 'no', 'barty-feedback-comment');

  insert into public.payments (user_id, date_id, purpose, amount_paise, status, idempotency_key,
    razorpay_payment_id, invoice_number, raw)
  values (a, v_date, 'date_pass', 39900, 'captured', 'zel-pay', 'pay_zel', 'R-ZEL-1',
    jsonb_build_object('id', 'pay_zel', 'amount', 39900, 'email', 'zelphine@example.test',
      'contact', '+919100060001', 'vpa', 'zelphine@upi', 'method', 'upi'))
  returning id into v_payment;
  insert into public.refunds (payment_id, amount_paise, reason) values (v_payment, 100, 'support');
  insert into public.partner_ledger (partner_id, payment_id, amount_paise)
  values (v_partner, v_payment, 3990);

  insert into public.reports (reporter_id, reported_id, context_type, context_id, category,
    details, priority)
  values (a, b, 'chat', v_chat, 'inappropriate', 'zel-report-details', 'p2');
  insert into public.reports (reporter_id, reported_id, context_type, context_id, category,
    details, priority, status, resolved_at)
  values (b, a, 'profile', a, 'other', 'barty-report-about-zel', 'p2', 'actioned', now());
  insert into public.blocks (blocker_id, blocked_id) values (a, c), (c, a);
  insert into public.moderation_queue (item_type, item_id, user_id, reason)
  values ('message', v_message, a, 'flagged');
  perform public.enqueue_notification(a, 'intro_mutual',
    jsonb_build_object('name', 'Bartholomew', 'intro_id', v_intro));
  perform public.enqueue_notification(b, 'intro_mutual',
    jsonb_build_object('name', 'Zelphine', 'intro_id', v_intro));
  update public.notification_settings set events = false where user_id = a;
  insert into public.data_requests (user_id, kind, status, completed_at)
  values (a, 'export', 'done', now() - interval '2 days');
  insert into public.access_changes (user_id, action, done_at) values (a, 'unban', now());
  insert into public.support_requests (reference, user_id, topic, message) values
    ('ML-AAAAA1', a, 'help', 'zel-support-question please'),
    ('ML-AAAAA2', a, 'grievance', 'zel-grievance-text here');
  insert into public.erased_blocks (phone_key, blocker_id) values ('somebody-else', a);
  insert into public.invites (code, inviter_id) values ('ZELINVITE', a);
  insert into public.invites (code, inviter_id, redeemed_by, redeemed_at)
  values ('BARTYCODE', b, a, now());
  insert into public.waitlist (phone_e164, city_code, gender, source)
  values ('+919100060001', 'blr', 'woman', 'app');
  insert into public.invited_emails (email) values ('zelphine@example.test');
  insert into public.email_checks (user_id, email, code_hash, expires_at)
  values (a, 'zel-new@example.test', 'x', now() + interval '30 minutes');
  insert into public.idempotency_keys (key, user_id, endpoint, response)
  values (gen_random_uuid(), a, 'book', '{}');
  perform public.consume_rate_limit(a, 'x', 5, 60);
  perform public.raise_alert('test', 'warn', 'test:' || a, 'x', jsonb_build_object('user_id', a));
  perform pg_temp.keep('date', v_date);
  perform pg_temp.keep('event', v_event);
  perform pg_temp.keep('payment', v_payment);
  perform pg_temp.keep('venue', v_venue);
end $$;

---------------------------------------------------------------------------
-- Every reference to a member has been decided about
---------------------------------------------------------------------------
-- kind 'member': the column can hold a member, who is seeded above and must be
-- gone after erasure. 'staff': only ever a staff or partner account.
-- export: the key of export_data that carries it, or why it is left out.
create temp table coverage (tbl text, col text, kind text, export text);
insert into coverage values
  ('access_changes', 'user_id', 'member', 'excluded: the queue that tells sign-in of a ban'),
  ('blocks', 'blocker_id', 'member', 'people_you_blocked'),
  ('blocks', 'blocked_id', 'member', 'excluded: would tell them who blocked them'),
  ('checked_photos', 'user_id', 'member', 'excluded: which of their photos were compared'),
  ('consents', 'user_id', 'member', 'consents'),
  ('conversation_reads', 'user_id', 'member', 'excluded: read markers'),
  ('conversations', 'a_id', 'member', 'messages_you_sent'),
  ('conversations', 'b_id', 'member', 'messages_you_sent'),
  ('data_requests', 'user_id', 'member', 'data_requests'),
  ('date_cancellations', 'user_id', 'member', 'date_cancellations'),
  ('date_checkins', 'user_id', 'member', 'dates'),
  ('date_checkins', 'claimed_by', 'staff', null),
  ('date_checkins', 'resolved_by', 'staff', null),
  ('dates', 'cancelled_by', 'member', 'dates'),
  ('dates', 'account_closed_by', 'member', 'dates'),
  ('dates', 'held_by', 'member', 'dates'),
  ('dates', 'payer_id', 'member', 'payments'),
  ('dates', 'picked_by', 'member', 'dates'),
  ('dates', 'released_by', 'member', 'excluded: kept only until another time is held'),
  ('devices', 'user_id', 'member', 'devices'),
  ('drop_views', 'user_id', 'member', 'excluded: which announcement was opened'),
  ('email_checks', 'user_id', 'member', 'excluded: an address waiting for its code'),
  ('erased_blocks', 'blocker_id', 'member', 'excluded: names an erased account by a hash'),
  ('event_picks', 'picker_id', 'member', 'events'),
  ('event_picks', 'picked_id', 'member', 'excluded: would tell them who picked them'),
  ('event_rsvps', 'user_id', 'member', 'events'),
  ('feedback', 'user_id', 'member', 'dates'),
  ('held_profile_text', 'user_id', 'member', 'profile'),
  ('interview_answers', 'user_id', 'member', 'interview_answers'),
  ('intro_responses', 'user_id', 'member', 'introductions'),
  ('introductions', 'a_id', 'member', 'introductions'),
  ('introductions', 'b_id', 'member', 'introductions'),
  ('introductions', 'reviewed_by', 'staff', null),
  ('invited_emails', 'invited_by', 'staff', null),
  ('invites', 'inviter_id', 'member', 'invites_you_made'),
  ('invites', 'redeemed_by', 'member', 'excluded: the code belongs to whoever made it'),
  ('match_run_pool', 'user_id', 'member', 'excluded: which weekly run they were in'),
  ('messages', 'sender_id', 'member', 'messages_you_sent'),
  ('moderation_queue', 'user_id', 'member', 'excluded: the outcome is on the item itself'),
  ('moderation_queue', 'decided_by', 'staff', null),
  ('notification_settings', 'user_id', 'member', 'notification_settings'),
  ('notifications', 'user_id', 'member', 'notifications'),
  ('ops_alerts', 'acked_by', 'staff', null),
  ('pair_scores', 'a_id', 'member', 'excluded: scores of pairs never shown, about others too'),
  ('pair_scores', 'b_id', 'member', 'excluded: scores of pairs never shown, about others too'),
  ('partner_members', 'user_id', 'member', 'communities'),
  ('partner_users', 'user_id', 'staff', null),
  ('payments', 'user_id', 'member', 'payments'),
  ('photos', 'user_id', 'member', 'photos'),
  ('preferences', 'user_id', 'member', 'preferences'),
  ('private_details', 'user_id', 'member', 'account'),
  ('profile_prompts', 'user_id', 'member', 'prompt_answers'),
  ('profiles', 'id', 'member', 'profile'),
  ('profiles', 'suspended_by', 'staff', null),
  ('refunds', 'created_by', 'staff', null),
  ('reports', 'reporter_id', 'member', 'reports_you_made'),
  ('reports', 'reported_id', 'member', 'excluded: would show who reported them'),
  ('reports', 'assigned_to', 'staff', null),
  ('reports', 'resolved_by', 'staff', null),
  ('selfie_checks', 'user_id', 'member', 'selfie_checks'),
  ('selfie_checks', 'asked_by', 'staff', null),
  ('selfie_checks', 'decided_by', 'staff', null),
  ('share_links', 'user_id', 'member', 'dates'),
  ('staff_roles', 'user_id', 'staff', null),
  ('staff_roles', 'granted_by', 'staff', null),
  ('support_replies', 'staff_id', 'staff', null),
  ('support_requests', 'user_id', 'member', 'messages_to_support'),
  ('verifications', 'user_id', 'member', 'identity_checks'),
  ('verifications', 'reviewed_by', 'staff', null),
  ('verifications', 'call_note_by', 'staff', null),
  ('report_notes', 'staff_id', 'staff', null),
  ('staff_claims', 'staff_id', 'staff', null),
  ('support_requests', 'closed_by', 'staff', null),
  ('moderation_escalations', 'staff_id', 'staff', null),
  ('data_requests', 'requested_by', 'staff', null),
  ('breach_notices', 'created_by', 'staff', null),
  ('cafe_attendance', 'user_id', 'member', 'cafe_record'),
  ('cafe_attendance', 'marked_by', 'staff', null);

-- Columns that name a person without a foreign key.
create temp table loose (tbl text, col text);
insert into loose values ('idempotency_keys', 'user_id'), ('rate_limits', 'user_id'),
  ('waitlist', 'phone_e164'), ('invited_emails', 'email'), ('email_checks', 'email');

select is(
  (select coalesce(string_agg(x.tbl || '.' || x.col, ', ' order by 1), '') from (
     select c.conrelid::regclass::text as tbl, a.attname::text as col
     from pg_constraint c
     join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any (c.conkey)
     where c.contype = 'f' and c.connamespace = 'public'::regnamespace
       and c.confrelid in ('auth.users'::regclass, 'public.profiles'::regclass)) x
   where not exists (select 1 from coverage v where v.tbl = x.tbl and v.col = x.col)),
  '', 'every column that refers to a member has been decided about: export and erasure');

select is(
  (select coalesce(string_agg(c.table_name || '.' || c.column_name, ', ' order by 1), '')
   from information_schema.columns c
   where c.table_schema = 'public'
     and c.column_name ~ '^(user_id|member_id|reporter_id|sender_id|phone_e164|phone|email)$'
     and not exists (select 1 from coverage v
                     where v.tbl = c.table_name and v.col = c.column_name)
     and not exists (select 1 from loose l
                     where l.tbl = c.table_name and l.col = c.column_name)
     and not (c.table_name = 'private_details' and c.column_name in ('phone_e164', 'email'))
     and not (c.table_name = 'public_profiles')),
  '', 'and so has every column named like one without a foreign key');

create function pg_temp.rows_for(p_tbl text, p_col text, p_value text) returns bigint
language plpgsql as $$
declare v_count bigint;
begin
  -- A pair holds its members in either of two columns.
  execute format('select count(*) from public.%I where %s', p_tbl,
      case when p_col in ('a_id', 'b_id') then 'a_id::text = $1 or b_id::text = $1'
           else format('%I::text = $1', p_col) end)
    into v_count using p_value;
  return v_count;
end $$;

select is(
  (select coalesce(string_agg(v.tbl || '.' || v.col, ', ' order by 1), '') from coverage v
   where v.kind = 'member' and pg_temp.rows_for(v.tbl, v.col, pg_temp.v('a')::text) = 0),
  '', 'the test member has a row behind every one of them');

---------------------------------------------------------------------------
-- The copy
---------------------------------------------------------------------------
-- The copy as export-build asks for it.
create temp table copy as select public.export_data_all(pg_temp.v('a')) as data;

select is(
  (select coalesce(string_agg(distinct v.export, ', '), '') from coverage v, copy
   where v.kind = 'member' and v.export not like 'excluded:%'
     and coalesce(copy.data -> v.export, 'null'::jsonb) in ('null'::jsonb, '[]'::jsonb, '{}'::jsonb)),
  '', 'each section that should carry something does');

select is(
  (select coalesce(string_agg(s, ', '), '') from copy,
     unnest(array['Bartholomew', 'barty', '+919100060002', '919100060002',
       pg_temp.v('b')::text, 'Chidambar', pg_temp.v('c')::text]) as s
   where strpos(lower(copy.data::text), lower(s)) > 0),
  '', 'nothing of anyone else is in it: no name, number, id, note, message or report');

select is(
  (select coalesce(string_agg(s, ', '), '') from copy,
     unnest(array['Zelphine', '+919100060001', 'zelphine@example.test', 'Zelphine Legalname',
       '4321', 'zel-prompt-answer', 'In 1 to 2 years', 'zel-note-text', 'zel-says-hello',
       'zel-feedback-comment', 'zel-report-details', 'need_help', 'Poetry night',
       'Reading Circle', 'ZELINVITE', 'R-ZEL-1', 'zel-grievance-text', 'Kettle Cafe',
       'analytics']) as s
   where strpos(copy.data::text, s) = 0),
  '', 'and what the member gave is');

select is(
  (select coalesce(string_agg(s, ', '), '') from copy,
     unnest(array['zel-push-token', 'barty-report-about-zel', 'ref-zel']) as s
   where strpos(copy.data::text, s) > 0),
  '', 'without push tokens, provider references or reports about them');

---------------------------------------------------------------------------
-- Asking for the copy
---------------------------------------------------------------------------
select lives_ok(
  format($$ select public.request_export(%L, 'https://api.example') $$, pg_temp.v('b')),
  'a member asks for their copy');
select throws_ok(
  format($$ select public.request_export(%L, null) $$, pg_temp.v('b')),
  'P0001', 'request_pending', 'one at a time');
select is(pg_temp.call(pg_temp.v('b'), 'select public.get_export()') ->> 'status', 'pending',
  'they can see it is waiting');
select is(pg_temp.call(pg_temp.v('c'), 'select public.get_export()'), null,
  'someone who never asked sees nothing');

create temp table claimed as select public.claim_exports(5) as jobs;
select is((select jsonb_array_length(jobs) from claimed), 1, 'export-build gets the job');
select is((select jobs -> 0 ->> 'base_url' from claimed), 'https://api.example',
  'with the address the member used');
select is((select public.claim_exports(5)), '[]'::jsonb, 'and it is not handed out twice');

select pg_temp.keep('export', ((select jobs -> 0 ->> 'request_id' from claimed))::uuid);
select throws_ok(
  format($$ select public.export_file(%L, %L) $$, pg_temp.v('b'), pg_temp.v('export')),
  'P0001', 'not_ready', 'no file before it is built');
select public.finish_export(pg_temp.v('export'), pg_temp.v('b') || '/x.json', null);
select is(
  public.export_file(pg_temp.v('b'), pg_temp.v('export')), pg_temp.v('b') || '/x.json',
  'then the owner gets the path');
select throws_ok(
  format($$ select public.export_file(%L, %L) $$, pg_temp.v('c'), pg_temp.v('export')),
  'P0001', 'not_found', 'someone else does not, even with the request id');
select is(
  (select string_agg(channel::text, ',' order by channel::text) from public.notifications
   where user_id = pg_temp.v('b') and kind = 'export_ready'), 'email,push',
  'and the owner is told, by email too as they gave an address');
select ok(
  (pg_temp.call(pg_temp.v('b'), 'select public.get_export()') ->> 'expires_at')::timestamptz
    between now() + interval '6 days 23 hours' and now() + interval '7 days 1 hour',
  'the copy lasts seven days');
select throws_ok(
  format($$ select public.request_export(%L, null) $$, pg_temp.v('b')),
  'P0001', 'rate_limited', 'one a day');

update public.data_requests set completed_at = now() - interval '8 days'
where id = pg_temp.v('export');
select throws_ok(
  format($$ select public.export_file(%L, %L) $$, pg_temp.v('b'), pg_temp.v('export')),
  'P0001', 'not_ready', 'an expired copy is not handed out');
select is(
  (select public.exports_due_for_deletion() -> 0 ->> 'file_path'), pg_temp.v('b') || '/x.json',
  'and its file is due to be removed');
select public.mark_exports_deleted(array[pg_temp.v('export')]);
select is((select public.exports_due_for_deletion()), '[]'::jsonb, 'once');

-- A build that keeps failing gives up and says so.
select public.request_export(pg_temp.v('c'), null);
do $$
declare v_job jsonb;
begin
  for i in 1..3 loop
    v_job := public.claim_exports(5) -> 0;
    perform public.finish_export((v_job ->> 'request_id')::uuid, null, 'storage down');
  end loop;
end $$;
select is(pg_temp.call(pg_temp.v('c'), 'select public.get_export()') ->> 'status', 'failed',
  'three failures and it is marked failed');
select is(
  (select count(*) from public.ops_alerts where kind = 'export_failed' and resolved_at is null),
  1::bigint, 'staff are alerted');

---------------------------------------------------------------------------
-- Consent choices
---------------------------------------------------------------------------
select pg_temp.run(pg_temp.v('c'), $$ select public.set_consent('marketing', true) $$);
select is(
  (select marketing_opt_in from public.private_details where user_id = pg_temp.v('c')), true,
  'turning marketing on is recorded where messages look');
select pg_temp.run(pg_temp.v('c'), $$ select public.set_consent('marketing', false) $$);
select is(
  (select string_agg(granted::text, ',' order by created_at) from public.consents
   where user_id = pg_temp.v('c') and purpose = 'marketing'), 'true,false',
  'every change is kept');
select is(
  (select jsonb_agg(x ->> 'purpose') from jsonb_array_elements(
     pg_temp.call(pg_temp.v('c'), 'select public.get_consents()')) x),
  '["core_service", "marketing"]'::jsonb, 'get_consents gives the latest of each');
select pg_temp.refused(pg_temp.v('c'), $$ select public.set_consent('core_service', false) $$,
  'use_delete', 'the service itself is withdrawn by deleting');
select pg_temp.refused(pg_temp.v('c'), $$ select public.set_consent('selling', true) $$,
  'invalid_purpose', 'no other purposes exist');

---------------------------------------------------------------------------
-- Support
---------------------------------------------------------------------------
select pg_temp.refused(pg_temp.v('c'), $$ select public.contact_support('help', 'short') $$,
  'too_short', 'a message needs ten characters');
select pg_temp.refused(pg_temp.v('c'),
  format($$ select public.contact_support('help', %L) $$, repeat('x', 2001)),
  'too_long', 'and no more than 2000');
select pg_temp.refused(pg_temp.v('c'),
  $$ select public.contact_support('gossip', 'a long enough message') $$,
  'invalid_value', 'topics are fixed');
create temp table sent as select pg_temp.call(pg_temp.v('c'),
  $$ select public.contact_support('safety', 'someone frightened me today') $$) as r;
select ok((select r ->> 'reference' ~ '^ML-[2-9A-Z]{6}$' from sent), 'they get a reference');
select ok(
  (select respond_by between now() + interval '23 hours' and now() + interval '25 hours'
   from public.support_requests where reference = (select r ->> 'reference' from sent)),
  'a safety message is owed an answer within a day');
select is(
  (select count(*) from public.ops_alerts where kind = 'support_safety' and resolved_at is null),
  1::bigint, 'and alerts the people on duty');
select ok(
  exists (select 1 from public.notifications where user_id = pg_temp.v('c')
          and kind = 'staff_message' and channel = 'push'
          and payload ->> 'text' like '%' || (select r ->> 'reference' from sent) || '%')
  and exists (select 1 from public.notifications where user_id = pg_temp.v('c')
          and kind = 'staff_message' and channel = 'email'),
  'with an acknowledgement in the app and by email');

update public.profiles set onboarding_state = 'banned', banned_from = 'active'
where id = pg_temp.v('b');
select lives_ok(
  format($$ select pg_temp.run(%L,
    $q$ select public.contact_support('help', 'please look at my ban again') $q$) $$,
    pg_temp.v('b')),
  'a banned member can still write');
update public.profiles set onboarding_state = 'active', banned_from = null
where id = pg_temp.v('b');
select pg_temp.run(pg_temp.v('b'),
  format($$ select public.contact_support('help', 'message number %s of the day') $$, n))
from generate_series(2, 5) n;
select pg_temp.refused(pg_temp.v('b'),
  $$ select public.contact_support('help', 'one message too many') $$,
  'rate_limited', 'five a day');

select pg_temp.refused(pg_temp.v('reviewer'), 'select public.admin_support_queue()',
  'not_allowed', 'a reviewer has no support inbox');
select pg_temp.refused(pg_temp.v('c'), 'select public.admin_support_queue()',
  'not_allowed', 'nor has a member');
create temp table inbox as
  select pg_temp.call(pg_temp.v('support'), 'select public.admin_support_queue()') as q;
select is(
  (select x -> 'member' ->> 'phone_e164' from inbox, jsonb_array_elements(q) x
   where x ->> 'reference' = (select r ->> 'reference' from sent)),
  '+919100060003', 'support sees who wrote and how to reach them');
select pg_temp.keep('request',
  (select id from public.support_requests where reference = (select r ->> 'reference' from sent)));
select pg_temp.run(pg_temp.v('support'),
  format($$ select public.admin_support_reply(%L, 'We are calling you now.') $$,
    pg_temp.v('request')));
select is(
  (select respond_by from public.support_requests where id = pg_temp.v('request')), null,
  'an answer is no longer owed');
select is(
  (select count(*) from public.ops_alerts where kind = 'support_safety' and resolved_at is null),
  0::bigint, 'the alert closes');
select is(
  (select jsonb_path_query_first(
     pg_temp.call(pg_temp.v('c'), 'select public.get_notifications()'),
     '$[*] ? (@.body == "We are calling you now.")') ->> 'route'),
  '/you/updates', 'the member reads the reply in the app');
select pg_temp.run(pg_temp.v('support'),
  format($$ select public.admin_support_reply(%L, 'All done.', true) $$, pg_temp.v('request')));
select pg_temp.refused(pg_temp.v('support'),
  format($$ select public.admin_support_reply(%L, 'Again.') $$, pg_temp.v('request')),
  'not_found', 'a closed message is closed');

select pg_temp.refused(pg_temp.v('reviewer'), 'select public.admin_data_requests()',
  'not_allowed', 'data requests are not the reviewer''s');
select ok(
  jsonb_array_length(pg_temp.call(pg_temp.v('support'),
    'select public.admin_data_requests()') -> 'exports') >= 3,
  'support sees the copies asked for');
select ok(
  (select (x ->> 'count')::int > 0 from jsonb_array_elements(
     pg_temp.call(pg_temp.v('support'), 'select public.admin_home()') -> 'queues') x
   where x ->> 'queue' = 'data_requests'),
  'and the inbox is counted on the staff home');

---------------------------------------------------------------------------
-- Delete and restore
---------------------------------------------------------------------------
select pg_temp.member('d', '+919100060004', 'Devika', 'woman');
do $$
declare
  v_intro uuid := tests.create_intro(pg_temp.v('d'), pg_temp.v('c'), 'mutual');
  v_slot uuid;
  v_date uuid;
begin
  insert into public.venue_slots (venue_id, starts_at, capacity)
  values (pg_temp.v('venue'), now() + interval '5 days', 5) returning id into v_slot;
  insert into public.dates (intro_id, offered_slot_ids, mutual_at, book_by)
  values (v_intro, '{}', now(), now() + interval '72 hours') returning id into v_date;
  perform public.slot_take(v_slot);
  update public.dates set status = 'booked', confirmed_at = now(), slot_id = v_slot
  where id = v_date;
  insert into public.payments (user_id, date_id, purpose, amount_paise, status, idempotency_key,
    razorpay_payment_id)
  values (pg_temp.v('d'), v_date, 'date_pass', 39900, 'captured', 'devika-pay', 'pay_dev');
  perform pg_temp.keep('booked', v_date);
end $$;

select throws_ok(
  format($$ select public.delete_account(%L) $$, pg_temp.v('d')),
  'P0001', 'active_date_soon', 'a booked date is mentioned first');
select throws_ok(
  format($$ select public.delete_account(%L, true) $$, pg_temp.v('owner')),
  'P0001', 'not_found', 'a staff login without a member profile has nothing to delete');
select throws_ok(
  format($$ insert into public.staff_roles (user_id, role) values (%1$L, 'support');
            select public.delete_account(%1$L, true) $$, pg_temp.v('c')),
  'P0001', 'not_allowed', 'a member who is also staff loses the role first');

select is(
  public.delete_account(pg_temp.v('d'), true) ->> 'hard_delete_on',
  ((now() + interval '30 days') at time zone 'Asia/Kolkata')::date::text,
  'deleted, to be erased in 30 days');
select is(
  (select status::text from public.dates where id = pg_temp.v('booked')),
  'cancelled', 'the date is cancelled');
select is(
  (select count(*) from public.refunds r join public.payments p on p.id = r.payment_id
   where p.razorpay_payment_id = 'pay_dev'), 1::bigint, 'and refunded by the rules');
select is(
  public.delete_account(pg_temp.v('d')) ->> 'hard_delete_on',
  ((now() + interval '30 days') at time zone 'Asia/Kolkata')::date::text,
  'asking again changes nothing');
select is(
  pg_temp.call(pg_temp.v('d'), 'select public.get_onboarding()') ->> 'next_route', '/restore',
  'the app is sent to restore');
select ok(
  pg_temp.call(pg_temp.v('d'), 'select public.get_onboarding()') ? 'hard_delete_on',
  'with the day it will be erased');
select ok(
  not (pg_temp.call(pg_temp.v('c'), 'select public.get_onboarding()') ? 'hard_delete_on'),
  'which nobody else gets');
select pg_temp.refused(pg_temp.v('d'), 'select public.get_export()', 'account_closed',
  'everything else is closed');
select is(
  public.claim_erasures(), '[]'::jsonb, 'nothing is due for 30 days');
select throws_ok(
  format($$ select public.erase_member(%L) $$, pg_temp.v('d')),
  'P0001', 'not_due', 'and nothing can be erased early');
select throws_ok(
  format($$ select public.erase_member(%L) $$, pg_temp.v('c')),
  'P0001', 'not_due', 'nor anyone who did not ask');

select is(
  pg_temp.call(pg_temp.v('d'), 'select public.restore_my_account()') ->> 'state', 'active',
  'brought back as it was');
select is(
  (select erase_after from public.profiles where id = pg_temp.v('d')), null,
  'and no longer due');
select is(
  (select status::text from public.dates where id = pg_temp.v('booked')), 'cancelled',
  'the date stays cancelled');
select pg_temp.refused(pg_temp.v('d'), 'select public.restore_my_account()', 'not_deleted',
  'only a deleted account can be restored');

update public.profiles set onboarding_state = 'banned', banned_from = 'active'
where id = pg_temp.v('d');
select throws_ok(
  format($$ select public.delete_account(%L) $$, pg_temp.v('d')),
  'P0001', 'account_closed', 'a banned account asks support instead');
select pg_temp.refused(pg_temp.v('support'),
  format($$ select public.admin_erase_member(%L, 'asked by email') $$, pg_temp.v('d')),
  'not_allowed', 'only the owner orders an erasure');
select pg_temp.refused(pg_temp.v('owner'),
  format($$ select public.admin_erase_member(%L, 'x') $$, pg_temp.v('d')),
  'reason_required', 'with a reason');
select pg_temp.run(pg_temp.v('owner'),
  format($$ select public.admin_erase_member(%L, 'asked by email') $$, pg_temp.v('d')));
select is(
  (select onboarding_state::text from public.profiles where id = pg_temp.v('d')), 'banned',
  'a ban stays a ban');

---------------------------------------------------------------------------
-- Erasure
---------------------------------------------------------------------------
-- A was deleted 31 days ago; a serious report about them is still open.
select public.delete_account(pg_temp.v('a'), true);
update public.profiles set erase_after = now() - interval '1 day' where id = pg_temp.v('a');
insert into public.blocks (blocker_id, blocked_id)
values (pg_temp.v('b'), pg_temp.v('a')) on conflict do nothing;
insert into public.reports (reporter_id, reported_id, context_type, context_id, category,
  details, priority)
values (pg_temp.v('b'), pg_temp.v('a'), 'chat', pg_temp.v('a'), 'harassment', 'urgent', 'p1');
select is(
  public.claim_erasures(), jsonb_build_array(pg_temp.v('d')),
  'an open safety case holds the account; the other one is due');
select is(
  (select count(*) from public.ops_alerts where kind = 'erasure_held' and resolved_at is null),
  1::bigint, 'and staff are told why it waits');
select throws_ok(
  format($$ select public.erase_member(%L) $$, pg_temp.v('a')),
  'P0001', 'not_due', 'it cannot be erased while held');
select is(
  (select jsonb_path_query_first(
     pg_temp.call(pg_temp.v('support'), 'select public.admin_data_requests()') -> 'deletions',
     format('$[*] ? (@.user_id == "%s")', pg_temp.v('a'))::jsonpath) ->> 'held'),
  'true', 'the data requests show it as held');

update public.reports set status = 'dismissed', resolved_at = now()
where reported_id = pg_temp.v('a') and status = 'open';
select is(
  public.claim_erasures(), jsonb_build_array(pg_temp.v('a')), 'closing the case frees it');
select pg_temp.refused(pg_temp.v('a'), 'select public.restore_my_account()', 'too_late',
  'once erasing has begun there is no way back');
select ok(public.erase_member(pg_temp.v('a')), 'erased');
select ok(not public.erase_member(pg_temp.v('a')), 'and safe to repeat');
select ok(public.erase_member(pg_temp.v('d')), 'the banned one too');

select is(
  (select coalesce(string_agg(v.tbl || '.' || v.col, ', ' order by 1), '') from coverage v
   where v.kind = 'member' and pg_temp.rows_for(v.tbl, v.col, pg_temp.v('a')::text) > 0),
  '', 'no column refers to them any more');
select is(
  (select coalesce(string_agg(l.tbl || '.' || l.col, ', ' order by 1), '') from loose l
   where pg_temp.rows_for(l.tbl, l.col, case l.col
       when 'phone_e164' then '+919100060001' when 'email' then 'zelphine@example.test'
       else pg_temp.v('a')::text end) > 0),
  '', 'nor do the columns without a foreign key');

-- Every row of every table, as text: nothing that identifies them is left.
create function pg_temp.traces(p_needle text, p_except text[]) returns text
language plpgsql as $$
declare v_table record; v_found boolean; v_out text[] := '{}';
begin
  for v_table in
    select c.relname from pg_class c
    where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p')
      and not (c.relname = any (p_except))
      and not exists (select 1 from pg_depend d where d.objid = c.oid and d.deptype = 'e')
    order by c.relname
  loop
    execute format('select exists (select 1 from public.%I t where strpos(t::text, $1) > 0)',
      v_table.relname) into v_found using p_needle;
    if v_found then
      v_out := v_out || v_table.relname::text;
    end if;
  end loop;
  return array_to_string(v_out, ', ');
end $$;

-- The audit log keeps the account id, which now belongs to nobody.
select is(pg_temp.traces(pg_temp.v('a')::text, array['audit_log']), '',
  'their account id is gone everywhere but the audit log');
select is(pg_temp.traces('+919100060001', '{}'), '', 'their number is gone');
select is(pg_temp.traces('919100060001', '{}'), '', 'in any form');
-- Staff and member words that are kept as records may quote what was written.
select is(pg_temp.traces('zelphine@', '{}'), '', 'their email address and UPI id are gone');
select is(pg_temp.traces('Zelphine Legalname', '{}'), '', 'their legal name is gone');
select is(pg_temp.traces('Zelphine Works', '{}'), '', 'their job is gone');
select is(pg_temp.traces('zel-push-token', '{}'), '', 'their devices are gone');
select is(pg_temp.traces('zel-prompt-answer', '{}'), '', 'their profile answers are gone');
select is(pg_temp.traces('zel-says-hello', array['report_evidence']), '',
  'their messages are gone, except as evidence');
select is(pg_temp.traces('zel-support-question', '{}'), '', 'and ordinary questions to us');

select ok(not exists (select 1 from auth.users where id = pg_temp.v('a')), 'the login is gone');
select is(
  (select count(*) from public.erasures
   where user_id_hash = encode(sha256(convert_to(pg_temp.v('a')::text, 'utf8')), 'hex')),
  1::bigint, 'a hash of the id is kept so a restored backup can be cleaned');

-- What must stay.
select is(
  (select count(*) from public.payments
   where id = pg_temp.v('payment') and user_id is null and amount_paise = 39900
     and invoice_number = 'R-ZEL-1' and status = 'captured'),
  1::bigint, 'the payment and its receipt number stay, without the person');
select is(
  (select raw from public.payments where id = pg_temp.v('payment')),
  '{"id": "pay_zel", "amount": 39900, "method": "upi"}'::jsonb,
  'with only the amounts and ids Razorpay needs');
select is(
  (select count(*) from public.refunds where payment_id = pg_temp.v('payment')), 1::bigint,
  'the refund stays');
select is(
  (select count(*) from public.partner_ledger where payment_id = pg_temp.v('payment')),
  1::bigint, 'the partner''s share stays');
select is(
  (select count(*) from public.reports where details in ('zel-report-details',
     'barty-report-about-zel', 'urgent')), 3::bigint, 'reports stay, without the person');
select ok(
  (select e.messages::text like '%zel-says-hello%' and e.profile ? 'gender'
      and not (e.profile ?| array['first_name', 'job_title', 'company', 'prompts', 'photos'])
   from public.report_evidence e join public.reports r on r.id = e.report_id
   where r.details = 'urgent'),
  'evidence keeps what was said and loses who they were');
select is(
  (select count(*) from public.audit_log where action = 'safety_incident_archived'),
  1::bigint, 'the safety incident on their date is on record');
select is(
  (select count(*) from public.support_requests
   where reference = 'ML-AAAAA2' and user_id is null and status = 'closed'), 1::bigint,
  'a grievance stays, closed and unnamed');

-- The same number joins again: a block someone made still applies.
select pg_temp.keep('again', tests.create_member('+919100060001', 'active', 'woman'));
select ok(
  exists (select 1 from public.blocks
          where blocker_id = pg_temp.v('b') and blocked_id = pg_temp.v('again')),
  'joining again with the same number does not shake off a block');
select is(
  (select count(*) from public.blocks where blocked_id = pg_temp.v('again')), 2::bigint,
  'from everyone who had blocked them');

---------------------------------------------------------------------------
-- A year of silence
---------------------------------------------------------------------------
select pg_temp.member('e', '+919100060005', 'Esther', 'woman');
update public.profiles set last_active_at = now() - interval '12 months' + interval '6 days'
where id = pg_temp.v('e');
update public.profiles set last_active_at = now() where id <> pg_temp.v('e');
select is(public.inactivity_clock() ->> 'first_notice', '1', 'told a week ahead');
select is(
  (select string_agg(channel::text, ',' order by channel::text) from public.notifications
   where user_id = pg_temp.v('e') and kind = 'account_erase_notice'),
  'email,push,sms', 'by push, text and email');
select is(public.inactivity_clock() ->> 'first_notice', '0', 'once');
select is(
  public.inactivity_clock(now() + interval '2 days') ->> 'second_notice', '0',
  'nothing more until two days before');
select is(
  public.inactivity_clock(now() + interval '5 days') ->> 'second_notice', '1',
  'told again 48 hours ahead');
select is(
  public.inactivity_clock(now() + interval '6 days') ->> 'closed', '0',
  'never sooner than 48 hours after that');
select is(
  public.inactivity_clock(now() + interval '8 days') ->> 'closed', '1', 'then the account closes');
select ok(
  (select onboarding_state = 'deleted' and erase_after <= now() + interval '8 days'
   from public.profiles where id = pg_temp.v('e')),
  'and is due for erasure');

-- Someone who comes back in time starts again.
select pg_temp.member('f', '+919100060006', 'Farhan', 'man');
update public.profiles set last_active_at = now() - interval '13 months'
where id = pg_temp.v('f');
select is(public.inactivity_clock() ->> 'first_notice', '1',
  'a long-silent account is warned before anything happens to it');
select is(public.inactivity_clock(now() + interval '1 day') ->> 'closed', '0',
  'and given the full notice');
select pg_temp.run(pg_temp.v('f'), 'select public.get_onboarding()');
select public.inactivity_clock(now() + interval '20 days');
select is(
  (select inactive_notice::text || ' ' || onboarding_state from public.profiles
   where id = pg_temp.v('f')), '0 active', 'opening the app clears the notices');

---------------------------------------------------------------------------
-- No way in from outside
---------------------------------------------------------------------------
select tests.authenticate(pg_temp.v('c'));
select throws_ok('select * from public.support_requests', '42501', null,
  'members cannot read the support table');
select throws_ok('select * from public.support_replies', '42501', null, 'nor the replies');
select throws_ok('select * from public.erasures', '42501', null, 'nor the erasures');
select throws_ok('select * from public.erased_blocks', '42501', null, 'nor kept blocks');
select throws_ok('select * from public.server_secrets', '42501', null, 'nor any key');
select throws_ok(format($$ select public.export_data(%L) $$, current_setting('t.b')), '42501', null,
  'and cannot export someone else');
select throws_ok(format($$ select public.delete_account(%L, true) $$, current_setting('t.b')), '42501',
  null, 'or delete them');
select throws_ok(format($$ select public.erase_member(%L) $$, current_setting('t.b')), '42501', null,
  'or erase them');
select tests.anonymous();
select throws_ok($$ select public.contact_support('help', 'from nobody at all') $$, '42501',
  null, 'signed out, there is no support RPC');
select tests.as_postgres();

set local role service_role;
select throws_ok('select value from public.server_secrets', '42501', null,
  'not even the server key reads the secret');
reset role;

select * from finish();
rollback;
