-- Help at any time, telling a member they are suspended, and the safety team's
-- records on reports and incidents.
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

-- A booked date between two members at a time counted from now.
create function pg_temp.date(p_name text, p_one text, p_two text, p_in interval)
returns void language plpgsql as $$
declare
  v_intro uuid := tests.create_intro(pg_temp.t(p_one), pg_temp.t(p_two), 'mutual');
  v_date uuid;
  v_slot uuid;
begin
  insert into public.venue_slots (venue_id, starts_at, capacity)
  values (pg_temp.t('venue'), date_trunc('minute', now()) + p_in, 4) returning id into v_slot;
  v_date := tests.create_date(v_intro);
  update public.dates set status = 'booked', slot_id = v_slot where id = v_date;
  perform pg_temp.keep(p_name, v_date);
end $$;

create function pg_temp.help(p_who text, p_date text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.checkin(%L, ''need_help'')',
    pg_temp.t(p_date)));
$$;

create function pg_temp.rows(p_date text, p_who text) returns text language sql as $$
  select string_agg(case when c.outside_window then 'outside' else 'day' end || ':'
      || coalesce(c.answer, '-') || ':' || (c.escalated_at is not null), ' '
      order by c.outside_window)
  from public.date_checkins c
  where c.date_id = pg_temp.t(p_date) and c.user_id = pg_temp.t(p_who);
$$;

create function pg_temp.told(p_who text, p_kind text) returns int language sql as $$
  select count(*)::int from public.notifications
  where user_id = pg_temp.t(p_who) and kind = p_kind;
$$;

grant execute on function pg_temp.t(text) to authenticated;

with v as (
  insert into public.venues (name, city_code, area_id, address)
  select 'Third Wave', 'blr', id, '1 Test Road' from public.areas
  where city_code = 'blr' order by name limit 1
  returning id)
select pg_temp.keep('venue', id) from v;

select pg_temp.keep('safety', tests.create_staff('saf243@test.invalid', 'safety'));
select pg_temp.keep('support', tests.create_staff('sup243@test.invalid', 'support'));
select pg_temp.keep('asha', tests.create_member('+919724300001', 'active'));
select pg_temp.keep('ravi', tests.create_member('+919724300002', 'active', 'man'));
select pg_temp.keep('mira', tests.create_member('+919724300003', 'active'));
select pg_temp.keep('arun', tests.create_member('+919724300004', 'active', 'man'));

---------------------------------------------------------------------------
-- Help, days before the date
---------------------------------------------------------------------------
select pg_temp.date('d1', 'asha', 'ravi', interval '3 days');
select pg_temp.refused('asha', format('select public.checkin(%L, ''all_good'')',
  pg_temp.t('d1')), 'not_today', 'checking in still waits for the day');
select is(pg_temp.help('asha', 'd1') #>> '{checkin,answer}', 'need_help',
  'help can be asked for at any time');
select is(pg_temp.rows('d1', 'asha'), 'day:-:false outside:need_help:true',
  'kept apart from the check-in on the day');
select is((select priority::text from public.date_checkins
  where date_id = pg_temp.t('d1') and outside_window), 'p0', 'at P0');
select is((select count(*)::int from public.ops_alerts
  where kind = 'checkin_help' and resolved_at is null), 1, 'with the urgent alert');
select is(pg_temp.call('asha', 'select public.get_dates()')
  #>> '{upcoming,0,checkin,answer}', 'need_help', 'the date shows the open request');
select pg_temp.help('asha', 'd1');
select is((select count(*)::int from public.date_checkins
  where date_id = pg_temp.t('d1') and user_id = pg_temp.t('asha')), 2,
  'pressing again adds nothing');

select pg_temp.run('safety', format(
  'select public.admin_checkin_resolve(%L, ''safe'', ''Spoke to her.'')',
  (select id from public.date_checkins where date_id = pg_temp.t('d1') and outside_window)));
select is(pg_temp.call('asha', 'select public.get_dates()')
  #>> '{upcoming,0,checkin,answer}', null, 'once handled the date is back to normal');
-- And the check-in on the day still runs.
select public.run_checkins((select due_at + interval '31 minutes' from public.date_checkins
  where date_id = pg_temp.t('d1') and user_id = pg_temp.t('asha') and not outside_window));
select is((select reason from public.date_checkins
  where date_id = pg_temp.t('d1') and user_id = pg_temp.t('asha') and not outside_window),
  'missed', 'a missed check-in is still noticed');

-- After blocking, the date is called off; help is still there.
select pg_temp.date('d2', 'mira', 'arun', interval '2 days');
update public.dates set status = 'cancelled', cancelled_at = now() where id = pg_temp.t('d2');
select is(pg_temp.help('mira', 'd2') #>> '{checkin,answer}', 'need_help',
  'also for a date just called off');

-- The friend's link follows the open request.
select pg_temp.date('d3', 'mira', 'ravi', interval '4 days');
insert into public.share_links (token, user_id, date_id, expires_at)
values ('tok243tok243tok243tok243', pg_temp.t('mira'), pg_temp.t('d3'), now() + interval '5 days');
select is(public.get_shared_date('tok243tok243tok243tok243') ->> 'checkin', 'not_due',
  'quiet before the day');
select pg_temp.help('mira', 'd3');
select is(public.get_shared_date('tok243tok243tok243tok243') ->> 'checkin', 'following_up',
  'and says we are following up');

---------------------------------------------------------------------------
-- Suspended, and lifted
---------------------------------------------------------------------------
select pg_temp.run('safety', format(
  'select public.admin_suspend(%L, ''Under review.'')', pg_temp.t('arun')));
select is((select string_agg(channel || ':' || critical::text || ':' || route, ' ')
  from public.notifications where user_id = pg_temp.t('arun') and kind = 'account_suspended'),
  'push:false:/you/help', 'they are told');
select is((select count(*)::int from public.notifications
   where user_id = pg_temp.t('arun') and channel = 'sms' and kind = 'action_needed'
     and payload ->> 'dedupe' like 'account_suspended:%'), 1,
  'and by text, since no phone of theirs takes push');
select is(pg_temp.call('arun', 'select public.get_week_intros()')
  - 'intros' - 'next_drop_at' - 'last_drop' - 'matching_open' - 'reveal' - 'paused' - 'had_intros',
  '{"suspended": true, "on_hold": true}'::jsonb, 'the app is told which it is');
select pg_temp.run('safety', format(
  'select public.admin_suspend(%L, ''Still under review.'')', pg_temp.t('arun')));
select is(pg_temp.told('arun', 'account_suspended'), 1, 'once');
-- It has gone out, as it does within a minute by day.
update public.notifications set sent_at = now()
where user_id = pg_temp.t('arun') and sent_at is null;
select pg_temp.run('safety', format(
  'select public.admin_unsuspend(%L, ''Nothing in it.'')', pg_temp.t('arun')));
select is(pg_temp.told('arun', 'account_restored'), 1, 'and told when it is lifted');
select is((select count(*)::int from public.notifications
   where user_id = pg_temp.t('arun') and channel = 'sms' and kind = 'action_needed'
     and payload ->> 'dedupe' like 'account_restored:%'), 1, 'and by text too');

-- On hold for an open report, not suspended.
insert into public.reports (reporter_id, reported_id, context_type, category, priority,
  respond_by)
values (pg_temp.t('mira'), pg_temp.t('arun'), 'profile', 'harassment', 'p1',
  now() + interval '4 hours');
select is(pg_temp.call('arun', 'select public.get_week_intros()')
  - 'intros' - 'next_drop_at' - 'last_drop' - 'matching_open' - 'reveal' - 'paused' - 'had_intros',
  '{"suspended": false, "on_hold": true}'::jsonb, 'a hold isn''t a suspension');
select is(pg_temp.told('arun', 'account_suspended'), 1, 'and says nothing of the kind');

---------------------------------------------------------------------------
-- Notes, priority and waiting
---------------------------------------------------------------------------
select pg_temp.keep('report', (select id from public.reports
  where reported_id = pg_temp.t('arun')));
select pg_temp.refused('safety', format(
  'select public.admin_report_update(%L, priority => ''p0'')', pg_temp.t('report')),
  'note_required', 'a priority change says why');
select is(pg_temp.call('safety', format(
  'select public.admin_report_update(%L, ''Says he has her address.'', ''p0'', true)',
  pg_temp.t('report'))) ->> 'priority', 'p0', 'raised');
select ok((select respond_by <= now() + interval '15 minutes' from public.reports
  where id = pg_temp.t('report')), 'with the shorter time from now');
select is((select count(*)::int from public.ops_alerts
  where kind = 'report_p0' and resolved_at is null), 1, 'and the page');
select is(pg_temp.call('safety', format('select public.admin_report(%L)',
  pg_temp.t('report'))) #>> '{notes,0,by}', 'saf243@test.invalid', 'notes carry a name');
select pg_temp.refused('support', format(
  'select public.admin_report_update(%L, ''Hello.'')', pg_temp.t('report')), 'not_allowed',
  'only safety work on reports');

---------------------------------------------------------------------------
-- What became of the date, and closed incidents
---------------------------------------------------------------------------
select is(pg_temp.call('safety', format('select public.admin_report(%L)',
  pg_temp.t('report'))) #>> '{date,status}', 'cancelled', 'the report says the date is off');
select ok((select x ->> 'outcome' = 'safe' and x ->> 'note' = 'Spoke to her.'
  from jsonb_array_elements(pg_temp.call('safety',
    'select public.admin_closed_incidents()')) x
  where x ->> 'date_id' = pg_temp.t('d1')::text), 'closed incidents can be read again');
select pg_temp.refused('support', 'select public.admin_closed_incidents()', 'not_allowed',
  'by safety only');

---------------------------------------------------------------------------
-- Taking back a penalty
---------------------------------------------------------------------------
select pg_temp.refused('safety', format(
  'select public.admin_lift_penalty(%L, ''A mistake.'')', pg_temp.t('asha')),
  'nothing_to_lift', 'nothing to lift');
update public.profiles set cooldown_until = now() + interval '20 days', reliability = 0.8
where id = pg_temp.t('ravi');
select pg_temp.run('safety', format(
  'select public.admin_lift_penalty(%L, ''She confirms he came.'')', pg_temp.t('ravi')));
select is((select cooldown_until from public.profiles where id = pg_temp.t('ravi')), null,
  'introductions are no longer paused');
insert into public.feedback (date_id, user_id, showed_up, no_show_outcome)
values (pg_temp.t('d1'), pg_temp.t('asha'), false, 'penalty');
select pg_temp.run('safety', format(
  'select public.admin_lift_penalty(%L, ''He was there.'', %L)',
  pg_temp.t('ravi'), pg_temp.t('d1')));
select is((select f.no_show_outcome || ' ' || (p.reliability = 1) from public.feedback f,
    public.profiles p where f.date_id = pg_temp.t('d1') and p.id = pg_temp.t('ravi')),
  'lifted true', 'the no-show and its mark are taken back');

select * from finish();
rollback;
