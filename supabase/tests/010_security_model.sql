-- Rules that must hold for every table and function, including ones added later.
begin;
select plan(6);

select is(
  (select coalesce(string_agg(c.relname, ', ' order by c.relname), '')
   from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind in ('r', 'p') and not c.relrowsecurity
     and not exists (select 1 from pg_depend d where d.objid = c.oid and d.deptype = 'e')),
  '', 'every table in public has row-level security');

select is(
  (select coalesce(string_agg(distinct table_name, ', '), '')
   from information_schema.role_table_grants
   where table_schema = 'public' and grantee = 'anon'
     and table_name not in (select c.relname from pg_class c
                            join pg_depend d on d.objid = c.oid and d.deptype = 'e')),
  '', 'anon has no table-wide grants');

select is(
  (select coalesce(string_agg(distinct table_name || ':' || privilege_type, ', '), '')
   from information_schema.role_table_grants
   where table_schema = 'public' and grantee = 'authenticated'
     and privilege_type <> 'SELECT'
     and table_name not in (select c.relname from pg_class c
                            join pg_depend d on d.objid = c.oid and d.deptype = 'e')),
  '', 'authenticated has no table-wide write grants');

-- Functions reachable without signing in. get_shared_date joins the list when
-- share links are built; nothing else may.
select is(
  (select coalesce(string_agg(p.proname, ', ' order by p.proname), '')
   from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not in ('check_code', 'get_public_config', 'get_shared_date')
     and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')),
  '', 'anon can call nothing outside the allow-list');

select is(
  (select coalesce(string_agg(p.proname, ', ' order by p.proname), '')
   from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.prosecdef
     and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
     and not coalesce(p.proconfig::text, '') like '%search_path=%'),
  '', 'every security definer function pins search_path');

select is(
  (select count(*)::int from information_schema.role_table_grants
   where table_schema = 'public' and table_name = 'audit_log' and grantee = 'service_role'
     and privilege_type in ('UPDATE', 'DELETE', 'TRUNCATE')),
  0, 'the audit log is append-only for the service role');

select * from finish();
rollback;
