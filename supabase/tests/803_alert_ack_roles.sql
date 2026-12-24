begin;
select plan(6);

select set_config('t.analyst', tests.create_staff('analyst@t803.test', 'analyst')::text, true);
select set_config('t.reviewer', tests.create_staff('reviewer@t803.test', 'reviewer')::text, true);
select set_config('t.support', tests.create_staff('support@t803.test', 'support')::text, true);
select set_config('t.safety', tests.create_staff('safety@t803.test', 'safety')::text, true);
select public.raise_alert('report_p1', 'warn', 't803-report', 'A P1 report is waiting.');
select public.raise_alert('support_safety', 'warn', 't803-support', 'A safety message waits.');
select public.raise_alert('slots_low', 'warn', 't803-slots', 'A café is nearly out of times.');
select set_config('t.about_' || split_part(dedupe_key, '-', 2), id::text, true)
from public.ops_alerts where dedupe_key like 't803-%';

create function pg_temp.ack(p_who text, p_alert text) returns text language plpgsql as $$
begin
  perform tests.authenticate(current_setting('t.' || p_who)::uuid);
  begin
    perform public.admin_ack_alert(current_setting('t.about_' || p_alert)::uuid);
  exception when sqlstate 'P0001' then
    perform tests.as_postgres();
    return sqlerrm;
  end;
  perform tests.as_postgres();
  return 'taken';
end $$;

select is(pg_temp.ack('analyst', 'slots'), 'not_allowed', 'the analyst takes nothing');
select is(pg_temp.ack('reviewer', 'report'), 'not_allowed',
  'a waiting report is for those who can open it');
select is(pg_temp.ack('support', 'report'), 'not_allowed', 'not support either');
select is(pg_temp.ack('support', 'support'), 'taken', 'support takes a safety message');
select is(pg_temp.ack('reviewer', 'slots'), 'taken', 'other warnings are anyone''s who works');
select is(pg_temp.ack('safety', 'report'), 'taken', 'safety takes the report');

select * from finish();
rollback;
