-- A member without push is texted about each thing that needs them. One text
-- stands for more only while it is waiting or unseen and about the same thing.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
grant execute on function pg_temp.t(text) to authenticated;

-- What a member has been or will be texted.
create function pg_temp.texts(p_kind text default 'action_needed') returns int language sql as $$
  select count(*)::int from public.notifications
  where user_id = pg_temp.t('m') and channel = 'sms' and kind = p_kind;
$$;
-- As push-send would, so that what follows finds only sent texts.
create function pg_temp.sent() returns void language sql as $$
  update public.notifications set sent_at = now()
  where user_id = pg_temp.t('m') and channel = 'sms' and sent_at is null;
$$;
create function pg_temp.tell(p_kind text, p_payload jsonb default '{}') returns void
language sql as $$
  select public.enqueue_notification(pg_temp.t('m'), p_kind, p_payload);
$$;
create function pg_temp.read_all() returns void language plpgsql as $$
begin
  perform tests.authenticate(pg_temp.t('m'));
  perform public.mark_notifications_read();
  perform tests.as_postgres();
end $$;

select set_config('t.m', tests.create_member('+919800084101', 'active', 'man')::text, true);
select set_config('t.run', gen_random_uuid()::text, true);
select set_config('t.ride', gen_random_uuid()::text, true);

select pg_temp.tell('profile_changes');
select is(pg_temp.texts(), 1, 'changes asked for are texted');
select pg_temp.sent();

select pg_temp.tell('event_spot', jsonb_build_object('event_id', pg_temp.t('run'), 'title', 'Run'));
select is(pg_temp.texts(), 2, 'a place that opened is not swallowed by that');
select pg_temp.tell('picks_open', jsonb_build_object('event_id', pg_temp.t('run'), 'title', 'Run'));
select is(pg_temp.texts(), 3, 'nor are picks, which close');
select pg_temp.tell('photo_rejected');
select pg_temp.tell('prompt_rejected');
select is(pg_temp.texts(), 4, 'a photo and an answer taken down are one more, together');
select pg_temp.tell('event_spot', jsonb_build_object('event_id', pg_temp.t('ride'), 'title', 'Ride'));
select is(pg_temp.texts(), 5, 'another event is another thing');
select pg_temp.sent();

select pg_temp.tell('event_spot', jsonb_build_object('event_id', pg_temp.t('run'), 'title', 'Run'));
select pg_temp.tell('profile_changes');
select is(pg_temp.texts(), 5, 'the same thing again, unseen, is not texted twice in the hour');

select pg_temp.read_all();
select pg_temp.tell('profile_changes');
select is(pg_temp.texts(), 6, 'once seen, the next time is news');
select pg_temp.tell('profile_changes');
select is(pg_temp.texts(), 6, 'and one still waiting covers the one after it');

-- Each match that needs a time.
select pg_temp.tell('intro_mutual', jsonb_build_object('intro_id', pg_temp.t('run')));
select pg_temp.sent();
select pg_temp.tell('slots_ready', jsonb_build_object('intro_id', pg_temp.t('run')));
select is(pg_temp.texts('pick_time'), 1, 'one for a match');
select pg_temp.tell('intro_mutual', jsonb_build_object('intro_id', pg_temp.t('ride')));
select is(pg_temp.texts('pick_time'), 2, 'and one for the next');

select * from finish();
rollback;
