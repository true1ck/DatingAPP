-- What a member is told about a date that did not go to plan: new times are
-- new, a withdrawn time is named, a missed date is not "met", nothing is blamed
-- on Mila that it did not do, feedback's report can be added to, help asked for
-- by mistake can be taken back, and a friend hears what the team found.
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

create function pg_temp.run(p_who text, p_sql text) returns void language plpgsql as $$
begin
  perform tests.authenticate(pg_temp.t(p_who));
  execute p_sql;
  perform tests.as_postgres();
end $$;

create function pg_temp.member(p_who text, p_phone text, p_gender public.gender)
returns void language plpgsql as $$
begin
  perform pg_temp.keep(p_who, tests.create_member(p_phone, 'active', p_gender));
  update public.profiles set first_name = initcap(p_who), area_id = (
      select id from public.areas where city_code = 'blr' and name = 'Indiranagar'),
    interested_in = array[case p_gender when 'woman' then 'man' else 'woman' end]::public.gender[]
  where id = pg_temp.t(p_who);
end $$;

create function pg_temp.match(p_name text, p_one text, p_two text) returns void
language plpgsql as $$
declare v_intro uuid := tests.create_intro(pg_temp.t(p_one), pg_temp.t(p_two), 'mutual');
begin
  update public.introductions set mutual_at = now() where id = v_intro;
  perform pg_temp.keep(p_name, public.create_date(v_intro));
  perform pg_temp.keep(p_name || '_intro', v_intro);
end $$;

-- A date booked for a time this far from now (negative: already past).
create function pg_temp.booked(p_name text, p_one text, p_two text, p_in interval)
returns void language plpgsql as $$
declare v_intro uuid := tests.create_intro(pg_temp.t(p_one), pg_temp.t(p_two), 'mutual');
  v_slot uuid; v_date uuid;
begin
  insert into public.venue_slots (venue_id, starts_at, capacity)
  values (pg_temp.t('venue'), now() + p_in, 9) returning id into v_slot;
  insert into public.dates (intro_id, slot_id, offered_slot_ids, status, confirmed_at)
  values (v_intro, v_slot, array[v_slot], 'booked', now()) returning id into v_date;
  perform pg_temp.keep(p_name, v_date);
  perform pg_temp.keep(p_name || '_slot', v_slot);
end $$;

create function pg_temp.card(p_who text, p_date text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.get_date(%L)', pg_temp.t(p_date)));
$$;

create function pg_temp.answer(p_who text, p_date text, p_answer text) returns jsonb
language sql as $$
  select pg_temp.call(p_who, format('select public.checkin(%L, %L)', pg_temp.t(p_date),
    p_answer));
$$;

grant execute on function pg_temp.t(text) to authenticated;

update public.cities set is_open = true where code = 'blr';

select pg_temp.member(w, p, g::public.gender) from (values
  ('asha', '+919800008101', 'woman'), ('ravi', '+919800008102', 'man'),
  ('mira', '+919800008103', 'woman'), ('arun', '+919800008104', 'man'),
  ('devi', '+919800008105', 'woman'), ('omar', '+919800008106', 'man'),
  ('nila', '+919800008107', 'woman'), ('kabir', '+919800008108', 'man'),
  ('lila', '+919800008109', 'woman'), ('hari', '+919800008110', 'man'),
  ('tara', '+919800008111', 'woman'), ('om', '+919800008112', 'man')) as x(w, p, g);
select pg_temp.keep('safety', tests.create_staff('saf810@test.invalid', 'safety'));

with v as (
  insert into public.venues (name, city_code, area_id, address, location, first_date_menu)
  select n, 'blr', a.id, '1 Slot Road',
    extensions.st_setsrid(extensions.st_makepoint(77.64, 12.97), 4326)::extensions.geography,
    'Two coffees'
  from public.areas a, unnest(array['Slot Cafe', 'Other Cafe']) n
  where a.city_code = 'blr' and a.name = 'Indiranagar' returning id, name
), s as (
  insert into public.venue_slots (venue_id, starts_at, capacity)
  select v.id, (((now() at time zone 'Asia/Kolkata')::date + d) + t)
    at time zone 'Asia/Kolkata', 9
  from v, generate_series(1, 7) d, unnest(array[time '11:00', time '19:00']) t
  returning venue_id
)
select pg_temp.keep('venue', (select id from v where name = 'Slot Cafe'));

---------------------------------------------------------------------------
-- New times are ones not seen before
---------------------------------------------------------------------------
select pg_temp.match('n', 'asha', 'ravi');
create temp table seen (round int, slot uuid);
insert into seen select 1, unnest(offered_slot_ids) from public.dates where id = pg_temp.t('n');
select pg_temp.run('asha', format('select public.request_new_times(%L)', pg_temp.t('n')));
insert into seen select 2, unnest(offered_slot_ids) from public.dates where id = pg_temp.t('n');
select pg_temp.run('ravi', format('select public.request_new_times(%L)', pg_temp.t('n')));
insert into seen select 3, unnest(offered_slot_ids) from public.dates where id = pg_temp.t('n');
select is((select count(*)::int || ' of ' || count(distinct slot) from seen), '6 of 6',
  'three rounds, six different times');

---------------------------------------------------------------------------
-- A time the café takes back is named until another is picked
---------------------------------------------------------------------------
select pg_temp.booked('w', 'mira', 'arun', interval '4 days');
select public.withdraw_slot(pg_temp.t('w_slot'));
select is((pg_temp.card('mira', 'w') #>> '{withdrawn,starts_at}')::timestamptz,
  (select starts_at from public.venue_slots where id = pg_temp.t('w_slot')),
  'the card says which time is off');
select is(pg_temp.card('mira', 'w') #>> '{withdrawn,venue}', 'Slot Cafe', 'and where');
select set_config('t.when', (select public.format_day_when(starts_at) from public.venue_slots
  where id = pg_temp.t('w_slot')), true);
-- The text waits out the night; this run may be at any hour.
update public.notifications set scheduled_for = now()
where user_id = pg_temp.t('mira') and kind = 'date_changed';
-- What push-send is given for the text: mira has no phone that takes pushes.
-- Run at night, the text is being held until morning: let it go now.
update public.notifications set scheduled_for = now()
where user_id = pg_temp.t('mira') and kind = 'date_changed';
select is((select x #>> '{sms,variables,time}' from jsonb_array_elements(public.claim_push(500)) x
    where x ->> 'kind' = 'date_changed' and x ->> 'user_id' = current_setting('t.mira')),
  current_setting('t.when'), 'the variable of the text is the time that is off');
select is((select title from public.notifications
    where user_id = pg_temp.t('mira') and kind = 'date_changed'),
  'Your date on ' || current_setting('t.when') || ' is off', 'and the list says it');
select pg_temp.run('mira', format('select public.book_date(%L, %L)', pg_temp.t('w'),
  (select offered_slot_ids[1] from public.dates where id = pg_temp.t('w'))));
select is(pg_temp.card('arun', 'w') ->> 'withdrawn', null, 'not once another is held');

---------------------------------------------------------------------------
-- A missed date is not "met"
---------------------------------------------------------------------------
select pg_temp.booked('m', 'devi', 'omar', interval '-1 day');
select pg_temp.run('devi', format('select public.submit_feedback(%L, false)', pg_temp.t('m')));
select is(array[pg_temp.card('devi', 'm') ->> 'step', pg_temp.card('devi', 'm') #>> '{missed,by}',
    pg_temp.card('devi', 'm') #>> '{missed,state}'], array['no_show', 'them', 'checking'],
  'she said he did not come: being looked at');
select is(array[pg_temp.card('omar', 'm') ->> 'step', pg_temp.card('omar', 'm') #>> '{missed,by}',
    pg_temp.card('omar', 'm') #>> '{missed,state}'], array['feedback_due', 'me', 'asked'],
  'he is asked for his side, and nothing is marked yet');
select public.apply_no_show(pg_temp.t('m'), pg_temp.t('devi'));
select is(pg_temp.card('devi', 'm') #>> '{missed,state}', 'confirmed', 'then it is confirmed');
select is((pg_temp.card('omar', 'm') -> 'missed') - 'paused_until',
  '{"by": "me", "state": "confirmed", "answered": false, "checked_in": false,
    "can_contest": true}'::jsonb,
  'he is shown it, and can still say otherwise');
select is(pg_temp.card('omar', 'm') ->> 'step', 'no_show', 'as missed, not met');
update public.dates set status = 'completed' where id = pg_temp.t('m');
select is(pg_temp.card('devi', 'm') ->> 'step', 'no_show', 'also once the date is closed off');

---------------------------------------------------------------------------
-- "Add what happened" adds to the report
---------------------------------------------------------------------------
select pg_temp.booked('r', 'nila', 'kabir', interval '-25 hours');
select pg_temp.run('nila', format(
  'select public.submit_feedback(%L, true, ''no'', ''yes'', false, ''He shouted.'')',
  pg_temp.t('r')));
select set_config('t.added', pg_temp.call('nila', format(
  'select public.report_user(%L, ''feedback'', %L, ''harassment'', ''Then followed me.'', false)',
  pg_temp.t('kabir'), pg_temp.t('r')))::text, true);
select is((select count(*)::int from public.reports where reporter_id = pg_temp.t('nila')), 1,
  'one report, not two');
select is(current_setting('t.added')::jsonb ->> 'added', 'true', 'said so');
select is((select 'R-' || upper(left(replace(id::text, '-', ''), 8)) from public.reports
    where reporter_id = pg_temp.t('nila')),
  current_setting('t.added')::jsonb ->> 'reference', 'the same reference');
select is((select category || '|' || details from public.reports
    where reporter_id = pg_temp.t('nila')),
  E'harassment|He shouted.\n\nThen followed me.', 'with both accounts');

---------------------------------------------------------------------------
-- Closing an account is not "Mila cancelled"
---------------------------------------------------------------------------
select pg_temp.booked('a', 'lila', 'hari', interval '5 days');
select public.cancel_booking(pg_temp.t('a'), 'account', pg_temp.t('lila'), null, 'rules', true);
select is(pg_temp.card('lila', 'a') ->> 'cancelled_by', 'my_account', 'to who closed it');
select is(pg_temp.card('hari', 'a') ->> 'cancelled_by', 'unknown', 'to the other, no one named');

---------------------------------------------------------------------------
-- A block before any time was agreed closes an introduction, not a date
---------------------------------------------------------------------------
select pg_temp.match('b', 'tara', 'om');
select pg_temp.run('tara', format('select to_jsonb(public.block_user(%L))', pg_temp.t('om')));
select is(pg_temp.card('om', 'b') ->> 'cancelled_by', 'closed', 'nothing was cancelled by Mila');
select is((select string_agg(kind || ':' || critical::text, ' ') from public.notifications
    where user_id = pg_temp.t('om') and channel = 'push'
      and kind in ('date_cancelled', 'plans_closed')),
  'plans_closed:false', 'and no alarm about a date');

---------------------------------------------------------------------------
-- Help by mistake, days after the date
---------------------------------------------------------------------------
select pg_temp.booked('h', 'asha', 'arun', interval '-2 days');
select pg_temp.run('arun', format('select public.checkin(%L, ''need_help'')', pg_temp.t('h')));
select is(pg_temp.answer('arun', 'h', 'all_good') #>> '{checkin,answer}', 'all_good',
  '"I''m okay" is taken while help is open');
select is((select (resolved_at is null and escalated_at is not null)::text
    from public.date_checkins
    where date_id = pg_temp.t('h') and user_id = pg_temp.t('arun') and reason = 'need_help'),
  'true', 'and a person still closes it');
-- Saying so afterwards is no proof of having been there.
select pg_temp.run('asha', format('select public.submit_feedback(%L, false)', pg_temp.t('h')));
select public.apply_no_show(pg_temp.t('h'), pg_temp.t('asha'));
select is((select no_show_outcome from public.feedback
    where date_id = pg_temp.t('h') and user_id = pg_temp.t('asha')), 'penalty',
  'an answer outside the date does not dispute a no-show');

---------------------------------------------------------------------------
-- What the friend with the link is told
---------------------------------------------------------------------------
select pg_temp.booked('s', 'mira', 'ravi', interval '1 hour');
insert into public.share_links (token, user_id, date_id, expires_at)
values ('tok810tok810tok810tok810', pg_temp.t('mira'), pg_temp.t('s'), now() + interval '1 day');
select pg_temp.run('mira', format('select public.checkin(%L, ''need_help'')', pg_temp.t('s')));
select pg_temp.keep('incident', (select id from public.date_checkins
  where date_id = pg_temp.t('s') and user_id = pg_temp.t('mira') and reason = 'need_help'));
select pg_temp.run('safety', format(
  'select public.admin_checkin_resolve(%L, ''safe'', ''Spoke to her.'')', pg_temp.t('incident')));
select is(public.get_shared_date('tok810tok810tok810tok810') ->> 'checkin', 'reached',
  'reached and safe is said as that');
update public.date_checkins set outcome = 'unreachable' where id = pg_temp.t('incident');
select is(public.get_shared_date('tok810tok810tok810tok810') ->> 'checkin', 'not_reached',
  'and not reached, as that');

select * from finish();
rollback;
