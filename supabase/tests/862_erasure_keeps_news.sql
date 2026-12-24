-- Closing or erasing an account, or blocking someone, keeps what the other person
-- still has to hear; after an erasure without the erased member's name. What
-- would open nothing goes.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
grant execute on function pg_temp.t(text) to authenticated;

-- A booked date a few hours off, paid for by both.
create function pg_temp.pair(p_one text, p_two text) returns void language plpgsql as $$
declare v_intro uuid; v_date uuid; v_who uuid;
begin
  v_intro := tests.create_intro(pg_temp.t(p_one), pg_temp.t(p_two), 'mutual');
  v_date := tests.create_date(v_intro);
  perform set_config('t.' || p_two || '_date', v_date::text, true);
  update public.venue_slots set starts_at = now() + interval '5 hours', booked = 1
  where id = (select slot_id from public.dates where id = v_date);
  foreach v_who in array array[pg_temp.t(p_one), pg_temp.t(p_two)] loop
    insert into public.payments (user_id, date_id, purpose, amount_paise, status,
      idempotency_key, razorpay_payment_id)
    values (v_who, v_date, 'date_pass', 39900, 'captured', 't862-' || v_who, 'pay_' || v_who);
  end loop;
end $$;

-- What someone has been told or is about to be, by kind.
create function pg_temp.told(p_who text) returns text language sql as $$
  select coalesce(string_agg(distinct kind || case when channel = 'sms' then ' (text)' else '' end,
    ', ' order by kind || case when channel = 'sms' then ' (text)' else '' end), '')
  from public.notifications where user_id = pg_temp.t(p_who);
$$;
create function pg_temp.naming(p_who text, p_name text) returns int language sql as $$
  select count(*)::int from public.notifications n
  where n.user_id = pg_temp.t(p_who)
    and strpos(n.payload::text || n.title || n.body, p_name) > 0;
$$;

select set_config('t.safety', tests.create_staff('safety@t862.test', 'safety')::text, true);
select set_config('t.asha', tests.create_member('919800008621', 'active', 'woman')::text, true);
select set_config('t.ravi', tests.create_member('919800008622', 'active', 'man')::text, true);
select set_config('t.meera', tests.create_member('919800008623', 'active', 'woman')::text, true);
select set_config('t.kiran', tests.create_member('919800008624', 'active', 'man')::text, true);

---------------------------------------------------------------------------
-- Closed as under age: erased in the same minute, before anything is sent
---------------------------------------------------------------------------
insert into public.verifications (user_id, provider, provider_ref, status, dob, completed_at, step)
values (pg_temp.t('asha'), 'manual', 't862', 'passed', date '1997-05-01', now(), 'done');
select pg_temp.pair('asha', 'ravi');
select public.tell_date(pg_temp.t('ravi_date'), pg_temp.t('ravi'), 'date_booked', 'booked');
delete from public.notifications where user_id = pg_temp.t('ravi') and sent_at is null;
select public.tell_date(pg_temp.t('ravi_date'), pg_temp.t('ravi'), 'date_reminder', 'soon', true);
update public.notifications set sent_at = now() where user_id = pg_temp.t('ravi');

select tests.authenticate(pg_temp.t('safety'));
select public.admin_close_underage(pg_temp.t('asha'), 'Said on a call that she is 19');
select tests.as_postgres();
-- What member-access does at once.
select is(public.record_underage(pg_temp.t('asha'), 'hash-862'), true, 'nothing holds it');
select is(public.erase_member(pg_temp.t('asha')), true, 'and it is erased');

select is(pg_temp.told('ravi'), 'date_cancelled, payment_refunded',
  'he still hears that the date is off and the money is coming; the reminder goes');
select is(pg_temp.naming('ravi', 'Test8621'), 0, 'none of it names her');
select is((select count(*)::int from public.notifications
    where user_id = pg_temp.t('ravi') and route like '/dates/%'), 0,
  'and none leads to the date that is gone');
select is((select count(*)::int from jsonb_array_elements(public.claim_push(500)) x
    where x ->> 'kind' = 'date_cancelled' and x ->> 'user_id' = current_setting('t.ravi')
      and x -> 'sms' ->> 'phone' = '+919800008622'
      and x #>> '{sms,variables,time}' <> ''), 1,
  'the news is still to be sent, by text too, with the time of the date');

---------------------------------------------------------------------------
-- An account deleted the ordinary way
---------------------------------------------------------------------------
select pg_temp.pair('meera', 'kiran');
-- Waiting to go to him: something decided about him, and what is about her.
select public.tell_date(pg_temp.t('kiran_date'), pg_temp.t('kiran'), 'no_show_penalty', 'p');
select public.tell_date(pg_temp.t('kiran_date'), pg_temp.t('kiran'), 'meet_again', 'm');
select is((select string_agg(split_part(payload ->> 'about', ':', 1), ' ' order by payload ->> 'about')
    from public.notifications where user_id = pg_temp.t('kiran') and kind = 'action_needed'),
  'meet_again no_show_penalty', 'with no phone of the app''s, texts stand in for pushes');
select public.delete_account(pg_temp.t('meera'), true);
select is(pg_temp.told('kiran'),
  'action_needed (text), date_cancelled, no_show_penalty, payment_refunded',
  'closing drops what is about her, not what he has yet to hear');

-- One already read in the app stays on the list after the thirty days.
update public.notifications set sent_at = now(), read_at = now()
where user_id = pg_temp.t('kiran') and kind = 'payment_refunded';
update public.profiles set erase_after = now() - interval '1 minute'
where id = pg_temp.t('meera');
select is(public.erase_member(pg_temp.t('meera')), true, 'then she is erased');
select is(pg_temp.told('kiran'),
  'action_needed (text), date_cancelled, no_show_penalty, payment_refunded',
  'and his news is all still there');
select is((select count(*)::int from public.notifications
    where user_id = pg_temp.t('kiran') and kind = 'action_needed'
      and payload ->> 'about' not like 'no_show_penalty:%'), 0,
  'the text left is the one about his own news');
select is(pg_temp.naming('kiran', 'Test8623'), 0, 'without her name');

---------------------------------------------------------------------------
-- Blocked or reported: what is on its way to either still arrives
---------------------------------------------------------------------------
select set_config('t.' || x.name, tests.create_member(x.phone, 'active', x.gender)::text, true)
from (values ('nina', '919800008625', 'woman'::public.gender), ('om', '919800008626', 'man'),
  ('tara', '919800008627', 'woman'), ('dev', '919800008628', 'man')) as x(name, phone, gender);
select pg_temp.pair('nina', 'om');
select pg_temp.pair('tara', 'dev');
-- Each calls the date off herself; the refund's notice to him waits to go.
select public.cancel_booking(pg_temp.t('om_date'), 'member', pg_temp.t('nina'));
select public.cancel_booking(pg_temp.t('dev_date'), 'member', pg_temp.t('tara'));
select is(pg_temp.told(w), 'date_cancelled, payment_refunded', w || ' has his news waiting')
from unnest(array['om', 'dev']) w;

create function pg_temp.does(p_who text, p_sql text) returns void language plpgsql as $$
begin
  perform tests.authenticate(pg_temp.t(p_who));
  execute p_sql;
  perform tests.as_postgres();
end $$;
select pg_temp.does('om', format('select public.block_user(%L)', pg_temp.t('nina')));
select pg_temp.does('dev', format(
  'select public.report_user(%L, ''profile'', %L, ''harassment'', null)',
  pg_temp.t('tara'), pg_temp.t('tara')));
select is(pg_temp.told(w), 'date_cancelled, payment_refunded',
  w || ' still hears of the refund after ' || how)
from (values ('om', 'blocking'), ('dev', 'reporting')) as x(w, how);

select ok(not has_function_privilege(r, 'public.notice_outlives(text,jsonb)', 'execute'),
  r || ' may not ask')
from unnest(array['anon', 'authenticated']) as r;

select * from finish();
rollback;
