-- The member page says who cancelled a date and why, who asked for, made and
-- fetched a copy of someone's data, and who deleted the account and why.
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
create function pg_temp.page(p_who text, p_member text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.admin_member(%L)', pg_temp.t(p_member)));
$$;
-- The history's entry for one action.
create function pg_temp.entry(p_page jsonb, p_action text) returns jsonb language sql as $$
  select e from jsonb_array_elements(p_page -> 'audit') as e where e ->> 'action' = p_action
  limit 1;
$$;

select set_config('t.safety', tests.create_staff('safety@t831.test', 'safety')::text, true);
select set_config('t.support', tests.create_staff('support@t831.test', 'support')::text, true);
select set_config('t.owner', tests.create_staff('owner@t831.test', 'owner')::text, true);
select set_config('t.asha', tests.create_member('919800008311', 'active', 'woman')::text, true);
select set_config('t.ravi', tests.create_member('919800008312', 'active', 'man')::text, true);
select set_config('t.nameless', tests.create_member('919800008313', 'id_verified')::text, true);
update public.profiles set first_name = 'Ravi' where id = pg_temp.t('ravi');
update public.profiles set first_name = '' where id = pg_temp.t('nameless');
select set_config('t.intro', tests.create_intro(pg_temp.t('asha'), pg_temp.t('ravi'),
  'mutual')::text, true);
select set_config('t.date', tests.create_date(pg_temp.t('intro'))::text, true);

select pg_temp.call('safety', format(
  'select public.admin_cancel_date(%L, ''Booked at the wrong cafe'')', pg_temp.t('date')));
select set_config('t.copy', pg_temp.call('support', format(
  'select public.admin_request_export(%L, ''They wrote in by mail'')', pg_temp.t('asha')))
  ->> 'request_id', true);
update public.data_requests set status = 'done', file_path = 'x/t831.html',
  completed_at = now() where id = pg_temp.t('copy');
select pg_temp.call('support', format(
  'select public.admin_delete_member(%L, ''Asked us on the phone'')', pg_temp.t('asha')));
select pg_temp.call('owner', format('select to_jsonb(public.admin_export_file(%L))',
  pg_temp.t('copy')));

select set_config('t.page', pg_temp.page('support', 'asha')::text, true);
create temp view page as select current_setting('t.page')::jsonb as p;

select is((select pg_temp.entry(p, 'date_cancelled') #>> '{meta,note}' from page),
  'Booked at the wrong cafe', 'why the date was cancelled');
select is((select pg_temp.entry(p, 'date_cancelled') ->> 'by' from page), 'safety@t831.test',
  'and who did it');
select is((select pg_temp.entry(p, 'date_cancelled') #>> '{date,with,first_name}' from page),
  'Ravi', 'which date it was');
select is((select p #>> '{dates,0,cancel_note}' from page), 'Booked at the wrong cafe',
  'on the date itself too');
select is((select pg_temp.entry(p, 'export_requested') ->> 'by' from page), 'support@t831.test',
  'who asked for the copy');
select is((select pg_temp.entry(p, 'export_made') ->> 'actor_kind' from page), 'system',
  'that it was made');
select is((select pg_temp.entry(p, 'export_downloaded') ->> 'by' from page), 'owner@t831.test',
  'who downloaded it');
select is((select pg_temp.entry(p, 'member_deletion_ordered') ->> 'by' from page),
  'support@t831.test', 'who deleted the account');
select is((select pg_temp.entry(p, 'member_deletion_ordered') #>> '{meta,reason}' from page),
  'Asked us on the phone', 'and why');
select is((select (p #>> '{account,deletion_days}')::int from page), 30,
  'how long a deletion waits');
select is((select count(*)::int from page, jsonb_array_elements(p -> 'audit') as e
  where e ->> 'action' = 'member_viewed'), 1, 'earlier views are not listed');
select is((select count(*)::int from jsonb_array_elements(pg_temp.page('safety', 'ravi') -> 'audit') e
  where e ->> 'action' = 'date_cancelled'), 1, 'the other person''s page says it too');
select is(pg_temp.page('support', 'nameless') #> '{profile,first_name}', 'null'::jsonb,
  'no name is not an empty one');

select * from finish();
rollback;
