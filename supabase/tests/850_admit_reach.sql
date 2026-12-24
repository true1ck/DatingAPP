-- Letting someone in by hand says how they will hear of it.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

create function pg_temp.keep(p_name text, p_id uuid) returns void language sql as $$
  select set_config('t.' || p_name, p_id::text, true);
$$;

-- Waiting for p_minutes already, and what the owner is told on letting them in.
create function pg_temp.admit(p_phone text, p_minutes int default 60) returns text
language plpgsql as $$
declare v_id uuid; v_out jsonb;
begin
  insert into public.waitlist (phone_e164, city_code, gender, created_at)
  values (p_phone, 'blr', 'man', now() - make_interval(mins => p_minutes))
  returning id into v_id;
  perform tests.authenticate(pg_temp.t('owner'));
  v_out := public.admin_admit_one(v_id);
  perform tests.as_postgres();
  return v_out ->> 'told';
end $$;

select pg_temp.keep('owner', tests.create_staff('own850@test.invalid', 'owner'));
select tests.create_member('+919785000001', 'phone_verified', 'man');
select tests.create_member('+919785000002', 'phone_verified', 'man');
select pg_temp.keep('app', tests.create_member('+919785000003', 'phone_verified', 'man'));
select tests.create_member('+919785000004', 'phone_verified', 'man');
insert into public.devices (user_id, platform, fcm_token)
values (pg_temp.t('app'), 'android', 'token-850');
update public.notification_templates set dlt_template_id = null
where kind = 'waitlist_admitted' and channel = 'sms';

select is(pg_temp.admit('+919785000001'), 'nothing',
  'no app notifications and no text template: nothing tells them');
select is(pg_temp.admit('+919785000003'), 'push', 'their app gets a notification');
-- They were shown a place in the line, and may have closed the app on it.
select is(pg_temp.admit('+919785000004', 0), 'nothing', 'joining just now changes nothing');
select is((select count(*)::int from public.notifications n join public.private_details d using (user_id)
  where d.phone_e164 = '+919785000004' and n.kind = 'waitlist_admitted'), 1,
  'the word is sent to someone who joined a moment ago too');
update public.notification_templates set dlt_template_id = 'tpl-850'
where kind = 'waitlist_admitted' and channel = 'sms';
select is(pg_temp.admit('+919785000002'), 'sms', 'with a template they get a text');
select is(pg_temp.admit('+919785000099'), 'nothing', 'no account, nothing to send');

select * from finish();
rollback;
