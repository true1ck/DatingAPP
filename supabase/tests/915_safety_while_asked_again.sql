-- A member asked to agree again can still check in, share the date, call for
-- help, report and block, and write to Mila.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
grant execute on function pg_temp.t(text) to authenticated;
create function pg_temp.keep(p_name text, p_id uuid) returns void language sql as $$
  select set_config('t.' || p_name, p_id::text, true);
$$;
create function pg_temp.call(p_who text, p_sql text) returns jsonb language plpgsql as $$
declare v_result jsonb;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  execute p_sql into v_result;
  perform tests.as_postgres();
  return v_result;
end $$;
create function pg_temp.member(p_who text, p_phone text, p_gender public.gender)
returns void language plpgsql as $$
begin
  perform pg_temp.keep(p_who, tests.create_member(p_phone, 'active', p_gender));
  update public.profiles set first_name = initcap(p_who) where id = pg_temp.t(p_who);
end $$;
create function pg_temp.people(p_who text) returns text language sql as $$
  select coalesce(string_agg((x ->> 'first_name') || ':' || (x ->> 'context_type'), ' '
                             order by x ->> 'first_name'), '')
  from jsonb_array_elements(pg_temp.call(p_who, 'select public.safety_people()')) x;
$$;

update public.cities set is_open = true where code = 'blr';
update public.app_config set value = '"https://mila.example"' where key = 'site_url';
select pg_temp.member(w, p, g::public.gender) from (values
  ('asha', '+919800091501', 'woman'), ('arjun', '+919800091502', 'man'),
  ('vikram', '+919800091503', 'man'), ('rohan', '+919800091504', 'man')) as x(w, p, g);
with v as (
  insert into public.venues (name, city_code, area_id, address, location, first_date_menu)
  select 'Safe Cafe', 'blr', a.id, '1 Safe Road',
    extensions.st_setsrid(extensions.st_makepoint(77.64, 12.97), 4326)::extensions.geography,
    'Two coffees'
  from public.areas a where a.city_code = 'blr' and a.name = 'Indiranagar' returning id
)
select pg_temp.keep('venue', id) from v;

-- A date that began half an hour ago, so the check-in is open.
do $$
declare v_intro uuid; v_slot uuid; v_date uuid;
begin
  v_intro := tests.create_intro(pg_temp.t('asha'), pg_temp.t('arjun'), 'mutual');
  insert into public.venue_slots (venue_id, starts_at, capacity)
  values (pg_temp.t('venue'), now() - interval '30 minutes', 9) returning id into v_slot;
  insert into public.dates (intro_id, slot_id, offered_slot_ids, status, confirmed_at)
  values (v_intro, v_slot, array[v_slot], 'booked', now() - interval '2 days')
  returning id into v_date;
  perform pg_temp.keep('date', v_date);
  -- Introduced, nothing booked yet.
  perform pg_temp.keep('intro', tests.create_intro(pg_temp.t('asha'), pg_temp.t('vikram')));
end $$;

select is(pg_temp.people('asha'), 'Arjun:date Vikram:intro',
  'those there are to report, by the date where there is one');
select is(pg_temp.people('rohan'), '', 'nobody met, nobody listed');

-- The notice moves on: she has not agreed to this one.
update public.app_config set value = '"v99"' where key = 'consent_notice_version';
select ok(not public.has_core_consent(pg_temp.t('asha')), 'her agreement is to an older one');
select is(pg_temp.call('asha', 'select public.get_onboarding()') ->> 'next_route', '/consent',
  'and she is asked');
select tests.authenticate(pg_temp.t('asha'));
select throws_ok(format($$ select public.get_profile(%L) $$, pg_temp.t('arjun')), 'P0001',
  'consent_required', 'what needs the agreement does wait for it');

select lives_ok($$ select public.get_dates() $$, 'her dates are there');
select lives_ok(format($$ select public.get_date(%L) $$, pg_temp.t('date')), 'and the day');
select lives_ok(format($$ select public.checkin(%L, 'need_help') $$, pg_temp.t('date')),
  'she can call for help');
select lives_ok(format($$ select public.checkin(%L, 'all_good') $$, pg_temp.t('date')),
  'and check in');
select lives_ok(format($$ select public.create_share_link(%L) $$, pg_temp.t('date')),
  'share the date with someone she trusts');
select lives_ok(format($$ select * from public.share_links where date_id = %L $$,
  pg_temp.t('date')), 'see that it is shared');
select lives_ok(format($$ select public.revoke_share_link(%L) $$, pg_temp.t('date')),
  'and stop sharing');
select is(jsonb_array_length(public.safety_people()), 2, 'see who she can report');
select lives_ok(format($$ select public.report_user(%L, 'date', %L, 'safety', null, false) $$,
  pg_temp.t('arjun'), pg_temp.t('date')), 'report');
select lives_ok(format($$ select public.block_user(%L) $$, pg_temp.t('vikram')), 'block');
select is(public.list_blocks() #>> '{0,id}', pg_temp.t('vikram')::text,
  'see whom she blocked');
select lives_ok($$ select public.contact_support('safety', 'Please look at what happened.') $$,
  'write to the safety team');
select lives_ok($$ select public.get_support_threads() $$, 'and read the answers');
select lives_ok($$ select public.get_notifications(null, 10) $$, 'read her updates');
select lives_ok($$ select public.register_device('token-915-000000000000', 'android') $$,
  'and be told on this phone');
select tests.as_postgres();

select is(pg_temp.people('asha'), 'Arjun:date', 'whom she blocked is not listed again');
select tests.anonymous();
select throws_ok($$ select public.safety_people() $$, '42501', null, 'signed out, nothing');

select * from finish();
rollback;
