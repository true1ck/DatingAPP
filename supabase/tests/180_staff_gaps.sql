-- What the staff and partner pages found missing: missed calls, disputed
-- no-shows, restricted members, claiming a check-in, resetting a second factor,
-- live events, host emails and the partner accounts.
begin;
select no_plan();

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

create function pg_temp.keep(p_name text, p_value text) returns void language sql as $$
  select set_config('t.' || p_name, p_value, true);
$$;

create function pg_temp.member(p_name text, p_phone text, p_gender public.gender)
returns uuid language plpgsql as $$
declare v_id uuid := tests.create_member(p_phone, 'active', p_gender);
begin
  update public.profiles set first_name = initcap(p_name),
    interested_in = array['woman', 'man', 'nonbinary']::public.gender[],
    area_id = (select id from public.areas where city_code = 'blr' order by name limit 1)
  where id = v_id;
  perform pg_temp.keep(p_name, v_id::text);
  return v_id;
end $$;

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

create function pg_temp.denied(p_who text, p_sql text, p_what text)
returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  v_out := throws_ok(p_sql, '42501', null, p_what);
  perform tests.as_postgres();
  return v_out;
end $$;

create function pg_temp.hint(p_who text, p_event jsonb) returns jsonb language plpgsql as $$
declare v_hint text;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  begin
    perform public.partner_event_save(p_event, true);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
  end;
  perform tests.as_postgres();
  return v_hint::jsonb;
end $$;

create function pg_temp.save(p_who text, p_event text, p_more jsonb, p_submit boolean)
returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.partner_event_save(%L::jsonb, %L)',
    jsonb_build_object('event_id', pg_temp.t(p_event)) || p_more, p_submit));
$$;

-- An approved event made straight in the table.
create function pg_temp.event(p_name text, p_partner text, p_capacity int, p_more interval)
returns uuid language plpgsql as $$
declare v_id uuid;
begin
  insert into public.events (partner_id, city_code, venue_id, title, starts_at, ends_at,
    capacity, target_women_share, approved_at, submitted_at)
  values (pg_temp.t(p_partner), 'blr', pg_temp.t('venue'), initcap(p_name), now() + p_more,
    now() + p_more + interval '3 hours', p_capacity, null, now(), now())
  returning id into v_id;
  perform pg_temp.keep(p_name, v_id::text);
  return v_id;
end $$;

create function pg_temp.rsvp(p_who text, p_event text) returns jsonb language sql as $$
  select pg_temp.call(p_who,
    format('select public.rsvp_event(%L, true)', pg_temp.t(p_event)));
$$;

-- A booked date between two members that started when given.
create function pg_temp.date(p_name text, p_one text, p_two text, p_starts timestamptz)
returns uuid language plpgsql as $$
declare
  v_intro uuid := tests.create_intro(pg_temp.t(p_one), pg_temp.t(p_two), 'mutual');
  v_date uuid;
  v_slot uuid;
begin
  insert into public.venue_slots (venue_id, starts_at, capacity)
  values (pg_temp.t('venue'), p_starts, 10) returning id into v_slot;
  update public.introductions set mutual_at = now() where id = v_intro;
  insert into public.dates (intro_id, offered_slot_ids, mutual_at, book_by)
  values (v_intro, '{}', now(), now() + interval '72 hours') returning id into v_date;
  perform public.slot_take(v_slot);
  update public.dates set status = 'booked', confirmed_at = now(), slot_id = v_slot
  where id = v_date;
  perform pg_temp.keep(p_name, v_date::text);
  return v_date;
end $$;

create function pg_temp.went(p_who text, p_date text, p_other_showed boolean)
returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.submit_feedback(%L, %L, %L, %L, %L, null)',
    pg_temp.t(p_date), p_other_showed,
    case when p_other_showed then 'no' end, case when p_other_showed then 'yes' end,
    case when p_other_showed then true end));
$$;

create function pg_temp.mailed(p_kind text) returns text language sql as $$
  select string_agg(payload ->> 'to_email', ',' order by payload ->> 'to_email')
  from public.notifications where kind = p_kind and user_id is null and channel = 'email';
$$;

create function pg_temp.audited(p_action text) returns int language sql as $$
  select count(*)::int from public.audit_log where action = p_action;
$$;

---------------------------------------------------------------------------
-- Who is who
---------------------------------------------------------------------------
select pg_temp.keep('owner', tests.create_staff('owner@gaps.test', 'owner')::text);
select pg_temp.keep('safety', tests.create_staff('safety@gaps.test', 'safety')::text);
select pg_temp.keep('safety2', tests.create_staff('safety2@gaps.test', 'safety')::text);
select pg_temp.keep('reviewer', tests.create_staff('reviewer@gaps.test', 'reviewer')::text);
select pg_temp.keep('support', tests.create_staff('support@gaps.test', 'support')::text);
select pg_temp.keep('host', tests.create_web_user('host@gaps.test')::text);
select pg_temp.keep('rival', tests.create_web_user('rival@gaps.test')::text);
select pg_temp.member('asha', '+919800001801', 'woman');
select pg_temp.member('bela', '+919800001802', 'woman');
select pg_temp.member('cara', '+919800001803', 'woman');
select pg_temp.member('dev', '+919800001804', 'man');
select pg_temp.member('eli', '+919800001805', 'man');
select pg_temp.member('farid', '+919800001806', 'man');
update public.cities set is_open = true where code = 'blr';
update public.app_config set value = 'false' where key = 'payments_enabled';
update public.app_config set value = '"https://mila.example"' where key = 'site_url';
with v as (
  insert into public.venues (name, city_code, area_id, address)
  select 'Gap Cafe', 'blr', id, '1 Gap Road' from public.areas
  where city_code = 'blr' order by name limit 1
  returning id)
select pg_temp.keep('venue', id::text) from v;
with p as (
  insert into public.partners (name, kind, city_code, contact_email, is_active, vetted_at,
    vetting)
  values ('Run Club', 'run_club', 'blr', 'Club@gaps.test', true, now(),
    (select jsonb_object_agg(k, true) from unnest(array['video_call', 'two_references',
      'venue_permission', 'code_of_conduct']) k))
  returning id)
select pg_temp.keep('partner', id::text) from p;
with p as (
  insert into public.partners (name, kind, city_code, contact_email)
  values ('Mixers', 'event_host', 'blr', 'mix@gaps.test') returning id)
select pg_temp.keep('other', id::text) from p;
insert into public.partner_users (user_id, partner_id)
values (pg_temp.t('host'), pg_temp.t('partner')), (pg_temp.t('rival'), pg_temp.t('other'));
select ok(public.partner_is_live(pg_temp.t('partner')), 'the fixture host is live');

---------------------------------------------------------------------------
-- A call nobody answered
---------------------------------------------------------------------------
insert into public.verifications (user_id, provider, provider_ref, status, step, selfie_at,
  attempts)
values (pg_temp.t('asha'), 'manual', 'gap1', 'pending', 'call', now(), 1);
select pg_temp.keep('v', id::text) from public.verifications where provider_ref = 'gap1';

select pg_temp.refused('reviewer',
  format($$ select public.admin_verification_missed(%L) $$, pg_temp.t('v')), 'not_allowed',
  'reviewers don''t make calls');
select pg_temp.refused('safety',
  'select public.admin_verification_missed(gen_random_uuid())', 'not_pending', 'no such check');
select pg_temp.refused('safety', format(
  $$ select public.admin_verification_missed(%L, repeat('a', 501)) $$, pg_temp.t('v')),
  'too_long', 'a short note');
select is(pg_temp.call('safety', format(
  $$ select public.admin_verification_missed(%L, 'Rang out') $$, pg_temp.t('v')))
  ->> 'missed_calls', '1', 'recorded');
select pg_temp.refused('safety',
  format($$ select public.admin_verification_missed(%L) $$, pg_temp.t('v')), 'just_recorded',
  'one attempt is not counted twice');
update public.verifications set last_call_at = now() - interval '1 hour'
where id = pg_temp.t('v');
select is(pg_temp.call('safety', format(
  $$ select public.admin_verification_missed(%L) $$, pg_temp.t('v'))) ->> 'missed_calls', '2',
  'and again later');
select is((select attempts::text || ':' || status || ':' || call_note
           from public.verifications where id = pg_temp.t('v')), '1:pending:Rang out',
  'no try is used, they stay in line, and the note stays');
select is(pg_temp.audited('verification_call_missed'), 2, 'both are in the audit log');

select pg_temp.keep('queue', pg_temp.call('safety',
  'select public.admin_verification_queue()')::text) where false;
select set_config('t.queue', pg_temp.call('safety',
  'select public.admin_verification_queue()')::text, true);
select ok((current_setting('t.queue')::jsonb -> 0) ?& array['missed_calls', 'last_call_at',
  'call_note', 'call_window'], 'the queue says when to call and what has been tried');
select is(current_setting('t.queue')::jsonb #>> '{0,call_window}', '10:00-20:00',
  'with the hours');
select is((select meta ->> 'selfies' || ':' || jsonb_array_length(meta -> 'checks')
           from public.audit_log where action = 'verification_queue_read'
           order by id desc limit 1), '1:1', 'reading it is logged');

select is((select count(*)::int from public.notification_templates
           where kind in ('verified', 'verification_failed') and channel = 'sms' and critical), 2,
  'the outcome has a text message to fall back on');

---------------------------------------------------------------------------
-- Flagged profiles come with their photos
---------------------------------------------------------------------------
insert into public.photos (user_id, id, storage_path, position, moderation, width, height)
values (pg_temp.t('eli'), gen_random_uuid(), pg_temp.t('eli') || '/checked/a.jpg', 0,
  'approved', 800, 1000);
select public.queue_for_review('profile', pg_temp.t('eli'), pg_temp.t('eli'),
  'did_not_match_photos');
select is((select i #>> '{photos,0,storage_path}' from jsonb_array_elements(
    pg_temp.call('reviewer', 'select public.admin_moderation_queue()')) i
  where i ->> 'user_id' = pg_temp.t('eli')::text), pg_temp.t('eli') || '/checked/a.jpg',
  'the reviewer can compare');

---------------------------------------------------------------------------
-- A disputed no-show
---------------------------------------------------------------------------
select pg_temp.date('d1', 'asha', 'dev', date_trunc('minute', now()) - interval '1 day');
insert into public.payments (user_id, date_id, purpose, amount_paise, status, idempotency_key)
values (pg_temp.t('asha'), pg_temp.t('d1'), 'date_pass', 39900, 'captured', 'gap-pay-1');
select pg_temp.went('dev', 'd1', true);
select pg_temp.went('asha', 'd1', false);
select public.date_clock(now() + interval '30 hours');
select pg_temp.keep('r1', id::text) from public.reports
where context_id = pg_temp.t('d1') and category = 'no_show';
select is((select reporter_id from public.reports where id = pg_temp.t('r1')), pg_temp.t('asha'),
  'the claim is with staff');

select pg_temp.refused('reviewer', format(
  $$ select public.admin_no_show_decide(%L, 'uphold', 'Checked both') $$, pg_temp.t('r1')),
  'not_allowed', 'reviewers don''t decide claims');
select pg_temp.refused('safety', format(
  $$ select public.admin_no_show_decide(%L, 'maybe', 'Checked both') $$, pg_temp.t('r1')),
  'invalid_decision', 'uphold or lift');
select pg_temp.refused('safety',
  $$ select public.admin_no_show_decide(gen_random_uuid(), 'lift', 'Checked both') $$,
  'not_found', 'a real report');
select pg_temp.refused('safety', format(
  $$ select public.admin_no_show_decide(%L, 'uphold', 'ok') $$, pg_temp.t('r1')),
  'note_required', 'with a reason');
insert into public.staff_roles (user_id, role) values (pg_temp.t('asha'), 'safety');
select pg_temp.refused('asha', format(
  $$ select public.admin_no_show_decide(%L, 'uphold', 'It is mine') $$, pg_temp.t('r1')),
  'not_allowed', 'nobody decides their own');
delete from public.staff_roles where user_id = pg_temp.t('asha');

insert into public.reports (reporter_id, reported_id, context_type, category, priority, status)
values (pg_temp.t('bela'), pg_temp.t('dev'), 'profile', 'no_show', 'p2', 'open');
select pg_temp.refused('safety', format(
  $$ select public.admin_no_show_decide(%L, 'uphold', 'Nothing here') $$,
  (select id from public.reports where reporter_id = pg_temp.t('bela'))),
  'no_claim', 'a report that is about no date');

select is(pg_temp.call('safety', format(
  $$ select public.admin_no_show_decide(%L, 'uphold', 'Cafe confirms she waited') $$,
  pg_temp.t('r1'))), '{"outcome": "upheld", "refunded_paise": 39900}'::jsonb, 'upheld');
select is((select reliability::text || ':' || (cooldown_until = now() + interval '14 days')
           from public.profiles where id = pg_temp.t('dev')), '0.800:true',
  'the same penalty an uncontested one gets');
select is((select string_agg(r.reason, ',') from public.refunds r
           join public.payments p on p.id = r.payment_id where p.date_id = pg_temp.t('d1')),
  'no_show', 'the one who waited is refunded');
select is((select status::text || ':' || (resolved_by = pg_temp.t('safety'))
           from public.reports where id = pg_temp.t('r1')), 'actioned:true', 'and it is closed');
select is((select count(*)::int from public.notifications
           where user_id = pg_temp.t('asha') and kind = 'report_update'), 1,
  'the reporter hears');
select is((select count(*)::int from public.notifications
           where user_id = pg_temp.t('dev') and kind = 'staff_message'), 1, 'so does the other');
select pg_temp.refused('safety', format(
  $$ select public.admin_no_show_decide(%L, 'lift', 'Second thoughts') $$, pg_temp.t('r1')),
  'already_closed', 'once');
select is(pg_temp.call('safety', format($$ select public.admin_report(%L) $$, pg_temp.t('r1')))
  #>> '{no_show,outcome}', 'upheld', 'the report says how the claim ended');

-- Penalised unanswered, then "I was there": lifting gives it back.
select pg_temp.date('d2', 'bela', 'eli', date_trunc('minute', now()) - interval '1 day 2 hours');
select pg_temp.went('bela', 'd2', false);
select public.date_clock(now() + interval '30 hours');
select is((select reliability::text from public.profiles where id = pg_temp.t('eli')), '0.800',
  'penalised');
select pg_temp.went('eli', 'd2', true);
select pg_temp.keep('r2', id::text) from public.reports
where context_id = pg_temp.t('d2') and category = 'no_show';
select is(pg_temp.call('safety', format(
  $$ select public.admin_no_show_decide(%L, 'lift', 'The cafe saw him arrive') $$,
  pg_temp.t('r2'))) ->> 'outcome', 'lifted', 'lifted');
select is((select reliability::text || ':' || coalesce(cooldown_until::text, 'none')
           from public.profiles where id = pg_temp.t('eli')), '1.000:none', 'as if never');
select is((select status::text from public.reports where id = pg_temp.t('r2')), 'dismissed',
  'the report is dismissed');
select is((select no_show_outcome from public.feedback
           where date_id = pg_temp.t('d2') and user_id = pg_temp.t('bela')), 'lifted',
  'and the claim cannot be applied again');

---------------------------------------------------------------------------
-- Banned and suspended
---------------------------------------------------------------------------
select pg_temp.run('safety', format($$ select public.admin_ban(%L, 'Asked dates for money') $$,
  pg_temp.t('farid')));
insert into public.support_requests (user_id, reference, topic, message)
values (pg_temp.t('farid'), 'M-GAP001', 'grievance', 'I want to appeal this.');

select pg_temp.refused('reviewer', 'select public.admin_restricted_members()', 'not_allowed',
  'safety and owners only');
select pg_temp.refused('asha', 'select public.admin_restricted_members()', 'not_allowed',
  'never a member');
select set_config('t.banned', pg_temp.call('safety',
  'select public.admin_restricted_members()')::text, true);
select is((select x ->> 'status' || ':' || (x ->> 'reason') || ':' || (x #>> '{by,email}')
           from jsonb_array_elements(current_setting('t.banned')::jsonb) x
           where x ->> 'user_id' = pg_temp.t('farid')::text),
  'banned:Asked dates for money:safety@gaps.test', 'who, why and by whom');
select is((select x #>> '{appeals,0,message}' || ':' || (x #>> '{history,0,action}')
           from jsonb_array_elements(current_setting('t.banned')::jsonb) x
           where x ->> 'user_id' = pg_temp.t('farid')::text),
  'I want to appeal this.:member_banned', 'with what they said since');
select is(pg_temp.audited('restricted_list_viewed'), 1, 'reading it is logged');

---------------------------------------------------------------------------
-- Taking on a check-in
---------------------------------------------------------------------------
select pg_temp.date('d3', 'cara', 'dev', date_trunc('minute', now()) - interval '1 hour');
update public.date_checkins set answer = 'need_help', answered_at = now(), escalated_at = now(),
  reason = 'need_help', priority = 'p0', respond_by = now() + interval '1 hour'
where date_id = pg_temp.t('d3') and user_id = pg_temp.t('cara');
select pg_temp.keep('c1', id::text) from public.date_checkins
where date_id = pg_temp.t('d3') and user_id = pg_temp.t('cara');
select public.raise_alert('checkin_help', 'p0', 'help:' || pg_temp.t('c1'), 'Help asked for');

select pg_temp.refused('reviewer', format($$ select public.admin_checkin_claim(%L) $$,
  pg_temp.t('c1')), 'not_allowed', 'safety staff only');
select pg_temp.refused('safety', 'select public.admin_checkin_claim(gen_random_uuid())',
  'not_found', 'a real item');
select is(pg_temp.call('safety', format($$ select public.admin_checkin_claim(%L) $$,
  pg_temp.t('c1'))) ->> 'assigned_to', pg_temp.t('safety')::text, 'claimed');
select ok(not exists (select 1 from public.ops_alerts
  where dedupe_key = 'help:' || pg_temp.t('c1') and resolved_at is null),
  'the pager is quiet once someone has it');
select is((select i ->> 'assigned_to' from jsonb_array_elements(
    pg_temp.call('owner', 'select public.admin_safety_queue()')) i
  where i ->> 'id' = pg_temp.t('c1')::text), pg_temp.t('safety')::text,
  'the queue shows who');
select pg_temp.refused('safety2', format($$ select public.admin_checkin_claim(%L) $$,
  pg_temp.t('c1')), 'already_claimed', 'two people don''t work one call');
select is(pg_temp.call('safety2', format($$ select public.admin_checkin_claim(%L, true) $$,
  pg_temp.t('c1'))) ->> 'assigned_to', pg_temp.t('safety2')::text, 'unless taken over');
select pg_temp.run('safety2', format(
  $$ select public.admin_checkin_resolve(%L, 'safe', 'Spoke to her.') $$, pg_temp.t('c1')));
select pg_temp.refused('safety', format($$ select public.admin_checkin_claim(%L, true) $$,
  pg_temp.t('c1')), 'already_closed', 'not once closed');

---------------------------------------------------------------------------
-- A lost authenticator
---------------------------------------------------------------------------
insert into auth.mfa_factors (id, user_id, friendly_name, factor_type, status, created_at,
  updated_at, secret)
values (gen_random_uuid(), pg_temp.t('reviewer'), 'phone', 'totp', 'verified', now(), now(),
  'x');
insert into auth.sessions (id, user_id, created_at, updated_at)
values (gen_random_uuid(), pg_temp.t('reviewer'), now(), now());

select pg_temp.refused('safety', format($$ select public.admin_staff_mfa_reset(%L) $$,
  pg_temp.t('reviewer')), 'not_allowed', 'owners only');
select pg_temp.refused('owner', format($$ select public.admin_staff_mfa_reset(%L) $$,
  pg_temp.t('owner')), 'not_allowed', 'never your own');
select pg_temp.refused('owner', format($$ select public.admin_staff_mfa_reset(%L) $$,
  pg_temp.t('asha')), 'not_found', 'only staff');
select is(pg_temp.call('owner', format($$ select public.admin_staff_mfa_reset(%L) $$,
  pg_temp.t('reviewer'))), '{"removed": 1}'::jsonb, 'removed');
select is((select count(*)::int from auth.mfa_factors where user_id = pg_temp.t('reviewer'))
  + (select count(*)::int from auth.sessions where user_id = pg_temp.t('reviewer')), 0,
  'and signed out, to set up again');
select is(pg_temp.audited('staff_mfa_reset'), 1, 'in the audit log');

---------------------------------------------------------------------------
-- Changing a live event
---------------------------------------------------------------------------
select pg_temp.event('walk', 'partner', 2, interval '5 days');
select pg_temp.rsvp('asha', 'walk');
select pg_temp.rsvp('bela', 'walk');
select pg_temp.rsvp('cara', 'walk');
select is((select status from public.event_rsvps
           where event_id = pg_temp.t('walk') and user_id = pg_temp.t('cara')), 'waitlisted',
  'two places, three people');

select is(pg_temp.save('host', 'walk', '{"capacity": 3}', false) -> 'change', 'null'::jsonb,
  'more places need no approval');
select is((select status from public.event_rsvps
           where event_id = pg_temp.t('walk') and user_id = pg_temp.t('cara')), 'going',
  'and the waiting list moves up');
select is(pg_temp.hint('host', jsonb_build_object('event_id', pg_temp.t('walk'),
    'capacity', 2)), '["capacity"]'::jsonb, 'not fewer places than people');

select is(pg_temp.save('host', 'walk', '{"title": "Evening walk"}', false)
  #>> '{change,status}', 'draft', 'a change is written first');
select is(jsonb_array_length(pg_temp.call('reviewer', 'select public.admin_events_queue()')), 0,
  'and waits for the host to send it');
select is(pg_temp.save('host', 'walk', '{}', true) #>> '{change,status}', 'waiting_approval',
  'sent');
select set_config('t.eq', pg_temp.call('reviewer',
  'select public.admin_events_queue()')::text, true);
select is(current_setting('t.eq')::jsonb #>> '{0,title}' || ':'
    || (current_setting('t.eq')::jsonb #>> '{0,change_of_live}') || ':'
    || (current_setting('t.eq')::jsonb #>> '{0,changed}'),
  'Evening walk:true:["title"]', 'the reviewer sees what would change');

select pg_temp.refused('reviewer', format(
  $$ select public.admin_event_decide(%L, 'request_changes') $$, pg_temp.t('walk')),
  'note_required', 'say why');
select is(pg_temp.call('reviewer', format(
  $$ select public.admin_event_decide(%L, 'request_changes', 'Say where to meet.') $$,
  pg_temp.t('walk'))) ->> 'status', 'live', 'refused: the event stays up');
select is((select title || ':' || review_note || ':' || (pending_change ->> 'title')
           from public.events where id = pg_temp.t('walk')),
  'Walk:Say where to meet.:Evening walk', 'as it was, with the draft kept');
select is(pg_temp.mailed('event_change_refused'), 'club@gaps.test,host@gaps.test',
  'the host and the club''s address hear');
select pg_temp.refused('reviewer', format(
  $$ select public.admin_event_decide(%L, 'approve') $$, pg_temp.t('walk')), 'not_pending',
  'nothing waits now');

-- A reminder for the old time has been queued.
select public.enqueue_notification(pg_temp.t('asha'), 'event_reminder', jsonb_build_object(
  'event_id', pg_temp.t('walk'), 'title', 'Walk', 'dedupe', pg_temp.t('walk')));
select pg_temp.save('host', 'walk', jsonb_build_object(
  'starts_at', now() + interval '6 days', 'ends_at', now() + interval '6 days 2 hours'), true);
select is(pg_temp.call('reviewer', format(
  $$ select public.admin_event_decide(%L, 'approve') $$, pg_temp.t('walk'))) ->> 'status',
  'live', 'approved');
select is((select title || ':' || (starts_at = now() + interval '6 days') || ':'
             || (picks_close_at > ends_at) || ':' || (pending_change is null)
           from public.events where id = pg_temp.t('walk')), 'Evening walk:true:true:true',
  'everything written takes effect at once');
select is((select count(*)::int from public.notifications
           where kind = 'event_changed' and channel = 'push'
             and payload ->> 'event_id' = pg_temp.t('walk')::text), 3,
  'guests hear that the time moved');
select is((select count(*)::int from public.notifications
           where kind = 'event_reminder' and payload ->> 'event_id' = pg_temp.t('walk')::text), 0,
  'the old reminder is dropped');
select is(pg_temp.mailed('event_change_approved'), 'club@gaps.test,host@gaps.test',
  'the host hears');
select ok((select bool_and(body !~ '[{}]' and body ~ 'Evening walk'
             and body ~ 'https://mila.example/partner/events/')
           from public.notifications where kind = 'event_change_approved'), 'with the details');

-- A host has no member account, so the row carries the address.
delete from public.notifications where channel = 'email' and kind <> 'event_change_approved';
select is((select string_agg(m ->> 'email', ',' order by m ->> 'email')
           from jsonb_array_elements(public.claim_emails()) m),
  'club@gaps.test,host@gaps.test', 'and the sender is given it');
select throws_ok($$ insert into public.notifications (user_id, kind, channel, payload,
  scheduled_for, title, body, dedupe_key)
  values (null, 'x', 'push', '{}', now(), 't', 'b', 'nobody') $$, '23514', null,
  'only an email may have no member');

---------------------------------------------------------------------------
-- A first decision is mailed too
---------------------------------------------------------------------------
with e as (
  insert into public.events (partner_id, city_code, venue_id, title, starts_at, ends_at,
    capacity, submitted_at)
  values (pg_temp.t('partner'), 'blr', pg_temp.t('venue'), 'Quiz', now() + interval '8 days',
    now() + interval '8 days 2 hours', 10, now())
  returning id)
select pg_temp.keep('quiz', id::text) from e;
select pg_temp.run('reviewer', format(
  $$ select public.admin_event_decide(%L, 'approve') $$, pg_temp.t('quiz')));
select is(pg_temp.mailed('event_approved'), 'club@gaps.test,host@gaps.test', 'approval');

---------------------------------------------------------------------------
-- Staff cancel a live event
---------------------------------------------------------------------------
select pg_temp.refused('support', 'select public.admin_events()', 'not_allowed',
  'support can''t list them');
select ok(exists (select 1 from jsonb_array_elements(
    pg_temp.call('reviewer', $$ select public.admin_events('blr') $$)) x
  where x ->> 'event_id' = pg_temp.t('walk')::text and x ->> 'going' = '3'
    and x #>> '{host,name}' = 'Run Club'), 'staff can find a live event');
select pg_temp.refused('support', format(
  $$ select public.admin_event_cancel(%L, 'Venue closed') $$, pg_temp.t('walk')),
  'not_allowed', 'support can''t cancel');
select pg_temp.refused('reviewer',
  $$ select public.admin_event_cancel(gen_random_uuid(), 'Venue closed') $$, 'not_found',
  'a real event');
select pg_temp.refused('reviewer', format(
  $$ select public.admin_event_cancel(%L, 'x') $$, pg_temp.t('walk')), 'reason_required',
  'with a reason');
select pg_temp.run('safety', format(
  $$ select public.admin_event_cancel(%L, 'The venue is closed.') $$, pg_temp.t('walk')));
select ok((select cancelled_at is not null from public.events where id = pg_temp.t('walk')),
  'cancelled');
select is((select count(*)::int from public.notifications
           where kind = 'event_cancelled' and channel = 'push'
             and payload ->> 'event_id' = pg_temp.t('walk')::text), 3, 'guests are told');
select is(pg_temp.mailed('event_cancelled_by_staff'), 'club@gaps.test,host@gaps.test',
  'and the host, with why');
select pg_temp.refused('reviewer', format(
  $$ select public.admin_event_cancel(%L, 'Again') $$, pg_temp.t('walk')), 'not_editable',
  'once');
select pg_temp.refused('host', format(
  $$ select public.partner_event_save(%L::jsonb, false) $$,
  jsonb_build_object('event_id', pg_temp.t('walk'), 'title', 'Back again')), 'not_editable',
  'and the host can''t bring it back');

-- A report about an event shows which.
insert into public.reports (reporter_id, reported_id, context_type, context_id, category,
  priority, status)
values (pg_temp.t('asha'), pg_temp.t('farid'), 'event', pg_temp.t('walk'), 'other', 'p2',
  'open');
select is(pg_temp.call('safety', format($$ select public.admin_report(%L) $$,
    (select id from public.reports where context_id = pg_temp.t('walk'))))
  #>> '{event,title}', 'Evening walk', 'the report names the event');

---------------------------------------------------------------------------
-- The door without a phone
---------------------------------------------------------------------------
select pg_temp.event('run', 'partner', 10, interval '1 hour');
select pg_temp.event('later', 'partner', 10, interval '3 days');
select pg_temp.rsvp('asha', 'run');
select pg_temp.rsvp('asha', 'later');
select pg_temp.keep('g', guest_ref::text) from public.event_rsvps
where event_id = pg_temp.t('run') and user_id = pg_temp.t('asha');
select pg_temp.refused('rival', format(
  $$ select public.partner_check_in_guest(%L, %L) $$, pg_temp.t('run'),
  current_setting('t.g')), 'not_found', 'not another host''s guest');
select pg_temp.refused('asha', format(
  $$ select public.partner_check_in_guest(%L, %L) $$, pg_temp.t('run'),
  current_setting('t.g')), 'not_allowed', 'nor a member');
select pg_temp.refused('host', format(
  $$ select public.partner_check_in_guest(%L, 'nobody') $$, pg_temp.t('run')), 'not_found',
  'someone on the list');
select is(pg_temp.call('host', format($$ select public.partner_check_in_guest(%L, %L) $$,
  pg_temp.t('run'), current_setting('t.g'))) ->> 'already', 'false', 'checked in by name');
select is(pg_temp.call('host', format($$ select public.partner_check_in_guest(%L, %L) $$,
  pg_temp.t('run'), current_setting('t.g'))) ->> 'already', 'true', 'twice is harmless');
select is(pg_temp.audited('event_check_in_by_list'), 1, 'and it is noted once');
select pg_temp.refused('host', format($$ select public.partner_check_in_guest(%L, %L) $$,
  pg_temp.t('later'), (select guest_ref from public.event_rsvps
    where event_id = pg_temp.t('later') and user_id = pg_temp.t('asha'))), 'not_open',
  'only when the door is open');

---------------------------------------------------------------------------
-- What the host is told about their standing
---------------------------------------------------------------------------
select is((select d ->> 'vetted' || ':' || (d ->> 'on_hold') || ':' || (d ->> 'events_visible')
  from (select pg_temp.call('host', 'select public.partner_dashboard()') -> 'partner' as d) x),
  'true:false:true', 'a vetted host');
select is((select d ->> 'vetted' || ':' || (d ->> 'on_hold') || ':' || (d ->> 'events_visible')
  from (select pg_temp.call('rival', 'select public.partner_dashboard()') -> 'partner' as d) x),
  'false:false:false', 'an unvetted one knows why nothing shows');

---------------------------------------------------------------------------
-- One address, one host
---------------------------------------------------------------------------
select is(public.account_by_email('host@gaps.test') ->> 'partner_id',
  pg_temp.t('partner')::text, 'the account says whose pages it opens');
update public.partners set is_active = true where id = pg_temp.t('other');
select throws_ok(format(
  $$ select public.grant_access(%L, 'partner', null, %L, %L) $$,
  pg_temp.t('host'), pg_temp.t('other'), pg_temp.t('owner')), 'P0001', 'other_partner',
  'it is not moved quietly');
select is(public.grant_access(pg_temp.t('host'), 'partner', null, pg_temp.t('partner'),
  pg_temp.t('owner')), 'already', 'the same one again is nothing new');
select pg_temp.denied('owner', format($$ select public.note_sign_in_link(%L, %L) $$,
  pg_temp.t('host'), pg_temp.t('owner')), 'only the function notes a link');

---------------------------------------------------------------------------
-- Pictures nothing shows
---------------------------------------------------------------------------
update public.events set image_path = id || '/shown.jpg',
  pending_change = jsonb_build_object('image_path', id || '/waiting.jpg')
where id = pg_temp.t('run');
insert into storage.objects (bucket_id, name, created_at)
select 'event-assets', pg_temp.t('run') || '/' || f, now() - age
from (values ('shown.jpg', interval '3 days'), ('waiting.jpg', interval '3 days'),
  ('replaced.jpg', interval '3 days'), ('new.jpg', interval '1 hour')) v(f, age);
select is((select string_agg(p, ',') from public.orphan_event_assets() p),
  pg_temp.t('run') || '/replaced.jpg',
  'only old pictures that no event shows or is about to');
select pg_temp.denied('host', 'select public.orphan_event_assets()',
  'the list is not for clients');

---------------------------------------------------------------------------
-- Closed to anyone signed out
---------------------------------------------------------------------------
select tests.anonymous();
select throws_ok('select public.admin_restricted_members()', '42501', null,
  'signed out: no member lists');
select throws_ok('select public.admin_events()', '42501', null, 'no event lists');
select throws_ok('select public.partner_check_in_guest(gen_random_uuid(), ''x'')', '42501',
  null, 'no door');
-- The event code lookup says whose it is and what the poster would say.
select tests.as_postgres();
insert into public.partner_codes (code, partner_id, event_id)
values ('GAPEVENT', pg_temp.t('partner'), pg_temp.t('run'));
select tests.anonymous();
select is((select array_agg(k order by k)
           from jsonb_object_keys(public.check_code('GAPEVENT')) k),
  array['city_code', 'event', 'event_id', 'host', 'kind'],
  'an event link names its host and its event');
select ok((select array_agg(k) from jsonb_object_keys(public.check_code('GAPEVENT') -> 'event') k)
  <@ array['area', 'starts_at', 'title', 'venue'], 'and of the event only name, time and place');
select tests.as_postgres();
update public.events set cancelled_at = now() where id = pg_temp.t('run');
select tests.anonymous();
select ok(not public.check_code('GAPEVENT') ? 'event', 'a cancelled event is not advertised');
select tests.as_postgres();
update public.events set cancelled_at = null where id = pg_temp.t('run');
select tests.anonymous();
select set_config('t.seen', public.check_code('GAPEVENT') ->> 'event_id', true);
select tests.as_postgres();
select is(current_setting('t.seen'), pg_temp.t('run')::text, 'the right one');

---------------------------------------------------------------------------
-- A restored backup doesn't bring an erased member back
---------------------------------------------------------------------------
select pg_temp.member('gone', '+919800001807', 'woman');
select set_config('t.hash',
  encode(sha256(convert_to(pg_temp.t('gone')::text, 'utf8')), 'hex'), true);
select pg_temp.denied('owner', $$ select public.replay_erasures('[]') $$,
  'only the server replays');
select is(public.replay_erasures(jsonb_build_array(
    jsonb_build_object('user_id_hash', current_setting('t.hash'),
      'erased_at', now() - interval '1 day'),
    jsonb_build_object('user_id_hash', 'junk'))), 1, 'one of them had come back');
select is((select onboarding_state::text || ':' || (erase_after <= now())
           from public.profiles where id = pg_temp.t('gone')), 'deleted:true',
  'closed and due at once');
select pg_temp.refused('gone', 'select public.restore_my_account()', 'too_late',
  'and it can''t be taken back');
select ok(public.claim_erasures() ? pg_temp.t('gone')::text, 'the next run erases them');

select * from finish();
rollback;
