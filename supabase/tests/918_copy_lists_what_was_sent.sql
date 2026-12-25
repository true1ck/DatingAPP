-- The copy of one's data lists what reached the member: not a text still
-- waiting, or one that was dropped or could not be sent.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
-- A notice of its own kind, due now.
create function pg_temp.notice(p_kind text, p_channel public.notif_channel) returns uuid
language sql as $$
  select public.enqueue_notification(pg_temp.t('p'), p_kind,
    jsonb_build_object('dedupe', p_kind), p_channel, now(), true);
$$;
create function pg_temp.listed() returns text language sql as $$
  select coalesce(string_agg(n ->> 'kind', ' ' order by n ->> 'kind'), 'none')
  from jsonb_array_elements(public.export_data(pg_temp.t('p')) -> 'notifications') n;
$$;

select set_config('t.p', tests.create_member('919800091801', 'active', 'woman')::text, true);
delete from public.notifications;

select pg_temp.notice(k, 'sms')
from unnest(array['intro_waiting', 'message_waiting', 'action_needed', 'checkin_due']) k;
select pg_temp.notice(k, 'push') from unnest(array['no_strong_match', 'musts_too_narrow']) k;
select is(pg_temp.listed(), 'musts_too_narrow no_strong_match',
  'texts still waiting are not listed as sent');

update public.notifications set sent_at = now() - interval '1 hour'
where kind = 'intro_waiting';
update public.notifications set sent_at = now(), error = 'moot' where kind = 'action_needed';
update public.notifications set sent_at = now(), error = 'sms_failed'
where kind = 'checkin_due';
-- A push no phone could take is still in the app's list; one not yet due is not.
update public.notifications set sent_at = now(), error = 'no_device'
where kind = 'no_strong_match';
update public.notifications set scheduled_for = now() + interval '1 day',
  listed_at = now() + interval '1 day'
where kind = 'musts_too_narrow';
select is(pg_temp.listed(), 'intro_waiting no_strong_match', 'only what reached them');
select is((select (n ->> 'at')::timestamptz
    from jsonb_array_elements(public.export_data(pg_temp.t('p')) -> 'notifications') n
    where n ->> 'kind' = 'intro_waiting'), now() - interval '1 hour',
  'a text at the time it went');

select * from finish();
rollback;
