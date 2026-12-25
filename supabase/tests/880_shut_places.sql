-- A day a café closed, or a place whose partner is switched off: an event sent
-- in or moved there afterwards is held and approved only with the café's yes,
-- members are told it takes no names, and the place can't be reopened while its
-- partner is off.
begin;
select no_plan();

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
create function pg_temp.ask(p_who text, p_sql text) returns text language plpgsql as $$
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

select set_config('t.owner', tests.create_staff('owner@t880.test', 'owner')::text, true);
select set_config('t.reviewer', tests.create_staff('reviewer@t880.test', 'reviewer')::text, true);
select set_config('t.cafe', tests.create_web_user('cafe@t880.test')::text, true);
select set_config('t.club', tests.create_web_user('club@t880.test')::text, true);
select set_config('t.asha', tests.create_member('919800008801', 'active', 'woman')::text, true);

with p as (insert into public.partners (name, kind, city_code, contact_email)
  values ('T880 Cafe Co', 'cafe', 'blr', 'books@t880cafe.test') returning id)
select set_config('t.cafe_partner', id::text, true) from p;
with p as (insert into public.partners (name, kind, city_code, contact_email, vetted_at, vetting)
  values ('T880 Club', 'community', 'blr', 'hi@t880club.test', now(),
    '{"video_call": true, "two_references": true, "venue_permission": true,
      "code_of_conduct": true}') returning id)
select set_config('t.club_partner', id::text, true) from p;
insert into public.partner_users (user_id, partner_id)
values (pg_temp.t('cafe'), pg_temp.t('cafe_partner')),
       (pg_temp.t('club'), pg_temp.t('club_partner'));
with v as (insert into public.venues (partner_id, name, city_code, area_id, address)
  select pg_temp.t('cafe_partner'), 'T880 Corner', 'blr', a.id, '1 Road' from public.areas a
  where a.city_code = 'blr' order by a.name limit 1 returning id)
select set_config('t.venue', id::text, true) from v;

select set_config('t.day', (((now() at time zone 'Asia/Kolkata')::date) + 9)::text, true);
create function pg_temp.at(p_hour int, p_days int default 0) returns timestamptz
language sql as $$
  select (current_setting('t.day')::date + p_days + make_time(p_hour, 0, 0))
    at time zone 'Asia/Kolkata';
$$;
-- The host sends an event in through its own dashboard.
create function pg_temp.send(p_name text, p_title text, p_days int) returns void
language plpgsql as $$
begin
  perform set_config('t.' || p_name, pg_temp.call('club', format(
    'select public.partner_event_save(%L, true)', jsonb_build_object('title', p_title,
      'starts_at', pg_temp.at(11, p_days), 'ends_at', pg_temp.at(14, p_days),
      'venue_id', pg_temp.t('venue'), 'capacity', 20))) ->> 'event_id', true);
end $$;
create function pg_temp.queued(p_name text, p_key text) returns text language sql as $$
  select x ->> p_key
  from jsonb_array_elements(pg_temp.call('reviewer', 'select public.admin_events_queue()')) x
  where x ->> 'event_id' = current_setting('t.' || p_name);
$$;
create function pg_temp.approve(p_name text) returns text language sql as $$
  select pg_temp.ask('reviewer', format(
    'select public.admin_event_decide(%L, ''approve'') ->> ''status''', pg_temp.t(p_name)));
$$;
create function pg_temp.agree(p_name text) returns void language sql as $$
  select pg_temp.call('reviewer',
    format('select to_jsonb(public.admin_event_venue_open(%L))', pg_temp.t(p_name)));
$$;
create function pg_temp.shut(p_name text) returns boolean language sql as $$
  select venue_shut_at is not null from public.events where id = pg_temp.t(p_name);
$$;
create function pg_temp.close(p_days int) returns void language sql as $$
  select pg_temp.call('cafe', format('select public.partner_days_close(%L, %L, ''Shut all day'')',
    current_setting('t.day')::date + p_days, current_setting('t.day')::date + p_days));
$$;

---------------------------------------------------------------------------
-- Sent in after the café closed the day
---------------------------------------------------------------------------
select pg_temp.close(0);
delete from public.notifications;
select pg_temp.send('after', 'Sent in afterwards', 0);
select pg_temp.send('open', 'Another day', 1);
select ok(pg_temp.shut('after'), 'it is held');
select ok(not pg_temp.shut('open'), 'one on another day is not');
select is(pg_temp.queued('after', 'venue_shut') || ' ' || pg_temp.queued('after', 'approve_held'),
  'true true', 'the reviewer is told, and can''t approve yet');
select is(pg_temp.approve('after'), 'venue_shut', 'nor by asking the database');
select is((select count(*)::int from public.notifications where kind = 'cafe_event_listed'), 0,
  'the café hears nothing of it');
select pg_temp.agree('after');
select is(pg_temp.queued('after', 'approve_held'), 'false', 'with the café''s yes');
select is((select count(*)::int from public.notifications where kind = 'event_cafe_open'), 0,
  'the host isn''t told an unlisted event takes names');
select is(pg_temp.approve('after'), 'live', 'it is approved');
select ok(not pg_temp.shut('after'), 'and stays open');

---------------------------------------------------------------------------
-- A change that moves a live event onto the day
---------------------------------------------------------------------------
select is(pg_temp.approve('open'), 'live', 'the other one is approved');
select pg_temp.call('club', format('select public.partner_event_save(%L, true)',
  jsonb_build_object('event_id', pg_temp.t('open'), 'starts_at', pg_temp.at(15),
    'ends_at', pg_temp.at(18))));
select is(pg_temp.queued('open', 'venue_shut') || ' ' || pg_temp.queued('open', 'approve_held'),
  'true true', 'the move is held back too');
select is(pg_temp.approve('open'), 'venue_shut', 'and can''t be approved');
select ok(not pg_temp.shut('open'), 'the event as members see it is untouched');
select pg_temp.agree('open');
select is(pg_temp.approve('open'), 'live', 'until the café agrees');
select is((select starts_at from public.events where id = pg_temp.t('open')), pg_temp.at(15),
  'and then it moves');
select ok(not pg_temp.shut('open'), 'still taking names');

-- Closed again after that yes: it is a new refusal.
select pg_temp.close(0);
select ok(pg_temp.shut('open') and pg_temp.shut('after'), 'closing again holds them again');

---------------------------------------------------------------------------
-- Waiting for approval when the café closes
---------------------------------------------------------------------------
select pg_temp.send('waiting', 'Still waiting', 3);
select pg_temp.close(3);
select ok(pg_temp.shut('waiting'), 'held where it waits');
select matches((select text from public.ops_alerts
    where dedupe_key = 'cafe_closed_event:' || pg_temp.t('waiting') and resolved_at is null),
  'T880 Corner is closed on .*"Still waiting" by T880 Club is waiting for approval there',
  'staff are not told it is listed');
select is(pg_temp.approve('waiting'), 'venue_shut', 'and it can''t be approved as it is');

-- What members are told, and may do.
select is(public.event_json(pg_temp.t('after'), pg_temp.t('asha')) ->> 'taking_names', 'false',
  'the app hears it takes no names');
select pg_temp.send('later', 'Much later', 5);
select is(pg_temp.approve('later'), 'live', 'an ordinary one');
select is(public.event_json(pg_temp.t('later'), pg_temp.t('asha')) ->> 'taking_names', 'true',
  'takes them');

select pg_temp.call('reviewer', format(
  'select public.admin_event_decide(%L, ''request_changes'', ''Pick another day.'')',
  pg_temp.t('waiting')));
select ok((select resolved_at is not null from public.ops_alerts
    where dedupe_key = 'cafe_closed_event:' || pg_temp.t('waiting')),
  'sent back, there is nothing left to ring about');

-- The café's own event is its own affair.
with e as (insert into public.events (partner_id, city_code, venue_id, title, description,
    starts_at, ends_at, capacity, target_women_share, price_paise, submitted_at)
  values (pg_temp.t('cafe_partner'), 'blr', pg_temp.t('venue'), 'Latte night', 'Ours.',
    pg_temp.at(18), pg_temp.at(21), 20, null, 0, now()) returning venue_shut_at)
select is((select venue_shut_at from e), null, 'its own event is never held');

---------------------------------------------------------------------------
-- The partner switched off
---------------------------------------------------------------------------
select pg_temp.send('standing', 'Standing', 7);
select is(pg_temp.approve('standing'), 'live', 'listed there');
select pg_temp.send('asking', 'Asking', 8);
delete from public.notifications;
select pg_temp.call('owner', format('select public.admin_partner_save(%L)',
  jsonb_build_object('id', pg_temp.t('cafe_partner'), 'is_active', false)));
select ok(pg_temp.shut('standing') and pg_temp.shut('asking'),
  'other hosts'' events there take no names');
select ok((select bool_and(body like '%T880 Corner is not taking events%')
    from public.notifications where kind = 'event_cafe_closed'), 'their host is told');
select matches((select text from public.ops_alerts
    where dedupe_key = 'cafe_closed_event:' || pg_temp.t('standing') and resolved_at is null),
  'T880 Corner was switched off with T880 Cafe Co, when "Standing"', 'and so are staff');
select is((select jsonb_array_length(p #> '{cafes,0,other_events}')
    from jsonb_array_elements(pg_temp.call('owner', 'select public.admin_partners()')) p
    where p ->> 'id' = pg_temp.t('cafe_partner')::text), 5,
  'the partner page names what is there');
select is(pg_temp.ask('owner', format('select public.admin_venue_save(%L)::text',
    jsonb_build_object('id', pg_temp.t('venue'), 'is_active', true))), 'partner_off',
  'it can''t be opened while the partner is off');
select is((select is_active from public.venues where id = pg_temp.t('venue')), false,
  'and stays closed');
select pg_temp.call('owner', format('select public.admin_partner_save(%L)',
  jsonb_build_object('id', pg_temp.t('cafe_partner'), 'is_active', true)));
select is(pg_temp.ask('owner', format('select public.admin_venue_save(%L) ->> ''is_active''',
    jsonb_build_object('id', pg_temp.t('venue'), 'is_active', true))), 'true',
  'and opens once it is on');

select * from finish();
rollback;
