-- A report keeps who raised it once the account is erased, and a date put back
-- to choosing a time stays on the report while the urgent alert about it stops.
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
create function pg_temp.report(p_name text) returns jsonb language sql as $$
  select pg_temp.call('safety', format('select public.admin_report(%L)', pg_temp.t(p_name)));
$$;
create function pg_temp.open_alerts(p_report text) returns int language sql as $$
  select count(*)::int from public.ops_alerts
  where kind = 'reported_has_dates' and resolved_at is null
    and context ->> 'report_id' = current_setting('t.' || p_report);
$$;

select set_config('t.safety', tests.create_staff('safety@t873.test', 'safety')::text, true);
select set_config('t.reviewer', tests.create_staff('reviewer@t873.test', 'reviewer')::text, true);

---------------------------------------------------------------------------
-- A reviewer's concern, and the account erased
---------------------------------------------------------------------------
select set_config('t.kid', tests.create_member('919800008731', 'active', 'man')::text, true);
update public.profiles set first_name = 'Kiran' where id = pg_temp.t('kid');
select set_config('t.flag', pg_temp.call('reviewer', format(
  'select public.admin_review_flag(%L, ''underage'', ''Looks about seventeen'')',
  pg_temp.t('kid'))) ->> 'report_id', true);
-- Safety closes it, and the erasure runs.
update public.reports set status = 'actioned', resolution = 'underage: Told us on a call',
  resolved_at = now() where id = pg_temp.t('flag');
update public.profiles set onboarding_state = 'deleted', deleted_at = now(), erase_after = now()
where id = pg_temp.t('kid');
select ok(public.erase_member(pg_temp.t('kid')), 'erased');
select is((select reported_id from public.reports where id = pg_temp.t('flag')), null,
  'the report no longer points at them');
select is(pg_temp.report('flag') #>> '{raised_by_staff,by}', 'reviewer@t873.test',
  'but still says which reviewer sent it');
select is(pg_temp.report('flag') ->> 'details', 'Looks about seventeen', 'and what they wrote');
select ok(not pg_temp.report('flag') ? 'by_member', 'not as a member''s');
select is(pg_temp.call('reviewer', 'select public.admin_sent_to_safety()') #>> '{0,decision}',
  'underage', 'the reviewer still sees what became of it');
select is(pg_temp.call('reviewer', 'select public.admin_sent_to_safety()') #>> '{0,user_id}',
  null, 'about an account that is gone');

-- A held item sent on goes with the account; the log still says who sent it.
select set_config('t.other', tests.create_member('919800008732', 'active', 'man')::text, true);
with q as (insert into public.moderation_queue (item_type, item_id, user_id, reason)
  values ('profile', pg_temp.t('other'), pg_temp.t('other'), 'name_mismatch') returning id)
select set_config('t.queued', id::text, true) from q;
select set_config('t.held', pg_temp.call('reviewer', format(
  'select public.admin_moderate_to_safety(%L, ''fake'', ''Not their photo'')',
  pg_temp.t('queued'))) ->> 'report_id', true);
update public.profiles set onboarding_state = 'deleted', deleted_at = now(), erase_after = now()
where id = pg_temp.t('other');
update public.reports set status = 'actioned', resolution = 'ban: fake', resolved_at = now()
where id = pg_temp.t('held');
select ok(public.erase_member(pg_temp.t('other')), 'erased too');
select is(pg_temp.report('held') #>> '{raised_by_staff,by}', 'reviewer@t873.test',
  'a held item''s report keeps its reviewer');

-- A member's own report, their account erased, is not the server's.
select set_config('t.asha', tests.create_member('919800008733', 'active', 'woman')::text, true);
select set_config('t.ravi', tests.create_member('919800008734', 'active', 'man')::text, true);
select set_config('t.own', public.file_report(pg_temp.t('asha'), pg_temp.t('ravi'), 'profile',
  pg_temp.t('ravi'), 'other', 'Rude', 'p2')::text, true);
update public.profiles set onboarding_state = 'deleted', deleted_at = now(), erase_after = now()
where id = pg_temp.t('asha');
select ok(public.erase_member(pg_temp.t('asha')), 'the reporter is erased');
select is(pg_temp.report('own') ->> 'by_member', 'true', 'it stays a member''s report');
select is(pg_temp.report('own') #>> '{raised_by_staff}', null, 'not a reviewer''s');

---------------------------------------------------------------------------
-- A date put back while the report is open
---------------------------------------------------------------------------
select set_config('t.nisha', tests.create_member('919800008735', 'active', 'woman')::text, true);
select set_config('t.farhan', tests.create_member('919800008736', 'active', 'man')::text, true);
select set_config('t.meera', tests.create_member('919800008737', 'active', 'woman')::text, true);
select set_config('t.date', tests.create_date(tests.create_intro(pg_temp.t('nisha'),
  pg_temp.t('farhan'), 'mutual'))::text, true);
select set_config('t.scam', public.file_report(null, pg_temp.t('farhan'), 'chat', null, 'scam',
  'Asked for money', 'p1')::text, true);
select is(pg_temp.open_alerts('scam'), 1, 'a date is booked: decide');

select public.withdraw_slot((select slot_id from public.dates where id = pg_temp.t('date')));
select is(pg_temp.open_alerts('scam'), 0, 'the café took the time back: nothing is booked');
select is(pg_temp.report('scam') #>> '{other_dates,0,status}', 'pending_slot',
  'the report still lists the date');
select is(pg_temp.report('scam') #>> '{other_dates,0,starts_at}', null, 'with no time');
select is(pg_temp.report('scam') ->> 'reported_held', 'true',
  'and says they cannot be booked');
select pg_temp.call('safety', format('select public.admin_cancel_date(%L, ''Asked for money'')',
  pg_temp.t('date')));
select is(jsonb_array_length(pg_temp.report('scam') -> 'other_dates'), 0,
  'safety can end it there');

-- With another date still booked the alert stays, until its time has come.
select set_config('t.date2', tests.create_date(tests.create_intro(pg_temp.t('meera'),
  pg_temp.t('farhan'), 'mutual'))::text, true);
select set_config('t.more', public.file_report(null, pg_temp.t('farhan'), 'profile',
  pg_temp.t('farhan'), 'fake', 'Again', 'p1')::text, true);
select public.resolve_moot_date_alerts();
select is(pg_temp.open_alerts('more'), 1, 'still booked');
update public.venue_slots set starts_at = now() - interval '1 minute'
where id = (select slot_id from public.dates where id = pg_temp.t('date2'));
select count(*) from public.claim_alerts(100);
select is(pg_temp.open_alerts('more'), 0, 'nothing is sent about a time gone by');

select * from finish();
rollback;
