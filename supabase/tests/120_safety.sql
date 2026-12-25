-- WP6: check-ins, share-my-date, feedback and no-shows, reports, blocks, bans,
-- the staff safety tools and code guessing.
begin;
select no_plan();

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
create function pg_temp.member(p_phone text, p_name text, p_gender public.gender)
returns uuid language plpgsql as $$
declare v_id uuid := tests.create_member(p_phone, 'active', p_gender);
begin
  update public.profiles set first_name = p_name, job_title = 'Designer',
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
  values (pg_temp.t('venue'), p_starts, 100)
  on conflict (venue_id, starts_at) do update set capacity = excluded.capacity
  returning id;
$$;

-- A booked date between two members; its id.
create function pg_temp.date(p_one uuid, p_two uuid, p_starts timestamptz) returns uuid
language plpgsql as $$
declare
  v_intro uuid := tests.create_intro(p_one, p_two, 'mutual');
  v_date uuid;
  v_slot uuid := pg_temp.slot(p_starts);
begin
  update public.introductions set mutual_at = now() where id = v_intro;
  insert into public.dates (intro_id, offered_slot_ids, mutual_at, book_by)
  values (v_intro, '{}', now(), now() + interval '72 hours') returning id into v_date;
  perform public.slot_take(v_slot);
  update public.dates set status = 'booked', confirmed_at = now(), slot_id = v_slot
  where id = v_date;
  return v_date;
end $$;

create function pg_temp.pay(p_user uuid, p_date uuid) returns uuid language sql as $$
  insert into public.payments (user_id, date_id, purpose, amount_paise, status, idempotency_key)
  values (p_user, p_date, 'date_pass', 39900, 'captured', gen_random_uuid()::text)
  returning id;
$$;

create function pg_temp.refund(p_payment uuid) returns text language sql as $$
  select string_agg(reason, ',') from public.refunds where payment_id = p_payment;
$$;

-- Run one call as a member and come back.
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

-- What a member can count in a table, under row security.
create function pg_temp.sees(p_user uuid, p_sql text) returns int language plpgsql as $$
declare v_n int;
begin
  perform tests.authenticate(p_user);
  execute p_sql into v_n;
  perform tests.as_postgres();
  return v_n;
end $$;

create function pg_temp.feedback(p_user uuid, p_date uuid, p_showed boolean,
  p_meet text default null, p_matched text default null, p_safe boolean default null,
  p_comment text default null) returns jsonb language sql as $$
  select pg_temp.call(p_user, format('select public.submit_feedback(%L, %L, %L, %L, %L, %L)',
    p_date, p_showed, p_meet, p_matched, p_safe, p_comment));
$$;

create function pg_temp.report(p_user uuid, p_other uuid, p_category text,
  p_block boolean default true, p_type text default 'profile') returns jsonb language sql as $$
  select pg_temp.call(p_user, format('select public.report_user(%L, %L, null, %L, %L, %L)',
    p_other, p_type, p_category, 'what happened', p_block));
$$;

create function pg_temp.report_id(p_reported uuid) returns uuid language sql as $$
  select id from public.reports where reported_id = p_reported
  order by created_at desc, id limit 1;
$$;

create function pg_temp.open_alerts(p_kind text) returns int language sql as $$
  select count(*)::int from public.ops_alerts where kind = p_kind and resolved_at is null;
$$;

create function pg_temp.told(p_user uuid, p_kind text) returns int language sql as $$
  select count(*)::int from public.notifications where user_id = p_user and kind = p_kind;
$$;

-- Some statements are prepared while acting as a client.
grant execute on function pg_temp.t(text) to authenticated, anon;

update public.cities set is_open = true where code = 'blr';
update public.app_config set value = 'false' where key = 'payments_enabled';
insert into public.venues (name, city_code, area_id, address)
select 'Safe Cafe', 'blr', a.id, '12 Church Street' from public.areas a
where a.city_code = 'blr' and a.name = 'Indiranagar';
select set_config('t.venue',
  (select id::text from public.venues where name = 'Safe Cafe'), true);

select set_config('t.' || n.name, pg_temp.member(n.phone, initcap(n.name), n.gender::public.gender)::text, true)
from (values
  ('asha', '+919600000001', 'woman'), ('ravi', '+919600000002', 'man'),
  ('meera', '+919600000003', 'woman'), ('kiran', '+919600000004', 'man'),
  ('divya', '+919600000005', 'woman'), ('arjun', '+919600000006', 'man'),
  ('neha', '+919600000007', 'woman'), ('vikram', '+919600000008', 'man'),
  ('pooja', '+919600000009', 'woman'), ('rohan', '+919600000010', 'man'),
  ('sana', '+919600000011', 'woman'), ('dev', '+919600000012', 'man'),
  ('lila', '+919600000013', 'woman'), ('omar', '+919600000014', 'man'),
  ('gita', '+919600000015', 'woman'), ('hari', '+919600000016', 'man'),
  ('ira', '+919600000017', 'woman'), ('jai', '+919600000018', 'man'),
  ('noor', '+919600000019', 'woman'), ('sam', '+919600000020', 'man'),
  ('outsider', '+919600000099', 'man')) as n(name, phone, gender);
select set_config('t.owner', tests.create_staff('own120@example.com', 'owner')::text, true);
select set_config('t.safety', tests.create_staff('saf120@example.com', 'safety')::text, true);
select set_config('t.reviewer', tests.create_staff('rev120@example.com', 'reviewer')::text, true);
select set_config('t.support', tests.create_staff('sup120@example.com', 'support')::text, true);

---------------------------------------------------------------------------
-- Check-ins: created at booking, moved with the date, gone with it
---------------------------------------------------------------------------
select set_config('t.start', (date_trunc('minute', now()) + interval '3 days')::text, true);
select set_config('t.d1', pg_temp.date(pg_temp.t('asha'), pg_temp.t('ravi'),
  current_setting('t.start')::timestamptz)::text, true);
select is((select count(*)::int from public.date_checkins
           where date_id = pg_temp.t('d1')
             and due_at = current_setting('t.start')::timestamptz + interval '45 minutes'), 2,
  'both get a check-in, due 45 minutes after the start');
update public.dates set slot_id = pg_temp.slot(current_setting('t.start')::timestamptz
  + interval '1 hour') where id = pg_temp.t('d1');
select is((select count(distinct due_at)::int || ':' || min(due_at - current_setting('t.start')::timestamptz)::text
           from public.date_checkins where date_id = pg_temp.t('d1')), '1:01:45:00',
  'a moved date moves its check-ins');
update public.dates set slot_id = pg_temp.slot(current_setting('t.start')::timestamptz)
where id = pg_temp.t('d1');

select public.date_clock(current_setting('t.start')::timestamptz + interval '44 minutes');
select is(pg_temp.told(pg_temp.t('asha'), 'checkin_due'), 0, 'nothing before it is due');
select public.date_clock(current_setting('t.start')::timestamptz + interval '45 minutes');
-- She has no phone that takes pushes, so a text goes with it.
select is((select string_agg(channel::text, ',' order by channel::text) from public.notifications
  where user_id = pg_temp.t('asha') and kind = 'checkin_due'), 'push,sms', 'due: a push, and a text');
select public.date_clock(current_setting('t.start')::timestamptz + interval '45 minutes');
select is(pg_temp.told(pg_temp.t('asha'), 'checkin_due'), 2, 'running again adds nothing');
-- Ravi answers in time.
update public.date_checkins set answer = 'all_good', answered_at = now()
where date_id = pg_temp.t('d1') and user_id = pg_temp.t('ravi');
select public.date_clock(current_setting('t.start')::timestamptz + interval '55 minutes');
select is((select string_agg(channel::text, ',' order by channel::text)
           from public.notifications
           where user_id = pg_temp.t('asha') and kind = 'checkin_followup'), 'push,sms',
  'ten minutes on: a push and a text message');
select public.date_clock(current_setting('t.start')::timestamptz + interval '74 minutes');
select is(pg_temp.open_alerts('checkin_missed'), 0, 'not yet at 29 minutes');
select public.date_clock(current_setting('t.start')::timestamptz + interval '75 minutes');
select is((select priority::text || ':' || reason from public.date_checkins
           where date_id = pg_temp.t('d1') and user_id = pg_temp.t('asha')), 'p0:missed',
  'thirty minutes after it was due, a P0 item');
select is((select severity from public.ops_alerts where kind = 'checkin_missed'), 'p0',
  'and the on-call alert');
select ok((select text !~ 'Asha|Ravi|\+91' from public.ops_alerts where kind = 'checkin_missed'),
  'which names nobody');
select is(pg_temp.open_alerts('checkin_missed'), 1, 'only for the one who didn''t answer');
select is(pg_temp.told(pg_temp.t('ravi'), 'checkin_followup'), 0,
  'the other person is told nothing');

-- A clock that was off: one P1 each, and nobody is paged.
select set_config('t.d2', pg_temp.date(pg_temp.t('meera'), pg_temp.t('kiran'),
  date_trunc('minute', now()) - interval '8 hours')::text, true);
select public.date_clock(now());
select is((select count(*)::int from public.date_checkins
           where date_id = pg_temp.t('d2') and reason = 'missed_offline' and priority = 'p1'), 2,
  'hours late: one P1 item each');
select is(pg_temp.open_alerts('checkin_missed'), 1, 'and no page');
select is(pg_temp.told(pg_temp.t('meera'), 'checkin_due'), 0, 'nor a stale push');

-- The member's side. A date that started half an hour ago:
select set_config('t.d3', pg_temp.date(pg_temp.t('divya'), pg_temp.t('arjun'),
  date_trunc('minute', now()) - interval '30 minutes')::text, true);
select pg_temp.refused(pg_temp.t('outsider'),
  format($$ select public.checkin(%L, 'all_good') $$, pg_temp.t('d3')), 'not_found',
  'someone else''s date');
select pg_temp.refused(pg_temp.t('divya'),
  format($$ select public.checkin(%L, 'fine') $$, pg_temp.t('d3')), 'invalid_answer',
  'an unknown answer');
select pg_temp.refused(pg_temp.t('ravi'),
  format($$ select public.checkin(%L, 'all_good') $$, pg_temp.t('d1')), 'not_today',
  'days before the date');
select is(pg_temp.call(pg_temp.t('divya'),
  format($$ select public.checkin(%L, 'need_help') $$, pg_temp.t('d3'))) ->> 'emergency_number',
  '112', 'need help answers with the emergency number');
select is((select priority::text || ':' || reason || ':' || (respond_by = now() + interval '15 minutes')
           from public.date_checkins where date_id = pg_temp.t('d3') and user_id = pg_temp.t('divya')),
  'p0:need_help:true', 'at once, P0, 15 minutes');
select is(pg_temp.open_alerts('checkin_help'), 1, 'and the on-call alert');
select pg_temp.run(pg_temp.t('divya'),
  format($$ select public.checkin(%L, 'all_good') $$, pg_temp.t('d3')));
select ok((select resolved_at is null from public.date_checkins
           where date_id = pg_temp.t('d3') and user_id = pg_temp.t('divya')),
  'a later all good does not close a call for help');
select is(pg_temp.call(pg_temp.t('arjun'),
  format($$ select public.checkin(%L, 'left') $$, pg_temp.t('d3'))) #>> '{checkin,answer}', 'left',
  'the other can say they left');

-- A missed one answered late is closed, and stays listed.
update public.date_checkins set escalated_at = now(), reason = 'missed', priority = 'p0',
  respond_by = now() + interval '15 minutes'
where date_id = pg_temp.t('d3') and user_id = pg_temp.t('arjun');
update public.date_checkins set answered_at = null, answer = null
where date_id = pg_temp.t('d3') and user_id = pg_temp.t('arjun');
select pg_temp.run(pg_temp.t('arjun'),
  format($$ select public.checkin(%L, 'all_good') $$, pg_temp.t('d3')));
select ok((select resolved_at is not null and outcome is null from public.date_checkins
           where date_id = pg_temp.t('d3') and user_id = pg_temp.t('arjun')),
  'a late answer closes a missed check-in');

select is(pg_temp.sees(pg_temp.t('arjun'), 'select count(*)::int from public.date_checkins'), 1,
  'a member sees only their own check-in');
select tests.authenticate(pg_temp.t('divya'));
select throws_ok($$ select resolution_note from public.date_checkins $$, '42501', null,
  'and never the staff side of it');
select tests.as_postgres();

---------------------------------------------------------------------------
-- Share my date
---------------------------------------------------------------------------
update public.app_config set value = '""' where key = 'site_url';
select set_config('t.d4', pg_temp.date(pg_temp.t('neha'), pg_temp.t('vikram'),
  date_trunc('minute', now()) + interval '5 hours')::text, true);
select pg_temp.refused(pg_temp.t('neha'),
  format($$ select public.create_share_link(%L) $$, pg_temp.t('d4')), 'not_open',
  'no link until the website address is set');
update public.app_config set value = '"https://mila.example/"' where key = 'site_url';
select pg_temp.refused(pg_temp.t('outsider'),
  format($$ select public.create_share_link(%L) $$, pg_temp.t('d4')), 'not_found',
  'not for someone else''s date');
select set_config('t.link', pg_temp.call(pg_temp.t('neha'),
  format($$ select public.create_share_link(%L) $$, pg_temp.t('d4')))::text, true);
select matches(current_setting('t.link')::jsonb ->> 'url',
  '^https://mila\.example/s/[A-Za-z0-9_-]{20,}$', 'a long random link on the website');
select is((current_setting('t.link')::jsonb ->> 'expires_at')::timestamptz,
  date_trunc('minute', now()) + interval '17 hours', 'it dies 12 hours after the start');
select is(pg_temp.call(pg_temp.t('neha'),
  format($$ select public.create_share_link(%L) $$, pg_temp.t('d4'))) ->> 'url',
  current_setting('t.link')::jsonb ->> 'url', 'asking again gives the same link');
select set_config('t.token', split_part(current_setting('t.link')::jsonb ->> 'url', '/s/', 2), true);

select tests.anonymous();
select is((select array_agg(k order by k) from jsonb_object_keys(
  public.get_shared_date(current_setting('t.token'))) k),
  array['checkin', 'duration_min', 'expires_at', 'first_name', 'starts_at', 'venue_address',
        'venue_name'], 'a signed-out friend sees exactly these');
select is(public.get_shared_date(current_setting('t.token')) ->> 'checkin', 'not_due',
  'not due yet');
select ok(public.get_shared_date(current_setting('t.token'))::text !~* 'vikram',
  'nothing about the other person');
select is(public.get_shared_date('nope'), null, 'an unknown link is nothing');
select tests.as_postgres();
update public.date_checkins set due_at = now() - interval '1 minute'
where date_id = pg_temp.t('d4');
select is(public.get_shared_date(current_setting('t.token')) ->> 'checkin', 'waiting',
  'due and unanswered');
update public.date_checkins set answer = 'all_good', answered_at = now()
where date_id = pg_temp.t('d4');
select is(public.get_shared_date(current_setting('t.token')) ->> 'checkin', 'all_good',
  'all good');
update public.date_checkins set reason = 'need_help', escalated_at = now()
where date_id = pg_temp.t('d4') and user_id = pg_temp.t('neha');
select is(public.get_shared_date(current_setting('t.token')) ->> 'checkin', 'following_up',
  'someone is following up');
select pg_temp.run(pg_temp.t('neha'),
  format($$ select public.revoke_share_link(%L) $$, pg_temp.t('d4')));
select is(public.get_shared_date(current_setting('t.token')), null, 'a revoked link is nothing');
update public.share_links set revoked_at = null, expires_at = now() - interval '1 second';
select is(public.get_shared_date(current_setting('t.token')), null, 'so is an expired one');
select set_config('t.token2', split_part(pg_temp.call(pg_temp.t('vikram'),
  format($$ select public.create_share_link(%L) $$, pg_temp.t('d4'))) ->> 'url', '/s/', 2), true);
select pg_temp.run(pg_temp.t('neha'), format(
  $$ select public.cancel_date(%L, null, 'not_applicable') $$, pg_temp.t('d4')));
select is(public.get_shared_date(current_setting('t.token2')), null,
  'and a cancelled date''s');
select pg_temp.refused(pg_temp.t('vikram'),
  format($$ select public.create_share_link(%L) $$, pg_temp.t('d4')), 'not_open',
  'no link for a cancelled date');
select is(pg_temp.sees(pg_temp.t('arjun'), 'select count(*)::int from public.share_links'), 0,
  'links are their owner''s only');

---------------------------------------------------------------------------
-- Feedback
---------------------------------------------------------------------------
select set_config('t.f1', pg_temp.date(pg_temp.t('pooja'), pg_temp.t('rohan'),
  date_trunc('minute', now()) - interval '1 day')::text, true);
select pg_temp.refused(pg_temp.t('outsider'),
  format($$ select public.submit_feedback(%L, false) $$, pg_temp.t('f1')), 'not_found',
  'someone else''s date');
select pg_temp.refused(pg_temp.t('neha'),
  format($$ select public.submit_feedback(%L, false) $$, pg_temp.t('d4')), 'not_found',
  'a cancelled date');
select pg_temp.refused(pg_temp.t('asha'),
  format($$ select public.submit_feedback(%L, false) $$, pg_temp.t('d1')), 'too_early',
  'before the date is over');
select pg_temp.refused(pg_temp.t('pooja'),
  format($$ select public.submit_feedback(%L, true, 'yes', 'yes') $$, pg_temp.t('f1')),
  'incomplete', 'three answers are needed when they turned up');
select pg_temp.refused(pg_temp.t('pooja'),
  format($$ select public.submit_feedback(%L, true, 'maybe', 'yes', true) $$, pg_temp.t('f1')),
  'incomplete', 'and they must be real answers');
select pg_temp.refused(pg_temp.t('pooja'),
  format($$ select public.submit_feedback(%L, true, 'yes', 'yes', true, repeat('a', 501)) $$,
    pg_temp.t('f1')), 'too_long', '500 characters at most');
select is(pg_temp.feedback(pg_temp.t('pooja'), pg_temp.t('f1'), true, 'yes', 'yes', true,
  'lovely'), '{"both_yes": null}'::jsonb, 'the first yes learns nothing');
select pg_temp.refused(pg_temp.t('pooja'),
  format($$ select public.submit_feedback(%L, false) $$, pg_temp.t('f1')), 'already_submitted',
  'once');
select is(pg_temp.feedback(pg_temp.t('rohan'), pg_temp.t('f1'), true, 'yes', 'mostly', true),
  '{"both_yes": true}'::jsonb, 'both yes');
select ok((select meet_again_both and a_showed and b_showed from public.dates
           where id = pg_temp.t('f1')), 'and it is recorded');
select is(pg_temp.sees(pg_temp.t('rohan'), 'select count(*)::int from public.feedback'), 1,
  'nobody reads the other''s feedback');
select set_config('t.f0', pg_temp.date(pg_temp.t('sana'), pg_temp.t('dev'),
  date_trunc('minute', now()) - interval '15 days')::text, true);
select pg_temp.refused(pg_temp.t('sana'),
  format($$ select public.submit_feedback(%L, false) $$, pg_temp.t('f0')), 'too_late',
  'two weeks at most');
delete from public.dates where id = pg_temp.t('f0');
delete from public.introductions
where a_id = least(pg_temp.t('sana'), pg_temp.t('dev'))
  and b_id = greatest(pg_temp.t('sana'), pg_temp.t('dev'));

-- Asked the next morning at 09:00 India time, once.
select set_config('t.f2', pg_temp.date(pg_temp.t('sana'), pg_temp.t('dev'),
  ((now() at time zone 'Asia/Kolkata')::date + 3 + time '20:00') at time zone 'Asia/Kolkata')::text,
  true);
select public.date_clock(((now() at time zone 'Asia/Kolkata')::date + 4 + time '08:59')
  at time zone 'Asia/Kolkata');
select is(pg_temp.told(pg_temp.t('sana'), 'feedback_due'), 0, 'not before nine');
select public.date_clock(((now() at time zone 'Asia/Kolkata')::date + 4 + time '09:00')
  at time zone 'Asia/Kolkata');
select public.date_clock(((now() at time zone 'Asia/Kolkata')::date + 4 + time '09:05')
  at time zone 'Asia/Kolkata');
select is(pg_temp.told(pg_temp.t('sana'), 'feedback_due'), 1, 'at nine, once');

---------------------------------------------------------------------------
-- No-shows: uncontested after 48 hours
---------------------------------------------------------------------------
select set_config('t.n1', pg_temp.date(pg_temp.t('lila'), pg_temp.t('omar'),
  date_trunc('minute', now()) - interval '1 day')::text, true);
select set_config('t.pay_l', pg_temp.pay(pg_temp.t('lila'), pg_temp.t('n1'))::text, true);
select pg_temp.feedback(pg_temp.t('lila'), pg_temp.t('n1'), false);
select is((select cooldown_until from public.profiles where id = pg_temp.t('omar')), null,
  'one person''s word waits for the other');
select is(pg_temp.told(pg_temp.t('omar'), 'no_show_claim'), 1, 'who is asked for their side');
select public.date_clock(now() + interval '24 hours');
select is((select cooldown_until from public.profiles where id = pg_temp.t('omar')), null,
  'and has 48 hours to give it, even once the date is over');
select public.date_clock(now() + interval '49 hours');
select is((select (cooldown_until = now() + interval '14 days')::text || ':' || reliability
           from public.profiles where id = pg_temp.t('omar')), 'true:0.800',
  'unanswered after that: two weeks off and less reliable');
select is(pg_temp.told(pg_temp.t('omar'), 'no_show_penalty'), 1, 'and is told so');
select is(pg_temp.refund(pg_temp.t('pay_l')), 'no_show', 'the one who waited is refunded');
select is((select status::text from public.dates where id = pg_temp.t('n1')), 'completed',
  'and the date is over');
-- The penalised member can still say they were there: staff look.
select pg_temp.feedback(pg_temp.t('omar'), pg_temp.t('n1'), true, 'no', 'yes', true);
select is((select priority::text || ':' || category || ':' || holds from public.reports
           where context_id = pg_temp.t('n1')), 'p2:no_show:false',
  'contesting a penalty opens a P2 item that holds nobody');

-- Contradiction: nothing happens until staff decide.
select set_config('t.n2', pg_temp.date(pg_temp.t('gita'), pg_temp.t('hari'),
  date_trunc('minute', now()) - interval '1 day')::text, true);
select set_config('t.pay_g', pg_temp.pay(pg_temp.t('gita'), pg_temp.t('n2'))::text, true);
select pg_temp.feedback(pg_temp.t('gita'), pg_temp.t('n2'), false);
select pg_temp.feedback(pg_temp.t('hari'), pg_temp.t('n2'), false);
select public.date_clock(now() + interval '30 hours');
select is((select cooldown_until from public.profiles where id = pg_temp.t('hari')), null,
  'no penalty when they contradict');
select is(pg_temp.refund(pg_temp.t('pay_g')), null, 'and no refund');
select is((select count(*)::int from public.reports where context_id = pg_temp.t('n2')), 1,
  'one item for staff');

-- A check-in from the other counts as being there.
select set_config('t.n3', pg_temp.date(pg_temp.t('ira'), pg_temp.t('jai'),
  date_trunc('minute', now()) - interval '1 day')::text, true);
update public.date_checkins set answer = 'all_good', answered_at = now()
where date_id = pg_temp.t('n3') and user_id = pg_temp.t('jai');
select pg_temp.feedback(pg_temp.t('ira'), pg_temp.t('n3'), false);
select public.date_clock(now() + interval '30 hours');
select is((select cooldown_until from public.profiles where id = pg_temp.t('jai')), null,
  'someone who checked in is not marked absent on one word');

---------------------------------------------------------------------------
-- Felt unsafe: a P1 report that protects the one who said it
---------------------------------------------------------------------------
select set_config('t.u1', pg_temp.date(pg_temp.t('noor'), pg_temp.t('sam'),
  date_trunc('minute', now()) - interval '20 hours')::text, true);
select pg_temp.feedback(pg_temp.t('noor'), pg_temp.t('u1'), true, 'no', 'no', false, 'pushy');
select is((select priority::text || ':' || category || ':' || context_type || ':' || details
           from public.reports where reporter_id = pg_temp.t('noor')),
  'p1:safety:feedback:pushy', 'a P1 report');
select ok(not public.member_is_safe(pg_temp.t('sam'))
  and not public.member_can_meet(pg_temp.t('sam')), 'the other is held back');
select is((select status::text from public.introductions
           where a_id = least(pg_temp.t('noor'), pg_temp.t('sam'))
             and b_id = greatest(pg_temp.t('noor'), pg_temp.t('sam'))), 'closed',
  'the introduction closes');
select ok((select closed_at is not null from public.conversations where date_id = pg_temp.t('u1')),
  'so does the chat');
select is(pg_temp.open_alerts('report_p1'), 1, 'and someone is told');

-- Two people say the photos were not them.
select set_config('t.m2', pg_temp.date(pg_temp.t('asha'), pg_temp.t('sam'),
  date_trunc('minute', now()) - interval '2 days 1 hour')::text, true);
select pg_temp.feedback(pg_temp.t('asha'), pg_temp.t('m2'), true, 'no', 'no', true);
select is((select count(*)::int from public.moderation_queue
           where user_id = pg_temp.t('sam') and reason = 'did_not_match_photos'), 1,
  'the second "not like the photos" sends the profile to review');
-- A reviewer agreeing sends it back to the member.
select pg_temp.run(pg_temp.t('reviewer'), format(
  $$ select public.admin_moderate(%L, 'reject', 'Please use recent photos of yourself.') $$,
  (select id from public.moderation_queue where user_id = pg_temp.t('sam'))));
select is((select onboarding_state::text || ':' || review_note from public.profiles
           where id = pg_temp.t('sam')), 'rejected:Please use recent photos of yourself.',
  'rejecting a flagged profile asks for changes');
select is(pg_temp.told(pg_temp.t('sam'), 'profile_changes'), 1, 'and says so');

---------------------------------------------------------------------------
-- report_user
---------------------------------------------------------------------------
select set_config('t.r_start', (date_trunc('minute', now()) + interval '2 days')::text, true);
-- Meera and Kiran had d2 earlier; give Meera and Dev a chat with words in it.
select set_config('t.r1', pg_temp.date(pg_temp.t('meera'), pg_temp.t('arjun'),
  current_setting('t.r_start')::timestamptz)::text, true);
select set_config('t.conv', (select id::text from public.conversations
                             where date_id = pg_temp.t('r1')), true);
select pg_temp.run(pg_temp.t('arjun'), format(
  $$ select public.send_message(gen_random_uuid(), %L, 'send me money first') $$,
  pg_temp.t('conv')));
-- A third person is booked with Arjun too.
select set_config('t.r2', pg_temp.date(pg_temp.t('kiran'), pg_temp.t('arjun'),
  current_setting('t.r_start')::timestamptz - interval '1 day')::text, true);
select set_config('t.pay_m', pg_temp.pay(pg_temp.t('meera'), pg_temp.t('r1'))::text, true);
select set_config('t.pay_a', pg_temp.pay(pg_temp.t('arjun'), pg_temp.t('r1'))::text, true);

select pg_temp.refused(pg_temp.t('outsider'), format(
  $$ select public.report_user(%L, 'profile', null, 'fake') $$, pg_temp.t('arjun')),
  'not_visible', 'a stranger cannot be reported');
select pg_temp.refused(pg_temp.t('meera'), format(
  $$ select public.report_user(%L, 'profile', null, 'fake') $$, pg_temp.t('meera')),
  'not_visible', 'nor oneself');
select pg_temp.refused(pg_temp.t('meera'), format(
  $$ select public.report_user(%L, 'date', %L, 'fake') $$, pg_temp.t('arjun'), pg_temp.t('d1')),
  'not_visible', 'the context must belong to the two');
select pg_temp.refused(pg_temp.t('meera'), format(
  $$ select public.report_user(%L, 'profile', null, 'boring') $$, pg_temp.t('arjun')),
  'invalid_category', 'a listed category');
select pg_temp.refused(pg_temp.t('meera'), format(
  $$ select public.report_user(%L, 'profile', null, 'other', repeat('a', 1001)) $$,
  pg_temp.t('arjun')), 'too_long', 'up to 1000 characters');

select set_config('t.rep', pg_temp.call(pg_temp.t('meera'), format(
  $$ select public.report_user(%L, 'chat', %L, 'scam', 'asked for money') $$,
  pg_temp.t('arjun'), pg_temp.t('conv')))::text, true);
select matches(current_setting('t.rep')::jsonb ->> 'reference', '^R-[0-9A-F]{8}$',
  'a reference the member can quote');
select set_config('t.rid', current_setting('t.rep')::jsonb ->> 'report_id', true);
select is((select priority::text || ':' || (respond_by = public.working_deadline(created_at,
  interval '4 hours')) from public.reports where id = pg_temp.t('rid')), 'p1:true',
  'a scam is P1, answered within four working hours');
select is((select e.messages -> 0 ->> 'body' from public.report_evidence e
           where e.report_id = pg_temp.t('rid')), 'send me money first',
  'the chat is copied');
select is((select e.profile ->> 'job_title' from public.report_evidence e
           where e.report_id = pg_temp.t('rid')), 'Designer', 'so is the profile');
select is((select count(*)::int from public.blocks
           where blocker_id = pg_temp.t('meera') and blocked_id = pg_temp.t('arjun')), 1,
  'blocked unless they say not to');
select is((select status::text || ':' || coalesce(cancelled_by::text, '-') || ':' || cancel_kind
           from public.dates where id = pg_temp.t('r1')), 'cancelled:-:safety',
  'the date between the two is cancelled, without saying who');
select is(pg_temp.refund(pg_temp.t('pay_m')) || ',' || pg_temp.refund(pg_temp.t('pay_a')),
  'safety,safety', 'both get their money back');
select is((select status::text from public.dates where id = pg_temp.t('r2')), 'booked',
  'the date with someone else is left for a person to decide');
select is((select severity from public.ops_alerts where kind = 'reported_has_dates'), 'p0',
  'and the on-call person is paged, as it is within two days');

-- Nothing the reported member can read says who.
select is(pg_temp.sees(pg_temp.t('arjun'), 'select count(*)::int from public.reports'), 0,
  'no reports');
select is(pg_temp.sees(pg_temp.t('arjun'), 'select count(*)::int from public.blocks'), 0,
  'no blocks');
select tests.authenticate(pg_temp.t('arjun'));
select throws_ok($$ select * from public.report_evidence $$, '42501', null, 'no evidence');
select throws_ok($$ select * from public.access_changes $$, '42501', null, 'no access list');
select is(public.get_date(pg_temp.t('r1')) ->> 'cancelled_by', 'unknown',
  'cancelled, with no one named');
select ok(public.get_notifications()::text !~* 'meera|report',
  'and no notification naming them or a report');
select tests.as_postgres();

-- Priorities
select set_config('t.live', pg_temp.date(pg_temp.t('lila'), pg_temp.t('hari'),
  date_trunc('minute', now()) - interval '10 minutes')::text, true);
select pg_temp.report(pg_temp.t('lila'), pg_temp.t('hari'), 'safety', true, 'date');
select is((select priority::text from public.reports where reporter_id = pg_temp.t('lila')
           and reported_id = pg_temp.t('hari')), 'p0', 'safety on a live date is P0');
select is(pg_temp.open_alerts('report_p0'), 1, 'and pages');
select is((select status::text from public.dates where id = pg_temp.t('live')), 'booked',
  'a date under way is not cancelled from under them');
select is((select respond_by - created_at from public.reports
           where reporter_id = pg_temp.t('lila') and reported_id = pg_temp.t('hari')),
  interval '15 minutes', '15 minutes');
select is(public.working_deadline('2027-01-05 22:00+05:30', interval '4 hours'),
  '2027-01-06 11:00+05:30'::timestamptz, 'working hours stop at 23:00');
select is(public.working_deadline('2027-01-05 05:00+05:30', interval '4 hours'),
  '2027-01-05 12:00+05:30'::timestamptz, 'and start at 08:00');

select pg_temp.report(pg_temp.t('pooja'), pg_temp.t('rohan'), 'other', false);
select is((select priority::text || ':' || (respond_by - created_at = interval '48 hours')
           from public.reports where reporter_id = pg_temp.t('pooja')), 'p2:true',
  'other things are P2, answered within 48 hours');
select is((select status::text from public.introductions
           where a_id = least(pg_temp.t('pooja'), pg_temp.t('rohan'))
             and b_id = greatest(pg_temp.t('pooja'), pg_temp.t('rohan'))), 'mutual',
  'a P2 without block changes nothing between them');
select pg_temp.report(pg_temp.t('pooja'), pg_temp.t('rohan'), 'no_show', false);
select ok(public.member_is_safe(pg_temp.t('rohan')),
  'two reports from one person are one person''s word');

-- Someone whose reports keep being dismissed no longer holds others back.
insert into public.reports (reporter_id, reported_id, context_type, category, priority, status,
  resolved_at)
select pg_temp.t('gita'), pg_temp.t('jai'), 'profile', 'fake', 'p1', 'dismissed', now()
from generate_series(1, 2);
select pg_temp.report(pg_temp.t('gita'), pg_temp.t('hari'), 'harassment', false);
select is((select holds from public.reports where reporter_id = pg_temp.t('gita')
           and reported_id = pg_temp.t('hari') and category = 'harassment'), false,
  'the report queues but holds nobody');

select set_config('t.n', (10 - (select count(*) from public.reports
  where reporter_id = pg_temp.t('pooja')))::text, true);
select pg_temp.report(pg_temp.t('pooja'), pg_temp.t('rohan'), 'other', false)
from generate_series(1, current_setting('t.n')::int);
select pg_temp.refused(pg_temp.t('pooja'), format(
  $$ select public.report_user(%L, 'profile', null, 'other', null, false) $$,
  pg_temp.t('rohan')), 'rate_limited', 'ten a day');

---------------------------------------------------------------------------
-- Blocks
---------------------------------------------------------------------------
select set_config('t.b1', pg_temp.date(pg_temp.t('divya'), pg_temp.t('vikram'),
  date_trunc('minute', now()) + interval '3 hours')::text, true);
select set_config('t.pay_d', pg_temp.pay(pg_temp.t('divya'), pg_temp.t('b1'))::text, true);
select set_config('t.pay_v', pg_temp.pay(pg_temp.t('vikram'), pg_temp.t('b1'))::text, true);
select pg_temp.refused(pg_temp.t('outsider'),
  format($$ select public.block_user(%L) $$, pg_temp.t('divya')), 'not_visible',
  'a stranger cannot be blocked');
select pg_temp.run(pg_temp.t('divya'),
  format($$ select public.block_user(%L) $$, pg_temp.t('vikram')));
select pg_temp.run(pg_temp.t('divya'),
  format($$ select public.block_user(%L) $$, pg_temp.t('vikram')));
select is((select status::text from public.dates where id = pg_temp.t('b1')), 'cancelled',
  'blocking cancels the date');
select is(pg_temp.refund(pg_temp.t('pay_v')), 'safety', 'the other is refunded');
select is(pg_temp.refund(pg_temp.t('pay_d')), null,
  'the blocker, three hours before, is not: the usual rule');
select ok((select closed_at is not null from public.conversations where date_id = pg_temp.t('b1')),
  'the chat closes at once');
select is(pg_temp.call(pg_temp.t('divya'), 'select public.list_blocks()') -> 0 ->> 'first_name',
  'Vikram', 'the list names them');
select pg_temp.run(pg_temp.t('divya'),
  format($$ select public.unblock_user(%L) $$, pg_temp.t('vikram')));
select is(pg_temp.call(pg_temp.t('divya'), 'select public.list_blocks()'), '[]'::jsonb,
  'unblocked');
select ok((select status::text = 'cancelled' from public.dates where id = pg_temp.t('b1'))
  and (select status::text = 'closed' from public.introductions
       where a_id = least(pg_temp.t('divya'), pg_temp.t('vikram'))
         and b_id = greatest(pg_temp.t('divya'), pg_temp.t('vikram'))),
  'which brings nothing back');

---------------------------------------------------------------------------
-- Staff: roles
---------------------------------------------------------------------------
select pg_temp.refused(pg_temp.t(who), call, 'not_allowed', who || ' cannot ' || call)
from (values
  ('reviewer', 'select public.admin_safety_queue()'),
  ('support', 'select public.admin_safety_queue()'),
  ('outsider', 'select public.admin_safety_queue()'),
  ('reviewer', format('select public.admin_report(%L)', pg_temp.t('rid'))),
  ('support', format($$ select public.admin_report_action(%L, 'claim') $$, pg_temp.t('rid'))),
  ('support', format($$ select public.admin_checkin_resolve(%L, 'safe', 'spoke') $$,
     pg_temp.t('rid'))),
  ('support', format($$ select public.admin_cancel_date(%L, 'reason') $$, pg_temp.t('r2'))),
  ('support', format($$ select public.admin_ban(%L, 'reason') $$, pg_temp.t('arjun'))),
  ('support', format($$ select public.admin_unban(%L, 'reason') $$, pg_temp.t('arjun'))),
  ('reviewer', 'select public.admin_member_search(''as'')'),
  ('reviewer', format('select public.admin_member(%L)', pg_temp.t('arjun'))),
  ('reviewer', format($$ select public.admin_message_member(%L, 'hi') $$, pg_temp.t('arjun'))),
  ('outsider', 'select public.admin_home()')
) as r(who, call);

select is((select array_agg(q ->> 'queue' order by q ->> 'queue') from jsonb_array_elements(
  pg_temp.call(pg_temp.t('reviewer'), 'select public.admin_home()') -> 'queues') q),
  array['events', 'moderation', 'pairs', 'review'], 'a reviewer''s queues');
select is((select array_agg(q ->> 'queue' order by q ->> 'queue') from jsonb_array_elements(
  pg_temp.call(pg_temp.t('safety'), 'select public.admin_home()') -> 'queues') q),
  array['safety', 'verification'], 'a safety officer''s');
select ok((select (q ->> 'count')::int > 3 and q ->> 'oldest_at' is not null
           from jsonb_array_elements(pg_temp.call(pg_temp.t('safety'),
             'select public.admin_home()') -> 'queues') q where q ->> 'queue' = 'safety'),
  'with counts and the oldest');

---------------------------------------------------------------------------
-- Staff: the queue
---------------------------------------------------------------------------
select set_config('t.queue', pg_temp.call(pg_temp.t('safety'),
  'select public.admin_safety_queue()')::text, true);
select is(current_setting('t.queue')::jsonb -> 0 ->> 'priority', 'p0', 'the worst first');
select ok((select (i -> 'reporter' ->> 'phone_e164') = '+919600000003'
             and i -> 'date' ->> 'venue_name' = 'Safe Cafe'
             and (i -> 'reported' ->> 'open_reports')::int = 1
             and i ->> 'status' = 'open' and i ->> 'overdue' = 'false'
           from jsonb_array_elements(current_setting('t.queue')::jsonb) i
           where i ->> 'id' = current_setting('t.rid')), 'a report, with what staff need');
select ok((select i ->> 'category' = 'need_help' and i -> 'date' -> 'other' ->> 'first_name' = 'Arjun'
           from jsonb_array_elements(current_setting('t.queue')::jsonb) i
           where i ->> 'item' = 'checkin' and i -> 'reporter' ->> 'first_name' = 'Divya'),
  'a check-in, with who they are with');
select ok(exists (select 1 from jsonb_array_elements(current_setting('t.queue')::jsonb) i
                  where i ->> 'item' = 'checkin' and i ->> 'status' = 'resolved'
                    and i ->> 'details' like 'Answered%'), 'a late answer stays listed');

select pg_temp.refused(pg_temp.t('safety'), $$ select public.admin_report(gen_random_uuid()) $$,
  'not_found', 'no such report');
select is(pg_temp.call(pg_temp.t('safety'), format('select public.admin_report(%L)',
  pg_temp.t('rid'))) #>> '{evidence,messages,0,body}', 'send me money first',
  'the evidence');
select is((select count(*)::int from public.audit_log
           where action = 'report_viewed' and target_id = current_setting('t.rid')
             and actor_id = pg_temp.t('safety')), 1, 'and the read is on the record');
select is(jsonb_array_length(pg_temp.call(pg_temp.t('safety'), format(
  'select public.admin_report(%L)', pg_temp.t('rid'))) -> 'other_dates'), 1,
  'with the reported member''s other dates');

select pg_temp.refused(pg_temp.t('safety'),
  format($$ select public.admin_report_action(%L, 'pardon', 'x') $$, pg_temp.t('rid')),
  'invalid_action', 'a listed action');
select pg_temp.refused(pg_temp.t('safety'),
  $$ select public.admin_report_action(gen_random_uuid(), 'claim') $$, 'not_found', 'no report');
select is(pg_temp.call(pg_temp.t('safety'), format(
  $$ select public.admin_report_action(%L, 'claim') $$, pg_temp.t('rid'))) ->> 'status',
  'in_review', 'claimed');
select is((select assigned_to from public.reports where id = pg_temp.t('rid')),
  pg_temp.t('safety'), 'by them');
select pg_temp.refused(pg_temp.t('safety'),
  format($$ select public.admin_report_action(%L, 'warn') $$, pg_temp.t('rid')),
  'note_required', 'a note with every decision');
select pg_temp.run(pg_temp.t('safety'), format(
  $$ select public.admin_report_action(%L, 'warn', 'first time, warned') $$, pg_temp.t('rid')));
select is((select status::text || ':' || resolution from public.reports where id = pg_temp.t('rid')),
  'actioned:warn: first time, warned', 'closed with the note');
select ok(public.member_can_meet(pg_temp.t('arjun')), 'and no longer held');
-- At night these wait for 08:00; here it is morning.
update public.notifications set scheduled_for = now()
where kind in ('staff_message', 'report_update');
select matches((select n ->> 'body' from jsonb_array_elements(
    pg_temp.call(pg_temp.t('arjun'), 'select public.get_notifications()')) n
  where n ->> 'kind' = 'staff_message'), 'respect', 'the warned member can read the warning');
select matches((select n ->> 'body' from jsonb_array_elements(
    pg_temp.call(pg_temp.t('meera'), 'select public.get_notifications()')) n
  where n ->> 'kind' = 'report_update'), 'action', 'the reporter hears the outcome');
select is((select body from public.notifications
           where user_id = pg_temp.t('arjun') and kind = 'staff_message'),
  'Open Mila to read it.', 'the lock screen says little');
select pg_temp.refused(pg_temp.t('safety'),
  format($$ select public.admin_report_action(%L, 'dismiss', 'too late') $$, pg_temp.t('rid')),
  'already_closed', 'once');

select pg_temp.refused(pg_temp.t('safety'),
  $$ select public.admin_checkin_resolve(gen_random_uuid(), 'safe', 'spoke') $$, 'not_found',
  'no such check-in');
select set_config('t.help', (select id::text from public.date_checkins
  where date_id = pg_temp.t('d3') and user_id = pg_temp.t('divya')), true);
select pg_temp.refused(pg_temp.t('safety'),
  format($$ select public.admin_checkin_resolve(%L, 'fine', 'spoke to her') $$, pg_temp.t('help')),
  'invalid_outcome', 'a listed outcome');
select pg_temp.refused(pg_temp.t('safety'),
  format($$ select public.admin_checkin_resolve(%L, 'safe', '') $$, pg_temp.t('help')),
  'note_required', 'with a note');
select pg_temp.run(pg_temp.t('safety'), format(
  $$ select public.admin_checkin_resolve(%L, 'safe', 'Called, she is home.') $$,
  pg_temp.t('help')));
select is(pg_temp.open_alerts('checkin_help'), 0, 'the alert is closed');
select pg_temp.refused(pg_temp.t('safety'),
  format($$ select public.admin_checkin_resolve(%L, 'safe', 'again') $$, pg_temp.t('help')),
  'already_closed', 'once');

select pg_temp.refused(pg_temp.t('safety'),
  format($$ select public.admin_cancel_date(%L, 'x') $$, pg_temp.t('r2')), 'reason_required',
  'with a reason');
select pg_temp.refused(pg_temp.t('safety'),
  $$ select public.admin_cancel_date(gen_random_uuid(), 'reported member') $$, 'not_found',
  'no such date');
select is(pg_temp.call(pg_temp.t('safety'), format(
  $$ select public.admin_cancel_date(%L, 'reported member') $$, pg_temp.t('r2'))) ->> 'status',
  'cancelled', 'the one tap');
select pg_temp.refused(pg_temp.t('safety'),
  format($$ select public.admin_cancel_date(%L, 'reported member') $$, pg_temp.t('r2')),
  'not_open', 'once');

---------------------------------------------------------------------------
-- Staff: members
---------------------------------------------------------------------------
select pg_temp.refused(pg_temp.t('support'), $$ select public.admin_member_search('a') $$,
  'too_short', 'two characters');
select is(pg_temp.call(pg_temp.t('support'), $$ select public.admin_member_search('mee') $$)
  -> 0 ->> 'id', pg_temp.t('meera')::text, 'by first name');
select is(pg_temp.call(pg_temp.t('support'), $$ select public.admin_member_search('96000 00003') $$)
  -> 0 ->> 'first_name', 'Meera', 'by whole phone number');
select is(pg_temp.call(pg_temp.t('support'), $$ select public.admin_member_search('9600000') $$),
  '[]'::jsonb, 'never by part of one');
select is(pg_temp.call(pg_temp.t('support'),
  format($$ select public.admin_member_search(%L) $$, pg_temp.t('meera'))) -> 0 ->> 'first_name',
  'Meera', 'by id');
select ok((select bool_and(meta::text !~ '96000') from public.audit_log
           where action = 'member_search'), 'searches are logged without what was typed');
select pg_temp.refused(pg_temp.t('support'), $$ select public.admin_member(gen_random_uuid()) $$,
  'not_found', 'no such member');
select set_config('t.member_view', pg_temp.call(pg_temp.t('support'),
  format('select public.admin_member(%L)', pg_temp.t('meera')))::text, true);
select is((select array_agg(k order by k) from jsonb_object_keys(
  current_setting('t.member_view')::jsonb) k),
  array['account', 'audit', 'dates', 'incidents', 'intros', 'no_shows', 'payments', 'profile',
        'reports_about', 'reports_by', 'support', 'verification'], 'everything about one member');
select is(current_setting('t.member_view')::jsonb #>> '{account,phone_e164}', '+919600000003',
  'with their number');
select is((select count(*)::int from public.audit_log where action = 'member_viewed'
           and target_id = current_setting('t.meera')), 1, 'and the view is logged');
select pg_temp.refused(pg_temp.t('support'),
  format($$ select public.admin_message_member(%L, ' ') $$, pg_temp.t('meera')), 'too_short',
  'some words');
select pg_temp.refused(pg_temp.t('support'),
  format($$ select public.admin_message_member(%L, repeat('a', 501)) $$, pg_temp.t('meera')),
  'too_long', 'not too many');
select pg_temp.refused(pg_temp.t('support'),
  $$ select public.admin_message_member(gen_random_uuid(), 'hello') $$, 'not_found', 'nobody');
select pg_temp.run(pg_temp.t('support'), format(
  $$ select public.admin_message_member(%L, 'We have looked into it.') $$, pg_temp.t('meera')));
update public.notifications set scheduled_for = now() where kind = 'staff_message';
select is((select n ->> 'body' from jsonb_array_elements(
    pg_temp.call(pg_temp.t('meera'), 'select public.get_notifications()')) n
  where n ->> 'kind' = 'staff_message'), 'We have looked into it.', 'they read it in the app');

---------------------------------------------------------------------------
-- Ban
---------------------------------------------------------------------------
select set_config('t.x1', pg_temp.date(pg_temp.t('neha'), pg_temp.t('jai'),
  date_trunc('minute', now()) + interval '2 days')::text, true);
select set_config('t.pay_n', pg_temp.pay(pg_temp.t('neha'), pg_temp.t('x1'))::text, true);
select set_config('t.pay_j', pg_temp.pay(pg_temp.t('jai'), pg_temp.t('x1'))::text, true);
insert into public.devices (user_id, fcm_token, platform)
values (pg_temp.t('jai'), 'jai-phone', 'android');
insert into auth.sessions (id, user_id, created_at, updated_at)
values (gen_random_uuid(), pg_temp.t('jai'), now(), now());

select pg_temp.refused(pg_temp.t('safety'),
  format($$ select public.admin_ban(%L, 'no') $$, pg_temp.t('jai')), 'reason_required',
  'with a reason');
select pg_temp.refused(pg_temp.t('safety'),
  $$ select public.admin_ban(gen_random_uuid(), 'threats') $$, 'not_found', 'no such member');
select pg_temp.refused(pg_temp.t('safety'),
  format($$ select public.admin_ban(%L, 'threats') $$, pg_temp.t('safety')), 'not_allowed',
  'not oneself');
select is(pg_temp.call(pg_temp.t('safety'), format(
  $$ select public.admin_ban(%L, 'threats on a date') $$, pg_temp.t('jai'))),
  '{"state": "banned", "dates_cancelled": 1, "refunds": 1}'::jsonb, 'banned');
select is(pg_temp.refund(pg_temp.t('pay_n')), 'safety', 'the other side is refunded');
select is(pg_temp.refund(pg_temp.t('pay_j')), null, 'the banned member is not');
select is((select count(*)::int from public.devices where user_id = pg_temp.t('jai')), 0,
  'no more pushes to them');
select is((select count(*)::int from auth.sessions where user_id = pg_temp.t('jai')), 0,
  'sessions revoked');
select is(pg_temp.told(pg_temp.t('neha'), 'date_cancelled'), 1, 'the other is told');
select ok(not exists (select 1 from public.date_checkins
                      where user_id = pg_temp.t('jai') and escalated_at is null
                        and answered_at is null), 'no check-ins left for them');
select is(pg_temp.sees(pg_temp.t('jai'), 'select count(*)::int from public.introductions'), 0,
  'a banned caller reads no introductions, whatever their token says');
select is(pg_temp.sees(pg_temp.t('jai'), 'select count(*)::int from public.dates'), 0, 'nor dates');
select is(pg_temp.sees(pg_temp.t('jai'), 'select count(*)::int from public.public_profiles
  where id <> auth.uid()'), 0, 'nor profiles');
select pg_temp.refused(pg_temp.t('jai'), format('select public.get_profile(%L)', pg_temp.t('neha')),
  'account_closed', 'nor anything by function');
select is(pg_temp.sees(pg_temp.t('neha'), format(
  'select count(*)::int from public.public_profiles where id = %L', pg_temp.t('jai'))), 0,
  'and others no longer see them');
select is(pg_temp.call(pg_temp.t('safety'), format(
  $$ select public.admin_ban(%L, 'again') $$, pg_temp.t('jai'))) ->> 'dates_cancelled', '0',
  'banning twice does nothing');

select set_config('t.claimed', public.claim_access_changes(10)::text, true);
select is(current_setting('t.claimed')::jsonb -> 0 ->> 'action', 'ban',
  'the sign-in ban waits for member-access');
select is(current_setting('t.claimed')::jsonb -> 0 ->> 'phone', '+919600000018', 'with the number');
select is(public.claim_access_changes(10), '[]'::jsonb, 'claimed once at a time');
select public.record_access_change(
  (current_setting('t.claimed')::jsonb -> 0 ->> 'id')::uuid, true, 'hash-of-jai');
select is((select reason from public.blocked_phones where phone_hash = 'hash-of-jai'), 'banned',
  'the number is blocked');
select pg_temp.run(pg_temp.t('safety'), format(
  $$ select public.admin_unban(%L, 'appeal accepted') $$, pg_temp.t('jai')));
select is((select onboarding_state::text from public.profiles where id = pg_temp.t('jai')),
  'active', 'back to where they were');
select public.record_access_change(
  (public.claim_access_changes(10) -> 0 ->> 'id')::uuid, true, 'hash-of-jai');
select is((select count(*)::int from public.blocked_phones where phone_hash = 'hash-of-jai'), 0,
  'and the number is free');
select pg_temp.refused(pg_temp.t('safety'),
  format($$ select public.admin_unban(%L, '') $$, pg_temp.t('jai')), 'reason_required',
  'unban needs a reason');
select pg_temp.refused(pg_temp.t('safety'),
  $$ select public.admin_unban(gen_random_uuid(), 'appeal') $$, 'not_found', 'no such member');

-- A newcomer with a banned member's name and birthday is flagged.
select pg_temp.run(pg_temp.t('safety'), format(
  $$ select public.admin_ban(%L, 'threats again') $$, pg_temp.t('jai')));
select set_config('t.twin', tests.create_member('+919600000077', 'phone_verified', 'man')::text,
  true);
update public.profiles set first_name = 'jai ' where id = pg_temp.t('twin');
update public.profiles set onboarding_state = 'id_verified' where id = pg_temp.t('twin');
select is((select reason from public.moderation_queue where user_id = pg_temp.t('twin')),
  'similar_to_banned', 'staff are asked to look');

---------------------------------------------------------------------------
-- Evidence is erased 180 days after a report closes
---------------------------------------------------------------------------
select is(public.erase_old_evidence(now() + interval '179 days'), 0, 'kept for 180 days');
select ok(public.erase_old_evidence(now() + interval '181 days') > 0, 'then erased');
select is((select count(*)::int from public.report_evidence where report_id = pg_temp.t('rid')),
  0, 'this one too');
select ok((select count(*) > 0 from public.report_evidence), 'open reports keep theirs');

---------------------------------------------------------------------------
-- Guessing codes through the API
---------------------------------------------------------------------------
select set_config('request.headers', '{"x-forwarded-for":"10.0.0.1, 203.0.113.9"}', true);
select tests.anonymous();
select is(public.check_code('NOPE2345') ->> 'message', 'code_invalid',
  'over the API a wrong code answers, and is counted');
select count(public.check_code('NOPE2345')) from generate_series(1, 29);
select is(public.check_code('NOPE2345') ->> 'message', 'rate_limited', 'after thirty, no more');
select set_config('request.headers', '{"x-mila-client-ip":"203.0.113.77",
  "x-forwarded-for":"203.0.113.9"}', true);
select is(public.check_code('NOPE2345') ->> 'message', 'code_invalid',
  'another address is unaffected, as our proxy names it');
select tests.as_postgres();
select set_config('request.headers', '', true);

---------------------------------------------------------------------------
-- Internal functions stay internal
---------------------------------------------------------------------------
select is(
  (select coalesce(string_agg(p.proname, ', '), '') from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('close_member', 'end_contact', 'ban_member', 'file_report',
       'apply_no_show', 'finish_dates', 'run_checkins', 'ask_for_feedback', 'code_info',
       'redeem_code_now', 'api_error', 'claim_access_changes', 'record_access_change',
       'queue_access_change', 'erase_old_evidence', 'safety_report_item',
       'safety_checkin_item', 'venue_brief', 'tell_reporter', 'members_have_met',
       'reporter_is_unreliable', 'has_live_date', 'capture_evidence')
     and (has_function_privilege('authenticated', p.oid, 'execute')
          or has_function_privilege('anon', p.oid, 'execute'))),
  '', 'no client calls the machinery');

select * from finish();
rollback;
