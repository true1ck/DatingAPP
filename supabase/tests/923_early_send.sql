-- Sending the approved pairs early leaves the week open: the drop still sends
-- what is approved afterwards, and nobody is told there is nothing for them
-- before it.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
grant execute on function pg_temp.t(text) to authenticated;
create function pg_temp.keep(p_name text, p_id uuid) returns void language sql as $$
  select set_config('t.' || p_name, p_id::text, true);
$$;
create function pg_temp.member(p_who text, p_phone text, p_gender public.gender)
returns void language plpgsql as $$
begin
  perform pg_temp.keep(p_who, tests.create_member(p_phone, 'active', p_gender));
  update public.profiles set first_name = initcap(p_who),
    area_id = (select id from public.areas where city_code = 'blr' and name = 'Indiranagar'),
    interested_in = array[case p_gender when 'woman' then 'man' else 'woman' end]::public.gender[]
  where id = pg_temp.t(p_who);
  insert into public.consents (user_id, purpose, notice_version, granted, created_at)
  values (pg_temp.t(p_who), 'core_service',
          public.cfg('consent_notice_version') #>> '{}', true, clock_timestamp());
end $$;
create function pg_temp.pair(p_one text, p_two text, p_status public.intro_status)
returns uuid language sql as $$
  insert into public.introductions
    (run_id, city_code, a_id, b_id, status, note_for_a, note_for_b)
  values (pg_temp.t('run'), 'blr', least(pg_temp.t(p_one), pg_temp.t(p_two)),
          greatest(pg_temp.t(p_one), pg_temp.t(p_two)), p_status, 'You both.', 'You both.')
  returning id;
$$;
create function pg_temp.week(p_who text) returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  v := public.get_week_intros();
  perform tests.as_postgres();
  return v;
end $$;
create function pg_temp.status_of(p_name text) returns text language sql as $$
  select status::text from public.introductions where id = pg_temp.t(p_name);
$$;
create function pg_temp.told_nothing() returns text language sql as $$
  select coalesce(string_agg(p.first_name, ' ' order by p.first_name), '')
  from public.notifications n join public.profiles p on p.id = n.user_id
  where n.kind = 'no_strong_match';
$$;

update public.cities set is_open = true, weekly_matching_open = true where code = 'blr';
delete from public.notifications;
select pg_temp.member('asha', '+919800092301', 'woman');
select pg_temp.member('arjun', '+919800092302', 'man');
select pg_temp.member('meera', '+919800092303', 'woman');
select pg_temp.member('dev', '+919800092304', 'man');
select pg_temp.member('nila', '+919800092305', 'woman');

-- A week's run whose drop is three days off.
with r as (
  insert into public.match_runs (city_code, kind, week_start, params, status, finished_at)
  values ('blr', 'weekly', (now() at time zone 'Asia/Kolkata')::date + 3, '{}', 'proposed', now())
  returning id
)
select pg_temp.keep('run', id) from r;
insert into public.match_run_pool (run_id, user_id)
select pg_temp.t('run'), pg_temp.t(who)
from unnest(array['asha', 'arjun', 'meera', 'dev', 'nila']) who;
select pg_temp.keep('first', pg_temp.pair('asha', 'arjun', 'approved'));
select pg_temp.keep('later', pg_temp.pair('meera', 'dev', 'proposed'));
select pg_temp.keep('reviewer', tests.create_staff('rev923@staff.test', 'reviewer'));

select tests.authenticate(pg_temp.t('reviewer'));
select is(public.admin_send_drop(pg_temp.t('run')) ->> 'members', '2', 'sent early');
select tests.as_postgres();
select is(pg_temp.told_nothing(), '', 'nobody is told there is nothing for them yet');
select is(pg_temp.week('nila') -> 'last_drop', 'null'::jsonb,
  'nor does the Intros screen say so before the drop');
select is(pg_temp.week('asha') #>> '{last_drop,outcome}', 'introduced',
  'someone sent early sees theirs');
select ok((select drop_done_at is null from public.match_runs where id = pg_temp.t('run')),
  'the week stays open');

update public.introductions set status = 'approved', reviewed_by = pg_temp.t('reviewer'),
  reviewed_at = now() where id = pg_temp.t('later');

-- A drop that then fails to run is reported; one with nothing waiting is not.
delete from public.ops_alerts;
update public.match_runs set week_start = date '2027-01-07' where id = pg_temp.t('run');
select public.drop_watch('2027-01-07 20:10+05:30');
select ok(exists (select 1 from public.ops_alerts where kind = 'drop_not_sent'),
  'pairs still waiting after the drop are reported');

-- The drop's time comes.
update public.match_runs set week_start = (now() at time zone 'Asia/Kolkata')::date - 1
where id = pg_temp.t('run');
select public.send_due_drops((now() at time zone 'Asia/Kolkata')::date - 1);
select is(pg_temp.status_of('later'), 'sent', 'the pair approved afterwards goes with the drop');
select is(pg_temp.told_nothing(), 'Nila', 'and only who got nothing is told so');
select is(pg_temp.week('nila') #>> '{last_drop,outcome}', 'no_strong_match',
  'now the screen says it too');
select ok((select drop_done_at is not null from public.match_runs where id = pg_temp.t('run')),
  'the week is done');

select public.send_due_drops((now() at time zone 'Asia/Kolkata')::date - 1);
select is((select count(*)::int from public.audit_log
           where action = 'drop_sent' and target_id = pg_temp.t('run')::text), 2,
  'the drop does not run again');

-- An answered support message is not waiting for anyone.
select pg_temp.keep('owner', tests.create_staff('own923@staff.test', 'owner'));
insert into public.support_requests (reference, user_id, topic, message, respond_by, replied_at)
values ('T923ANSWERED', pg_temp.t('asha'), 'help', 'A message that has been answered.',
        null, now());
select tests.authenticate(pg_temp.t('owner'));
select is(
  (select (q ->> 'count')::int from jsonb_array_elements(public.admin_home() -> 'queues') q
   where q ->> 'queue' = 'data_requests'), 0, 'answered, so not counted');
select tests.as_postgres();

select * from finish();
rollback;
