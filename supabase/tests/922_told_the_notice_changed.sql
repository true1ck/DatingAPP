-- A member left behind by a new notice is told, once for each version: a push,
-- and without push the text for something that needs them.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
create function pg_temp.member(p_who text, p_phone text, p_state public.onboarding_state)
returns void language sql as $$
  select set_config('t.' || p_who, tests.create_member(p_phone, p_state)::text, true);
$$;
create function pg_temp.agree(p_who text) returns void language sql as $$
  insert into public.consents (user_id, purpose, notice_version, granted, created_at)
  values (pg_temp.t(p_who), 'core_service',
          public.cfg('consent_notice_version') #>> '{}', true, clock_timestamp());
$$;
create function pg_temp.version(p_version text) returns void language sql as $$
  update public.app_config set value = to_jsonb(p_version)
  where key = 'consent_notice_version';
$$;
-- Who has been told of which version, by which channel, and whether it is open.
create function pg_temp.told(p_channel text default 'push') returns text language sql as $$
  select coalesce(string_agg(
    who || ':' || (payload ->> 'version') || case when read_at is null then '' else '(done)' end,
    ' ' order by who, payload ->> 'version'), '')
  from (
    select x.who, n.payload, n.read_at
    from public.notifications n
    join (values ('asha'), ('bala'), ('chitra'), ('dev'), ('esha')) x(who)
      on n.user_id = pg_temp.t(x.who)
    where n.channel = p_channel::public.notif_channel
      and n.kind = case p_channel when 'sms' then 'action_needed' else 'notice_changed' end
  ) rows;
$$;
create function pg_temp.text_moot(p_who text) returns boolean language sql as $$
  select public.text_is_moot(n.kind, n.user_id, n.payload) from public.notifications n
  where n.user_id = pg_temp.t(p_who) and n.channel = 'sms' and n.kind = 'action_needed';
$$;

delete from public.consents;
delete from public.notifications;
select pg_temp.member('asha', '+919800092201', 'active');
select pg_temp.member('bala', '+919800092202', 'paused');
-- Chitra signed up and agreed to nothing.
select pg_temp.member('chitra', '+919800092203', 'phone_verified');
select pg_temp.member('dev', '+919800092204', 'banned');
select pg_temp.member('esha', '+919800092205', 'active');
delete from public.notifications;
insert into public.devices (user_id, fcm_token, platform)
values (pg_temp.t('asha'), 'device-token-922-asha-0000', 'android');

-- A version they are all on.
select pg_temp.version('v50');
delete from public.notifications;
delete from public.consents;
select pg_temp.agree(who) from unnest(array['asha', 'bala', 'dev', 'esha']) who;

select pg_temp.version('v51');
select is(pg_temp.told(), 'asha:v51 bala:v51 esha:v51',
  'everyone left behind is told: not one who never agreed, nor a banned account');
select is(
  (select title || ' / ' || body || ' / ' || route from public.notifications
   where user_id = pg_temp.t('asha') and kind = 'notice_changed'),
  'Our privacy notice has changed / Open Mila and agree to it. Until you do, your introductions, '
  || 'chats and dates wait. / /consent', 'told to open Mila and agree');
select is(pg_temp.told('sms'), 'bala:v51 esha:v51', 'without push, a text stands in');
select is(
  (select body from public.notifications
   where user_id = pg_temp.t('bala') and channel = 'sms'),
  'Mila: there is an update for you. Open Mila to see it.',
  'the one already registered');
select is(
  (select count(*)::int from public.notifications
   where (scheduled_for at time zone 'Asia/Kolkata')::time < time '08:00'
      or (scheduled_for at time zone 'Asia/Kolkata')::time >= time '22:00'), 0,
  'neither goes in quiet hours');

-- Once for each version.
select public.tell_notice_changed();
select is(pg_temp.told(), 'asha:v51 bala:v51 esha:v51', 'not said twice');

-- Agreeing settles it, sent or not.
select pg_temp.agree('bala');
select is(pg_temp.told(), 'asha:v51 bala:v51(done) esha:v51', 'bala has nothing left to do');
select ok(pg_temp.text_moot('bala'), 'and the text still waiting is dropped');
select ok(not pg_temp.text_moot('esha'), 'not somebody else''s');

-- Those still behind hear of the next version, and what waited gives way to it.
select pg_temp.version('v52');
select is(
  (select string_agg(who || ':' || (payload ->> 'version'), ' ' order by who, payload ->> 'version')
   from (
     select case n.user_id when pg_temp.t('asha') then 'asha'
              when pg_temp.t('bala') then 'bala' else 'esha' end as who, n.payload
     from public.notifications n where n.kind = 'notice_changed' and n.sent_at is null) x),
  'asha:v52 bala:v52 esha:v52', 'only the newest is waiting to go');

-- Staff raising it on the settings page, through the API's own role, does the same.
select tests.authenticate(tests.create_staff('own922@test.invalid', 'owner'));
select lives_ok($$ select public.admin_config_set('consent_notice_version', '"v53"') $$,
  'the owner raises the version');
select tests.as_postgres();
select is(
  (select count(*)::int from public.notifications
   where kind = 'notice_changed' and payload ->> 'version' = 'v53'), 3, 'and they are told');

-- A change of what the notice says, the usual way, tells them too.
delete from public.notifications;
select pg_temp.agree('asha');
update public.app_config set value = '"a server in another city"' where key = 'legal_hosting';
select ok(
  (select count(*) from public.notifications
   where kind = 'notice_changed' and user_id = pg_temp.t('asha') and read_at is null) = 1,
  'when the notice comes to say more');

select is(
  (select coalesce(string_agg(p.proname, ' '), '') from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('tell_notice_changed', 'notice_version_is_told', 'consents_settle_notice')
     and (has_function_privilege('authenticated', p.oid, 'execute')
       or has_function_privilege('anon', p.oid, 'execute'))), '',
  'members can call none of it');

select * from finish();
rollback;
