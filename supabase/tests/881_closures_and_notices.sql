-- What the member page says of an under-age closure and of a time taken off,
-- what a suspension lifted overnight still sends, and what the other person
-- hears when an account is closed.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
create function pg_temp.call(p_who text, p_sql text) returns jsonb language plpgsql as $$
declare v_out jsonb;
begin
  perform tests.authenticate(current_setting('t.' || p_who)::uuid);
  execute p_sql into v_out;
  perform tests.as_postgres();
  return v_out;
end $$;

select set_config('t.safety', tests.create_staff('safety@t881.test', 'safety')::text, true);
select set_config('t.support', tests.create_staff('support@t881.test', 'support')::text, true);
select set_config('t.cafe', tests.create_web_user('cafe@t881.test')::text, true);
select set_config('t.asha', tests.create_member('919800008811', 'active', 'woman')::text, true);
select set_config('t.ravi', tests.create_member('919800008812', 'active', 'man')::text, true);
select set_config('t.lina', tests.create_member('919800008813', 'active', 'woman')::text, true);
select set_config('t.samar', tests.create_member('919800008814', 'active', 'man')::text, true);

---------------------------------------------------------------------------
-- A time the café took off
---------------------------------------------------------------------------
with p as (insert into public.partners (name, kind, city_code, contact_email)
  values ('T881 Cafe Co', 'cafe', 'blr', 'books@t881.test') returning id)
select set_config('t.partner', id::text, true) from p;
insert into public.partner_users (user_id, partner_id)
values (pg_temp.t('cafe'), pg_temp.t('partner'));
select set_config('t.intro', tests.create_intro(pg_temp.t('lina'), pg_temp.t('samar'),
  'mutual')::text, true);
select set_config('t.date', tests.create_date(pg_temp.t('intro'))::text, true);
update public.venues set partner_id = pg_temp.t('partner'), name = 'T881 Corner'
where id = (select s.venue_id from public.venue_slots s join public.dates d on d.slot_id = s.id
            where d.id = pg_temp.t('date'));
select pg_temp.call('cafe', format(
  'select public.partner_slot_cancel(%L, ''The machine broke.'')',
  (select slot_id from public.dates where id = pg_temp.t('date'))));

create function pg_temp.history(p_who text, p_member text, p_action text) returns jsonb
language sql as $$
  select x from jsonb_array_elements(pg_temp.call(p_who,
    format('select public.admin_member(%L)', pg_temp.t(p_member))) -> 'audit') x
  where x ->> 'action' = p_action;
$$;
select is(pg_temp.history('support', 'lina', 'date_time_closed') #>> '{meta,by_kind}', 'partner',
  'the history says the café took the time off');
select is(pg_temp.history('support', 'lina', 'date_time_closed') #>> '{meta,reason}',
  'The machine broke.', 'and why');
select is(pg_temp.history('support', 'lina', 'date_time_closed') #>> '{date,venue_name}',
  'T881 Corner', 'and where');
select ok(pg_temp.history('support', 'lina', 'date_time_closed') #>> '{date,starts_at}'
  is not null, 'and which time');
select ok(pg_temp.history('support', 'lina', 'date_time_closed') ->> 'actor_id' is null,
  'not who at the café');

---------------------------------------------------------------------------
-- Closed as under age while a date is under way
---------------------------------------------------------------------------
insert into public.verifications (user_id, provider, provider_ref, status, dob, completed_at, step)
values (pg_temp.t('asha'), 'manual', 't881', 'passed', date '1997-05-01', now(), 'done');
select set_config('t.intro2', tests.create_intro(pg_temp.t('asha'), pg_temp.t('ravi'),
  'mutual')::text, true);
select set_config('t.date2', tests.create_date(pg_temp.t('intro2'))::text, true);
update public.venue_slots set starts_at = now() + interval '30 minutes', booked = 1
where id = (select slot_id from public.dates where id = pg_temp.t('date2'));
delete from public.notifications;
select pg_temp.call('safety', format(
  'select public.admin_close_underage(%L, ''Said on a call that she is 19'')',
  pg_temp.t('asha')));

-- The other one hears all of it at once, and nothing about why.
select matches((select body from public.notifications
    where user_id = pg_temp.t('ravi') and kind = 'date_cancelled' and channel <> 'sms'),
  '^Your date on \w{3} \d+ \w{3}, \d+:\d\d [AP]M is cancelled: please don''t go\. .*back\.$',
  'the notice stands on its own');
select is((select route from public.notifications
    where user_id = pg_temp.t('ravi') and kind = 'date_cancelled' and channel <> 'sms'),
  '/you/updates', 'and leads to nothing that will be gone');

-- What member-access does next.
select public.record_underage(pg_temp.t('asha'), 'hash-881');
select is(pg_temp.call('support', format('select public.admin_member(%L)', pg_temp.t('asha')))
    #> '{account}' @> '{"closed_underage": true, "erasing": true, "erasure_held": true}', true,
  'the member page knows how it was closed, and that erasure waits');
select is(pg_temp.call('support', format('select public.admin_member(%L)', pg_temp.t('ravi')))
    #> '{account}' @> '{"closed_underage": false, "erasing": false, "erasure_held": false}', true,
  'none of which is so of the other');

---------------------------------------------------------------------------
-- Suspended and lifted before anything went
---------------------------------------------------------------------------
create function pg_temp.waiting(p_member text) returns text language sql as $$
  select coalesce(string_agg(
    coalesce(n.payload ->> 'about', n.kind) || '/' || n.channel, ' ' order by n.kind, n.payload
    ->> 'about'), '')
  from public.notifications n
  where n.user_id = pg_temp.t(p_member) and n.sent_at is null and n.channel <> 'in_app';
$$;
create function pg_temp.suspend(p_on boolean) returns void language sql as $$
  select pg_temp.call('safety', format(
    case when p_on then 'select public.admin_suspend(%L, ''Looking into it.'')'
         else 'select public.admin_unsuspend(%L, ''Nothing in it.'')' end, pg_temp.t('samar')));
$$;
delete from public.notifications where user_id = pg_temp.t('samar');
select pg_temp.suspend(true);
select is(pg_temp.waiting('samar'), 'account_suspended/push account_suspended:/sms',
  'a push, and a text as no phone takes push');
select pg_temp.suspend(false);
select is(pg_temp.waiting('samar'), '', 'lifted first, nothing is left to send');
select is((select string_agg(kind || '/' || channel, ' ' order by kind) from public.notifications
    where user_id = pg_temp.t('samar') and channel <> 'sms'),
  'account_restored/in_app account_suspended/push', 'the list still says both happened');

-- Once the suspension has gone out, lifting it does too.
select pg_temp.suspend(true);
update public.notifications set sent_at = now()
where user_id = pg_temp.t('samar') and sent_at is null and channel <> 'in_app';
select pg_temp.suspend(false);
select is(pg_temp.waiting('samar'), 'account_restored/push account_restored:/sms',
  'the news that it is lifted is sent');
-- Suspended again before that went: they still think they are suspended.
select pg_temp.suspend(true);
select is(pg_temp.waiting('samar'), '', 'so there is nothing new to say');

select * from finish();
rollback;
