-- Extensions, then a default-deny privilege baseline for everything created later.

create extension if not exists pgcrypto with schema extensions;
create extension if not exists citext with schema extensions;
create extension if not exists vector with schema extensions;
create extension if not exists postgis with schema extensions;
create extension if not exists pg_cron with schema pg_catalog;
create extension if not exists pg_net with schema extensions;
create extension if not exists pgmq;

-- Supabase grants anon and authenticated full access to every new table and
-- function in public. Turn that off: each later migration grants exactly what
-- the client needs, and RLS narrows it further (docs/adr/0001-security-model.md).
-- This must come after the extensions so their functions stay callable.
alter default privileges for role postgres in schema public
  revoke all on tables from anon, authenticated;
alter default privileges for role postgres in schema public
  revoke all on sequences from anon, authenticated;
alter default privileges for role postgres in schema public
  revoke all on functions from anon, authenticated;
alter default privileges for role postgres
  revoke execute on functions from public;
