-- A host hears by mail when staff edit their event, or cancel it by switching
-- the host off.
begin;
select no_plan();

update public.app_config set value = '"https://mila.example"' where key = 'site_url';
update public.cities set is_open = true where code = 'blr';

select set_config('t.owner', tests.create_staff('owner@told.test', 'owner')::text, true);
select set_config('t.reviewer', tests.create_staff('reviewer@told.test', 'reviewer')::text, true);
select set_config('t.host', tests.create_web_user('host@told.test')::text, true);

with p as (
  insert into public.partners (name, kind, city_code, contact_email)
  values ('Run Club', 'run_club', 'blr', 'club@told.test') returning id)
select set_config('t.partner', id::text, true) from p;
insert into public.partner_users (user_id, partner_id)
values (current_setting('t.host')::uuid, current_setting('t.partner')::uuid);

create function pg_temp.event(p_title text, p_submitted boolean, p_approved boolean)
returns uuid language sql as $$
  insert into public.events (partner_id, city_code, title, description, starts_at, ends_at,
    capacity, submitted_at, approved_at)
  values (current_setting('t.partner')::uuid, 'blr', p_title, 'Five kilometres.',
    now() + interval '8 days', now() + interval '8 days 2 hours', 10,
    case when p_submitted then now() end, case when p_approved then now() end)
  returning id;
$$;
create function pg_temp.mails(p_kind text) returns text language sql as $$
  select coalesce(string_agg(payload ->> 'to_email', ',' order by payload ->> 'to_email'), '')
  from public.notifications where kind = p_kind and user_id is null and channel = 'email';
$$;

select set_config('t.run', pg_temp.event('Sunday run', true, true)::text, true);
select set_config('t.waiting', pg_temp.event('Night run', true, false)::text, true);
select set_config('t.draft', pg_temp.event('Unsent run', false, false)::text, true);

---------------------------------------------------------------------------
-- An edit
---------------------------------------------------------------------------
select tests.authenticate(current_setting('t.reviewer')::uuid);
select public.admin_event_edit(current_setting('t.run')::uuid, 'Sunday run', 'Five kilometres.');
select tests.as_postgres();
select is(pg_temp.mails('event_edited_by_staff'), '', 'saving it as it was tells nobody');

select tests.authenticate(current_setting('t.reviewer')::uuid);
select public.admin_event_edit(current_setting('t.run')::uuid, 'Sunday jog', 'Five kilometres.');
select tests.as_postgres();
select is(pg_temp.mails('event_edited_by_staff'), 'club@told.test,host@told.test',
  'a new title is mailed to the host');
select ok((select body like '%"Sunday run"%' and body like
    '%/partner/events/' || current_setting('t.run') || '%' and body !~ '[{}]'
  from public.notifications where kind = 'event_edited_by_staff' limit 1),
  'naming the event the host knows, with a link');

delete from public.notifications where user_id is null;
select tests.authenticate(current_setting('t.reviewer')::uuid);
select public.admin_event_edit(current_setting('t.run')::uuid, 'Sunday jog', 'Three kilometres.');
select tests.as_postgres();
select is(pg_temp.mails('event_edited_by_staff'), 'club@told.test,host@told.test',
  'so is a new description');

---------------------------------------------------------------------------
-- Switching the host off
---------------------------------------------------------------------------
delete from public.notifications where user_id is null;
select tests.authenticate(current_setting('t.owner')::uuid);
select public.admin_partner_save(jsonb_build_object(
  'id', current_setting('t.partner'), 'is_active', false));
select tests.as_postgres();
select is((select count(*)::int from public.events
  where partner_id = current_setting('t.partner')::uuid and cancelled_at is not null), 3,
  'its events are cancelled');
select is((select string_agg(distinct payload ->> 'event_id', ',' order by payload ->> 'event_id')
    from public.notifications where kind = 'event_cancelled_by_staff' and user_id is null),
  (select string_agg(x, ',' order by x)
    from unnest(array[current_setting('t.run'), current_setting('t.waiting')]) x),
  'the host is mailed about those that were sent to us, not the draft');
select is((select count(*)::int from public.notifications
  where kind = 'event_cancelled_by_staff' and user_id is null), 4,
  'both addresses, once each');

select * from finish();
rollback;
