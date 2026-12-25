-- "Send now" for a large city must not be cut off by the API's time limit. A
-- migration that replaces the function has to keep the setting.
begin;
select plan(1);
select ok((select 'statement_timeout=120s' = any (p.proconfig) from pg_proc p
           where p.oid = 'public.admin_send_drop(uuid)'::regprocedure),
  'the staff send has its own time limit');
select * from finish();
rollback;
