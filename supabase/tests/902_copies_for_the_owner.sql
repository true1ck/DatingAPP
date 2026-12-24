-- Another person's copy is the owner's alone to download, whatever state the
-- account is in and however it got there: support may close an account and ask
-- for its copy, and still reads none of it.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
-- What a signed-in person gets for the copy: the path, or why not.
create function pg_temp.fetch(p_who text) returns text language plpgsql as $$
declare v_path text;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  v_path := public.admin_export_file(pg_temp.t('request'));
  perform tests.as_postgres();
  return v_path;
exception when sqlstate 'P0001' then
  return sqlerrm;
end $$;
-- How many of the copy's files Storage would show them.
create function pg_temp.files(p_who text) returns int language plpgsql as $$
declare v_n int;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  select count(*) into v_n from storage.objects
  where bucket_id = 'exports' and name = current_setting('t.path');
  perform tests.as_postgres();
  return v_n;
end $$;
grant execute on function pg_temp.t(text) to authenticated;

select set_config('t.' || r, tests.create_staff(r || '@t902.test', r::public.staff_role)::text,
  true)
from unnest(array['owner', 'support', 'safety', 'reviewer', 'analyst']) r;
select set_config('t.meera', tests.create_member('919800009021', 'active')::text, true);
select set_config('t.path', current_setting('t.meera') || '/copy.html', true);

-- Support closes an account that works, then asks for its copy.
select tests.authenticate(pg_temp.t('support'));
select public.admin_delete_member(pg_temp.t('meera'), 'Asked by phone.');
select set_config('t.request', public.admin_request_export(pg_temp.t('meera'), 'Asked by phone.')
  ->> 'request_id', true);
select tests.as_postgres();
update public.data_requests set status = 'processing' where id = pg_temp.t('request');
select public.finish_export(pg_temp.t('request'), current_setting('t.path'), null);
insert into storage.objects (bucket_id, name) values ('exports', current_setting('t.path'));

select is(pg_temp.fetch(r), 'not_allowed', r || ' may not download it')
from unnest(array['support', 'safety', 'reviewer', 'analyst']) r;
select is(pg_temp.files(r), 0, 'nor does storage give ' || r || ' the file')
from unnest(array['support', 'safety', 'reviewer', 'analyst', 'meera']) r;
select is(pg_temp.files('owner'), 1, 'it gives the owner');
select is(pg_temp.fetch('owner'), current_setting('t.path'), 'who downloads it');
select is((select count(*)::int from public.audit_log
  where action = 'export_downloaded' and target_id = pg_temp.t('request')::text), 1,
  'which is recorded');

-- A banned account, the same.
update public.profiles set onboarding_state = 'banned' where id = pg_temp.t('meera');
select is(pg_temp.fetch('support'), 'not_allowed', 'banned: not support');
select is(pg_temp.files('support'), 0, 'nor its file');
select is(pg_temp.fetch('owner'), current_setting('t.path'), 'banned: the owner');

-- Brought back to life, it is nobody's to download but the member's, in the app.
update public.profiles set onboarding_state = 'active', erase_after = null
where id = pg_temp.t('meera');
select is(pg_temp.fetch('owner'), 'not_found', 'an account that can sign in: not even the owner');
select is(pg_temp.files(r), 0, 'no file for ' || r)
from unnest(array['owner', 'support']) r;
select is(public.export_file(pg_temp.t('meera'), pg_temp.t('request')),
  current_setting('t.path'), 'the member fetches their own');

select * from finish();
rollback;
