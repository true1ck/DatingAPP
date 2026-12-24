-- Short ticket codes, typed at the door in either case.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

select set_config('t.host', tests.create_web_user('host@door.test')::text, true);
with p as (
  insert into public.partners (name, kind, city_code, contact_email, vetted_at)
  values ('Door Club', 'run_club', 'blr', 'club@door.test', now()) returning id)
select set_config('t.partner', id::text, true) from p;
insert into public.partner_users (user_id, partner_id) values (pg_temp.t('host'), pg_temp.t('partner'));
with e as (
  insert into public.events (partner_id, city_code, title, starts_at, ends_at, capacity,
    submitted_at, approved_at)
  values (pg_temp.t('partner'), 'blr', 'Door Run', now() + interval '1 hour',
    now() + interval '3 hours', 10, now(), now()) returning id)
select set_config('t.event', id::text, true) from e;

create function pg_temp.guest(p_phone text) returns text language plpgsql as $$
declare v_code text;
begin
  insert into public.event_rsvps (event_id, user_id, status)
  values (pg_temp.t('event'), tests.create_member(p_phone, 'active'), 'going')
  returning ticket_code into v_code;
  return v_code;
end $$;

create function pg_temp.door(p_code text) returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(pg_temp.t('host'));
  begin
    v_out := public.partner_check_in(current_setting('t.event')::uuid, p_code) ->> 'already';
  exception when sqlstate 'P0001' then
    get stacked diagnostics v_out = message_text;
  end;
  perform tests.as_postgres();
  return v_out;
end $$;

select set_config('t.one', pg_temp.guest('919800004401'), true);
select set_config('t.two', pg_temp.guest('919800004402'), true);
select matches(current_setting('t.one'), '^[2-9A-HJ-NP-Z]{6}$',
  'six characters, none that look alike');
select is(pg_temp.door(lower(current_setting('t.one'))), 'false', 'typed in small letters');
select is(pg_temp.door(' ' || substr(current_setting('t.two'), 1, 3) || '-'
  || lower(substr(current_setting('t.two'), 4))), 'false', 'or in two halves');
select is(pg_temp.door('zzzzzz'), 'ticket_invalid', 'a wrong code is still wrong');

-- A code from before keeps working as it was written, capitals and all.
update public.event_rsvps set ticket_code = 'aB3-x_Yz9QkM', checked_in_at = null
where ticket_code = current_setting('t.one');
select is(pg_temp.door('AB3-X_YZ9QKM'), 'ticket_invalid', 'an old code is matched exactly');
select is(pg_temp.door('aB3-x_Yz9QkM'), 'false', 'and still opens the door');

select * from finish();
rollback;
