-- "They didn't come": the one it is said of is asked, can say they were there or
-- couldn't make it, is asked even when their check-in disagrees, and both hear
-- what was decided.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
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
grant execute on function pg_temp.t(text) to authenticated;
create function pg_temp.member(p_who text, p_phone text, p_gender public.gender)
returns void language plpgsql as $$
begin
  perform pg_temp.keep(p_who, tests.create_member(p_phone, 'active', p_gender));
  update public.profiles set first_name = initcap(p_who) where id = pg_temp.t(p_who);
end $$;
-- A date that started this long ago, with a paid pass from the first.
create function pg_temp.booked(p_name text, p_one text, p_two text, p_ago interval)
returns void language plpgsql as $$
declare v_intro uuid := tests.create_intro(pg_temp.t(p_one), pg_temp.t(p_two), 'mutual');
  v_slot uuid; v_date uuid;
begin
  insert into public.venue_slots (venue_id, starts_at, capacity)
  values (pg_temp.t('venue'), now() - p_ago, 9) returning id into v_slot;
  insert into public.dates (intro_id, slot_id, offered_slot_ids, status, confirmed_at)
  values (v_intro, v_slot, array[v_slot], 'booked', now() - p_ago - interval '2 days')
  returning id into v_date;
  insert into public.payments (user_id, date_id, purpose, amount_paise, status, idempotency_key)
  values (pg_temp.t(p_one), v_date, 'date_pass', 39900, 'captured', 'pay-' || p_name);
  perform pg_temp.keep(p_name, v_date);
end $$;
create function pg_temp.checked_in(p_who text, p_date text) returns void language sql as $$
  update public.date_checkins set answer = 'all_good', answered_at = now()
  where date_id = pg_temp.t(p_date) and user_id = pg_temp.t(p_who);
$$;
create function pg_temp.didnt_come(p_who text, p_date text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.submit_feedback(%L, false)',
    pg_temp.t(p_date)));
$$;
create function pg_temp.answer(p_who text, p_date text, p_there boolean, p_note text default null)
returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.answer_no_show(%L, %L, %L)',
    pg_temp.t(p_date), p_there, p_note));
$$;
create function pg_temp.card(p_who text, p_date text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.get_date(%L)', pg_temp.t(p_date)));
$$;
create function pg_temp.week(p_who text) returns jsonb language sql as $$
  select pg_temp.call(p_who, 'select public.get_week_intros()');
$$;
create function pg_temp.told(p_who text, p_kind text) returns int language sql as $$
  select count(*)::int from public.notifications
  where user_id = pg_temp.t(p_who) and kind = p_kind and channel = 'push';
$$;
create function pg_temp.outcome(p_who text, p_date text) returns text language sql as $$
  select coalesce(no_show_outcome, 'waiting') from public.feedback
  where date_id = pg_temp.t(p_date) and user_id = pg_temp.t(p_who);
$$;
create function pg_temp.paused(p_who text) returns boolean language sql as $$
  select coalesce(cooldown_until > now(), false) from public.profiles
  where id = pg_temp.t(p_who);
$$;
create function pg_temp.report(p_date text) returns public.reports language sql as $$
  select * from public.reports where context_id = pg_temp.t(p_date) and category = 'no_show';
$$;
create function pg_temp.refused(p_who text, p_sql text, p_code text, p_name text)
returns text language plpgsql as $$
declare v_code text := 'no error';
begin
  perform tests.authenticate(pg_temp.t(p_who));
  begin
    execute p_sql;
  exception when others then
    v_code := sqlerrm;
  end;
  perform tests.as_postgres();
  return is(v_code, p_code, p_name);
end $$;

update public.cities set is_open = true where code = 'blr';
select pg_temp.member(w, p, g::public.gender) from (values
  ('asha', '+919800091101', 'woman'), ('arjun', '+919800091102', 'man'),
  ('nila', '+919800091103', 'woman'), ('dev', '+919800091104', 'man'),
  ('mira', '+919800091105', 'woman'), ('om', '+919800091106', 'man'),
  ('tara', '+919800091107', 'woman'), ('hari', '+919800091108', 'man'),
  ('lila', '+919800091109', 'woman'), ('kabir', '+919800091110', 'man')) as x(w, p, g);
select pg_temp.keep('safety', tests.create_staff('saf911@test.invalid', 'safety'));
with v as (
  insert into public.venues (name, city_code, area_id, address, location, first_date_menu)
  select 'Late Cafe', 'blr', a.id, '1 Late Road',
    extensions.st_setsrid(extensions.st_makepoint(77.64, 12.97), 4326)::extensions.geography,
    'Two coffees'
  from public.areas a where a.city_code = 'blr' and a.name = 'Indiranagar' returning id
)
select pg_temp.keep('venue', id) from v;

---------------------------------------------------------------------------
-- A check-in disagrees: they are still asked
---------------------------------------------------------------------------
select pg_temp.booked('c', 'asha', 'arjun', interval '20 hours');
select pg_temp.checked_in('arjun', 'c');
select pg_temp.didnt_come('asha', 'c');
select is(pg_temp.outcome('asha', 'c'), 'waiting', 'nothing is settled yet');
select is(pg_temp.told('arjun', 'no_show_claim'), 1, 'he is asked');
select is(pg_temp.card('arjun', 'c') #>> '{missed,state}', 'asked', 'and the date asks him');
select is(pg_temp.card('arjun', 'c') #>> '{missed,checked_in}', 'true', 'knowing his check-in');
select isnt(pg_temp.card('arjun', 'c') #>> '{missed,answer_by}', null, 'by when');
select isnt(pg_temp.card('asha', 'c') #>> '{missed,answer_by}', null,
  'she knows how long he has');
select is((pg_temp.report('c')).id, null, 'and staff are not yet involved');
-- Morning after: asked about the claim, not "how did it go".
select public.ask_for_feedback(now() + interval '1 day');
select is(pg_temp.told('arjun', 'feedback_due'), 0, 'he is not also asked how it went');
select public.finish_dates(now() + interval '30 hours');
select is(pg_temp.outcome('asha', 'c'), 'waiting', 'his time is not cut short');
select public.finish_dates(now() + interval '49 hours');
select is(pg_temp.outcome('asha', 'c'), 'disputed', 'at its end his check-in sends it to staff');
select ok(not pg_temp.paused('arjun'), 'and nothing is applied');
select is(pg_temp.card('arjun', 'c') #>> '{missed,state}', 'checking', 'being looked at');
select is(pg_temp.card('arjun', 'c') #>> '{missed,can_contest}', 'true',
  'and he can still tell us');

-- ...and may then say he couldn't make it after all.
select is(pg_temp.answer('arjun', 'c', false) #>> '{missed,state}', 'confirmed',
  'agreeing settles it');
select ok(pg_temp.paused('arjun'), 'with the pause');
select is((pg_temp.report('c')).status::text, 'actioned', 'and staff need not look');

---------------------------------------------------------------------------
-- "I couldn't make it"
---------------------------------------------------------------------------
select pg_temp.booked('n', 'nila', 'dev', interval '10 hours');
select pg_temp.didnt_come('nila', 'n');
select pg_temp.refused('nila', format('select public.answer_no_show(%L, true)', pg_temp.t('n')),
  'not_asked', 'only the one it is said of answers');
select pg_temp.refused('dev', format('select public.answer_no_show(%L, null)', pg_temp.t('n')),
  'incomplete', 'with a yes or a no');
select is(pg_temp.answer('dev', 'n', false, 'My train stopped.') #>> '{missed,state}',
  'confirmed', 'taken at once');
select is(pg_temp.card('dev', 'n') #>> '{missed,was_there}', 'false', 'as he said it');
select isnt(pg_temp.card('dev', 'n') #>> '{missed,paused_until}', null, 'the pause is named');
select ok(pg_temp.paused('dev'), 'the pause is on');
select is(pg_temp.outcome('nila', 'n'), 'penalty', 'recorded');
select is((select r.reason from public.refunds r join public.payments p on p.id = r.payment_id
  where p.date_id = pg_temp.t('n')), 'no_show', 'her pass goes back');
select is(pg_temp.told('nila', 'no_show_confirmed'), 1, 'she is told');
select is(pg_temp.told('dev', 'no_show_penalty'), 0, 'he is not told what he just said');
select is(pg_temp.week('dev') ->> 'pause_question', null, 'nothing left to ask him');
select pg_temp.refused('dev', format('select public.answer_no_show(%L, true)', pg_temp.t('n')),
  'already_submitted', 'once');

---------------------------------------------------------------------------
-- "I was there", and staff decide
---------------------------------------------------------------------------
select pg_temp.booked('w', 'mira', 'om', interval '10 hours 1 minute');
select pg_temp.didnt_come('mira', 'w');
select is(pg_temp.answer('om', 'w', true, 'I sat by the window.') #>> '{missed,state}',
  'checking', 'being looked at');
select is(pg_temp.outcome('mira', 'w'), 'disputed', 'the accounts disagree');
select ok(not pg_temp.paused('om'), 'nothing is applied');
select is((pg_temp.report('w')).status::text, 'open', 'staff have it');
select is(pg_temp.call('om', 'select public.get_dates()') #>> '{upcoming,0,date_id}', null,
  'it no longer waits for him');
select pg_temp.call('safety', format(
  'select public.admin_no_show_decide(%L, ''uphold'', ''The cafe saw her wait'')',
  (pg_temp.report('w')).id));
select matches((select payload ->> 'text' from public.notifications
    where user_id = pg_temp.t('mira') and kind = 'report_update'),
  '^We looked into your date with Om\. We recorded that they didn''t make it\. Your date pass is being refunded\.$',
  'she is told the decision');
select matches((select payload ->> 'text' from public.notifications
    where user_id = pg_temp.t('om') and kind = 'staff_message'),
  '^We looked into your date with Mira\. We recorded that you didn''t make it\. New introductions are paused until .+\.$',
  'and so is he, with how long');
select is((select string_agg(distinct route, ',') from public.notifications
    where user_id in (pg_temp.t('mira'), pg_temp.t('om'))
      and kind in ('report_update', 'staff_message')),
  '/dates/' || pg_temp.t('w'), 'each opens the date');

---------------------------------------------------------------------------
-- Penalised unanswered, then "I was there"
---------------------------------------------------------------------------
select pg_temp.booked('p', 'tara', 'hari', interval '10 hours 2 minutes');
select pg_temp.didnt_come('tara', 'p');
select public.finish_dates(now() + interval '49 hours');
select ok(pg_temp.paused('hari'), 'nobody answered: the pause');
select is(pg_temp.told('tara', 'no_show_confirmed'), 1, 'and she hears');
select is(pg_temp.week('hari') ->> 'pause_question', 'open', 'he can still say he was there');
select is(pg_temp.card('hari', 'p') #>> '{missed,state}', 'confirmed', 'marked');
select is(pg_temp.answer('hari', 'p', true) #>> '{missed,state}', 'checking', 'taken');
select isnt(pg_temp.card('hari', 'p') #>> '{missed,paused_until}', null,
  'and the pause is still said to be on');
select is(pg_temp.week('hari') ->> 'pause_question', 'checking', 'also on the intros screen');
select pg_temp.call('safety', format(
  'select public.admin_no_show_decide(%L, ''lift'', ''The cafe saw him arrive'')',
  (pg_temp.report('p')).id));
select ok(not pg_temp.paused('hari'), 'lifted');
select matches((select payload ->> 'text' from public.notifications
    where user_id = pg_temp.t('hari') and kind = 'report_update'),
  'No penalty applies to anyone\.$', 'and he is told');

---------------------------------------------------------------------------
-- What each keeps
---------------------------------------------------------------------------
select is((select d -> 'your_feedback' ->> 'was_there'
    from jsonb_array_elements(public.export_data(pg_temp.t('dev')) -> 'dates') d
    where d -> 'your_feedback' <> 'null'), 'false', 'the answer is in their copy');
-- His texts have gone.
update public.notifications set sent_at = now()
where user_id = pg_temp.t('arjun') and channel = 'sms' and sent_at is null;
select is((select count(*) filter (where n ->> 'channel' = 'sms' and n ->> 'words' like 'Mila: %')
      > 0 and count(*) filter (where n ->> 'channel' <> 'sms' and n ? 'words') = 0
    from jsonb_array_elements(public.export_data(pg_temp.t('arjun')) -> 'notifications') n),
  true, 'the words of texts, which name nobody, are in it too');
select tests.authenticate(pg_temp.t('dev'));
select is((select count(*)::int from public.feedback), 1,
  'and only their own row can be read');
select tests.as_postgres();

select * from finish();
rollback;
