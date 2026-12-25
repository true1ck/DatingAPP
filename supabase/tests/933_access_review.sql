-- The quarterly staff access review: recorded by an owner, with who held what
-- that day, and asked for when due.
begin;
select no_plan();

create function pg_temp.ask(p_user uuid, p_sql text) returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(p_user);
  begin
    execute p_sql into v_out;
  exception when sqlstate 'P0001' then
    get stacked diagnostics v_out = message_text;
  end;
  perform tests.as_postgres();
  return v_out;
end $$;
create function pg_temp.open_alerts() returns bigint language sql as $$
  select count(*) from public.ops_alerts
  where kind = 'access_review_due' and resolved_at is null;
$$;

-- Only the staff made here.
update public.staff_roles set revoked_at = now() where revoked_at is null;
delete from public.ops_alerts where kind = 'access_review_due';
select set_config('t.owner', tests.create_staff('owner@t933.test', 'owner')::text, true);
select set_config('t.safety', tests.create_staff('safety@t933.test', 'safety')::text, true);

select public.access_review_watch(now() + interval '89 days');
select is(pg_temp.open_alerts(), 0::bigint, 'not due within 90 days of the first role');
select public.access_review_watch(now() + interval '91 days');
select is(pg_temp.open_alerts(), 1::bigint, 'then asked for');
select is(public.alert_roles('access_review_due', 'warn'), '{owner}'::public.staff_role[],
  'of the owner');

select is(pg_temp.ask(current_setting('t.safety')::uuid,
  'select public.admin_access_reviewed()'), 'not_allowed', 'only an owner records it');
select is(pg_temp.ask(current_setting('t.owner')::uuid,
  $$ select public.admin_access_reviewed(repeat('x', 501)) $$), 'too_long', 'with a short note');
select pg_temp.ask(current_setting('t.owner')::uuid,
  $$ select public.admin_access_reviewed('Removed nobody.') $$);
select is(pg_temp.open_alerts(), 0::bigint, 'recording it closes the reminder');
select is(
  (select jsonb_array_length(meta -> 'staff') from public.audit_log
   where action = 'access_reviewed' and actor_id = current_setting('t.owner')::uuid), 2,
  'and notes who held a role that day');
select is(
  pg_temp.ask(current_setting('t.owner')::uuid, 'select public.admin_access_review()')::jsonb
    #>> '{last,note}', 'Removed nobody.', 'the last one is shown');
select public.access_review_watch(now() + interval '91 days');
select is(pg_temp.open_alerts(), 1::bigint, 'and asked again a quarter later');

select * from finish();
rollback;
