-- A host's event: nobody under the joining age, and a refusal that says which
-- words and which field.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

select set_config('t.host', tests.create_web_user('host@terms.test')::text, true);
with p as (
  insert into public.partners (name, kind, city_code, contact_email, vetted_at)
  values ('Terms Club', 'run_club', 'blr', 'club@terms.test', now()) returning id)
select set_config('t.partner', id::text, true) from p;
insert into public.partner_users (user_id, partner_id) values (pg_temp.t('host'), pg_temp.t('partner'));
with v as (
  insert into public.venues (name, city_code, area_id, address)
  select 'Terms Cafe', 'blr', id, '1 Lake Road' from public.areas
  where city_code = 'blr' order by name limit 1 returning id)
select set_config('t.venue', id::text, true) from v;

create function pg_temp.form(p_more jsonb default '{}') returns jsonb language sql as $$
  select jsonb_build_object(
    'title', 'Sunday run', 'description', 'Tasting from 18.30 - 20.30, no Instagram stories.',
    'starts_at', now() + interval '10 days', 'ends_at', now() + interval '10 days 3 hours',
    'venue_id', pg_temp.t('venue'), 'capacity', 4) || p_more;
$$;

-- 'code|detail|hint' of a refusal, or 'saved'.
create function pg_temp.save(p_event jsonb) returns text language plpgsql as $$
declare v_message text; v_detail text; v_hint text;
begin
  perform tests.authenticate(pg_temp.t('host'));
  begin
    perform public.partner_event_save(p_event, true);
    v_message := 'saved';
  exception when sqlstate 'P0001' then
    get stacked diagnostics v_message = message_text, v_detail = pg_exception_detail,
      v_hint = pg_exception_hint;
  end;
  perform tests.as_postgres();
  return concat_ws('|', v_message, v_detail, v_hint);
end $$;

select is(pg_temp.save(pg_temp.form('{"age_min": 18, "age_max": 20}')),
  'invalid_event|Check the marked fields.|["age_max", "age_min"]',
  'nobody under 21 can join, so no event is for them');
select is(pg_temp.save(pg_temp.form('{"age_min": 20}')),
  'invalid_event|Check the marked fields.|["age_min"]', 'not even by a year');
select is(pg_temp.save(pg_temp.form('{"age_min": 21, "age_max": 35}')), 'saved',
  'the joining age is fine, and so are ordinary times in the words');

-- The age is the configured one.
update public.app_config set value = '23' where key = 'min_join_age';
select is(pg_temp.save(pg_temp.form('{"age_min": 22}')),
  'invalid_event|Check the marked fields.|["age_min"]', 'the age the app lets people join at');
update public.app_config set value = '21' where key = 'min_join_age';

select is(pg_temp.save(pg_temp.form('{"description": "Call 98765 43210 to book"}')),
  'contains_contact_details|Leave phone numbers, links and handles out of the description. '
    'Take out "98765 43210".|["description"]', 'a number is named, with its field');
select is(pg_temp.save(pg_temp.form('{"title": "Run @sundayrun"}')),
  'contains_contact_details|Leave phone numbers, links and handles out of the title. '
    'Take out "@sundayrun".|["title"]', 'and a handle');

select * from finish();
rollback;
