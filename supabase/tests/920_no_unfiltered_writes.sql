-- The API connects as a role that loads safeupdate, which refuses an UPDATE or
-- DELETE with no WHERE. These tests run without it, so the function bodies are
-- read instead: each such statement needs a WHERE of its own, not one of a
-- subquery inside it.
begin;
select no_plan();

create function pg_temp.unfiltered(p_src text) returns setof text language plpgsql as $$
declare
  -- Comments and quoted text say nothing about the statement.
  v text := lower(regexp_replace(regexp_replace(regexp_replace(p_src,
    '--[^\n]*', '', 'g'), '/\*.*?\*/', '', 'g'), '''([^'']|'''')*''', '''''', 'g'));
  c_start constant text :=
    '\m(update\s+(only\s+)?[a-z_][a-z0-9_."]*(\s+(as\s+)?(?!set\M)[a-z_][a-z0-9_]*)?\s+set'
    || '|delete\s+from)\M';
  v_from int := 1;
  v_at int;
  v_i int;
  v_depth int;
  v_ch text;
  v_found boolean;
begin
  loop
    v_at := regexp_instr(v, c_start, v_from);
    exit when v_at = 0;
    v_from := v_at + 6;
    -- "on conflict do update set" is part of an insert.
    continue when substr(v, greatest(1, v_at - 12), least(12, v_at - 1)) ~ '\mdo\s+$';
    v_depth := 0;
    v_found := false;
    v_i := v_at;
    while v_i <= length(v) loop
      v_ch := substr(v, v_i, 1);
      if v_ch = '(' then
        v_depth := v_depth + 1;
      elsif v_ch = ')' then
        v_depth := v_depth - 1;
        exit when v_depth < 0;
      elsif v_ch = ';' and v_depth = 0 then
        exit;
      elsif v_depth = 0 and v_ch = 'w' and substr(v, v_i - 1, 7) ~ '^\Wwhere\M' then
        v_found := true;
        exit;
      end if;
      v_i := v_i + 1;
    end loop;
    if not v_found then
      return next regexp_replace(substr(v, v_at, 60), '\s+', ' ', 'g');
    end if;
  end loop;
end $$;

-- The reader itself, on what it has to tell apart.
select is((select count(*)::int from pg_temp.unfiltered(src)), found, name)
from (values
  ('a bare update', 'update public.a set x = 1;', 1),
  ('a filtered one', 'update public.a set x = 1 where y;', 0),
  ('a where in a subquery only', 'update a set x = (select 1 from b where b.y);', 1),
  ('a delete inside a with', 'with t as (delete from a returning *) select * from t where true;', 1),
  ('on conflict', 'insert into a values (1) on conflict (x) do update set x = 2;', 0),
  ('the next statement''s where', 'delete from a; select 1 from b where true;', 1),
  ('a comment', 'update a x set y = 1 from b where x.id = b.id; -- update c set d = 1', 0),
  ('a quoted where', 'select * from a for update; update a set y = ''where'';', 1)
) t(name, src, found);

select is(
  (select coalesce(string_agg(n.nspname || '.' || p.proname || ': ' || u, E'\n'
                              order by 1), '')
   from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   join pg_language l on l.oid = p.prolang,
   lateral pg_temp.unfiltered(p.prosrc) u
   where l.lanname in ('plpgsql', 'sql')
     and n.nspname not in ('pg_catalog', 'information_schema')
     and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')),
  '', 'no function writes to a whole table');

select * from finish();
rollback;
