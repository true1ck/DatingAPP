-- A host names a code, switches it off and on, and is told what is wrong.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

update public.cities set is_open = true where code = 'blr';
select set_config('t.host', tests.create_web_user('host@codes.test')::text, true);
select set_config('t.other', tests.create_web_user('other@codes.test')::text, true);
with p as (
  insert into public.partners (name, kind, city_code, contact_email)
  values ('Codes Club', 'run_club', 'blr', 'club@codes.test') returning id)
select set_config('t.partner', id::text, true) from p;
with p as (
  insert into public.partners (name, kind, city_code, contact_email)
  values ('Other Club', 'cafe', 'blr', 'other@codes.test') returning id)
select set_config('t.rival', id::text, true) from p;
insert into public.partner_users (user_id, partner_id)
values (pg_temp.t('host'), pg_temp.t('partner')), (pg_temp.t('other'), pg_temp.t('rival'));
with e as (
  insert into public.events (partner_id, city_code, title, starts_at, ends_at, capacity)
  values (pg_temp.t('partner'), 'blr', 'Off Run', now() + interval '1 day',
    now() + interval '2 days', 10) returning id)
select set_config('t.event', id::text, true) from e;

-- The answer, or the refusal's code.
create function pg_temp.ask(p_who text, p_sql text) returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(current_setting('t.' || p_who)::uuid);
  begin
    execute p_sql into v_out;
  exception when sqlstate 'P0001' then
    get stacked diagnostics v_out = message_text;
  end;
  perform tests.as_postgres();
  return v_out;
end $$;

select is(pg_temp.ask('host', $$ select public.partner_code_create('FLYER1',
  label => '  Flyer at the counter ') ->> 'label' $$), 'Flyer at the counter', 'a code has a name');
select is(pg_temp.ask('host', $$ select public.partner_code_create('क ख') $$), 'invalid_code',
  'a word in another script');
select is(pg_temp.ask('host', $$ select public.partner_code_create(max_uses => 0) $$),
  'invalid_limit', 'an impossible limit is said to be the limit');
select is(pg_temp.ask('host', $$ select public.partner_code_create(label => repeat('x', 41)) $$),
  'invalid_label', 'a name too long');

select is(pg_temp.ask('host', $$ select public.partner_code_set_active('flyer1', false)
  ->> 'can_switch_on' $$), 'true', 'switched off by the host, who can switch it on again');
select throws_ok($$ select public.code_info('FLYER1') $$, 'P0001', 'code_expired',
  'and it no longer lets anyone in');
select is(pg_temp.ask('other', $$ select public.partner_code_set_active('FLYER1', true) $$),
  'not_found', 'not someone else''s');
select is(pg_temp.ask('host', $$ select public.partner_code_set_active('FLYER1', true)
  ->> 'is_active' $$), 'true', 'on again');
select lives_ok($$ select public.code_info('FLYER1') $$, 'and working');
select is((select count(*)::int from public.audit_log where action = 'partner_code_switch'), 2,
  'both are on the record');

-- One whose event was cancelled stays stopped.
select pg_temp.ask('host', format($$ select public.partner_code_create('OFFRUN', %L) $$,
  pg_temp.t('event')));
select public.cancel_event(pg_temp.t('event'), 'Rain.');
select is(pg_temp.ask('host', $$ select public.partner_code_set_active('OFFRUN', true) $$),
  'code_stopped', 'a cancelled event''s code can''t be switched on');

select * from finish();
rollback;
