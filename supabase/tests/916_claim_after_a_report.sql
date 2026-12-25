-- A claim that someone didn't come, made by a person they reported about that
-- date, is for staff. And the question put to them is still heard after a block,
-- a report or the other account closing.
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
create function pg_temp.didnt_come(p_who text, p_date text) returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.submit_feedback(%L, false)',
    pg_temp.t(p_date)));
$$;
create function pg_temp.report(p_who text, p_about text, p_type text, p_context uuid,
  p_category text, p_block boolean default true)
returns jsonb language sql as $$
  select pg_temp.call(p_who, format('select public.report_user(%L, %L, %L, %L, null, %L)',
    pg_temp.t(p_about), p_type, p_context, p_category, p_block));
$$;
create function pg_temp.outcome(p_who text, p_date text) returns text language sql as $$
  select coalesce(no_show_outcome, 'waiting') from public.feedback
  where date_id = pg_temp.t(p_date) and user_id = pg_temp.t(p_who);
$$;
create function pg_temp.paused(p_who text) returns boolean language sql as $$
  select coalesce(cooldown_until > now(), false) from public.profiles
  where id = pg_temp.t(p_who);
$$;
create function pg_temp.refunds(p_date text) returns int language sql as $$
  select count(*)::int from public.refunds r join public.payments p on p.id = r.payment_id
  where p.date_id = pg_temp.t(p_date) and r.reason = 'no_show';
$$;
create function pg_temp.claim_report(p_date text) returns text language sql as $$
  select details from public.reports
  where context_id = pg_temp.t(p_date) and category = 'no_show' and context_type = 'feedback';
$$;
create function pg_temp.waiting(p_who text) returns text language sql as $$
  select coalesce(string_agg(kind, ' ' order by kind), 'none') from public.notifications
  where user_id = pg_temp.t(p_who) and sent_at is null
    and kind in ('no_show_claim', 'date_answer');
$$;

update public.cities set is_open = true where code = 'blr';
select pg_temp.member(w, p, g::public.gender) from (values
  ('asha', '+919800091601', 'woman'), ('arjun', '+919800091602', 'man'),
  ('nila', '+919800091603', 'woman'), ('dev', '+919800091604', 'man'),
  ('mira', '+919800091605', 'woman'), ('om', '+919800091606', 'man'),
  ('tara', '+919800091607', 'woman'), ('hari', '+919800091608', 'man'),
  ('lila', '+919800091609', 'woman'), ('kabir', '+919800091610', 'man'),
  ('uma', '+919800091611', 'woman'), ('ravi', '+919800091612', 'man')) as x(w, p, g);
with v as (
  insert into public.venues (name, city_code, area_id, address, location, first_date_menu)
  select 'Late Cafe', 'blr', a.id, '1 Late Road',
    extensions.st_setsrid(extensions.st_makepoint(77.64, 12.97), 4326)::extensions.geography,
    'Two coffees'
  from public.areas a where a.city_code = 'blr' and a.name = 'Indiranagar' returning id
)
select pg_temp.keep('venue', id) from v;

---------------------------------------------------------------------------
-- Reported from the date, then claimed by the one reported
---------------------------------------------------------------------------
select pg_temp.booked('a', 'asha', 'arjun', interval '4 hours');
select pg_temp.report('arjun', 'asha', 'date', pg_temp.t('a'), 'harassment');
select pg_temp.didnt_come('asha', 'a');
select is(pg_temp.waiting('arjun'), 'date_answer no_show_claim', 'he is still asked');
select public.finish_dates(now() + interval '49 hours');
select is(pg_temp.outcome('asha', 'a'), 'disputed', 'unanswered, it goes to staff');
select ok(not pg_temp.paused('arjun'), 'nobody is paused');
select is(pg_temp.refunds('a'), 0, 'and nothing is refunded');
select matches(pg_temp.claim_report('a'), '^The one said not to have come had reported them',
  'staff are told why');

---------------------------------------------------------------------------
-- Reported another way since the date began, after the claim; and blocked
---------------------------------------------------------------------------
select pg_temp.booked('n', 'nila', 'dev', interval '5 hours');
select pg_temp.didnt_come('nila', 'n');
select is(pg_temp.waiting('dev'), 'date_answer no_show_claim', 'the question is on its way');
select pg_temp.report('dev', 'nila', 'profile', pg_temp.t('nila'), 'other');
select is(pg_temp.waiting('dev'), 'date_answer no_show_claim', 'a block does not take it');
select public.finish_dates(now() + interval '49 hours');
select is(pg_temp.outcome('nila', 'n'), 'disputed', 'staff decide that one too');

---------------------------------------------------------------------------
-- A plain block, or the claimant closing their account, leaves the question
---------------------------------------------------------------------------
select pg_temp.booked('m', 'mira', 'om', interval '6 hours');
select pg_temp.didnt_come('mira', 'm');
select pg_temp.call('om', format('select to_jsonb(public.block_user(%L))', pg_temp.t('mira')));
select is(pg_temp.waiting('om'), 'date_answer no_show_claim', 'still to be heard after a block');
select public.close_member(pg_temp.t('mira'), 'delete');
select is(pg_temp.waiting('om'), 'date_answer no_show_claim', 'and after she closes her account');
select public.finish_dates(now() + interval '49 hours');
select is(pg_temp.outcome('mira', 'm'), 'penalty', 'a block alone is not a report');

---------------------------------------------------------------------------
-- What doesn't send it to staff
---------------------------------------------------------------------------
-- A report from before the date, about something else.
select pg_temp.booked('t', 'tara', 'hari', interval '7 hours');
select pg_temp.report('hari', 'tara', 'intro',
  (select intro_id from public.dates where id = pg_temp.t('t')), 'other', false);
update public.reports set created_at = now() - interval '3 days'
where reporter_id = pg_temp.t('hari');
select pg_temp.didnt_come('tara', 't');
select public.finish_dates(now() + interval '49 hours');
select is(pg_temp.outcome('tara', 't'), 'penalty', 'an older report is not about this date');

-- The claimant's own report about the other.
select pg_temp.booked('l', 'lila', 'kabir', interval '8 hours');
select pg_temp.report('lila', 'kabir', 'date', pg_temp.t('l'), 'other', false);
select pg_temp.didnt_come('lila', 'l');
select public.finish_dates(now() + interval '49 hours');
select is(pg_temp.outcome('lila', 'l'), 'penalty', 'reporting them does not shield a claim');

-- They agree they weren't there: their own word is taken.
select pg_temp.booked('u', 'uma', 'ravi', interval '9 hours');
select pg_temp.report('ravi', 'uma', 'date', pg_temp.t('u'), 'other', false);
select pg_temp.didnt_come('uma', 'u');
select pg_temp.call('ravi', format('select public.answer_no_show(%L, false)', pg_temp.t('u')));
select is(pg_temp.outcome('uma', 'u'), 'penalty', 'saying they could not make it settles it');

select * from finish();
rollback;
