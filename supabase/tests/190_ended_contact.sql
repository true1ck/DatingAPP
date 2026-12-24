-- What is left to see once contact has ended, and what a member on hold sees.
begin;
select no_plan();

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
create function pg_temp.area(p_name text) returns uuid language sql as $$
  select id from public.areas where city_code = 'blr' and name = p_name;
$$;

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

-- A member with a name, an area and three approved photos, kept as t.<name>.
create function pg_temp.member(p_name text, p_no int, p_gender public.gender)
returns void language plpgsql as $$
declare
  v_id uuid := tests.create_member('+91970000' || lpad(p_no::text, 4, '0'), 'active', p_gender);
  v_photo uuid;
  v_path text;
begin
  update public.profiles set first_name = initcap(p_name), area_id = pg_temp.area('Indiranagar'),
    interested_in = array[case p_gender when 'woman' then 'man' else 'woman' end]::public.gender[]
  where id = v_id;
  for i in 0..2 loop
    v_photo := gen_random_uuid();
    v_path := v_id || '/checked/' || v_photo || '.jpg';
    insert into storage.objects (bucket_id, name) values ('photos', v_path);
    insert into public.photos (user_id, id, storage_path, position, moderation, width, height)
    values (v_id, v_photo, v_path, i, 'approved', 800, 1000);
  end loop;
  perform set_config('t.' || p_name, v_id::text, true);
end $$;

create function pg_temp.call(p_user uuid, p_sql text) returns jsonb language plpgsql as $$
declare v_result jsonb;
begin
  perform tests.authenticate(p_user);
  execute p_sql into v_result;
  perform tests.as_postgres();
  return v_result;
end $$;

-- What a member can count, under row security.
create function pg_temp.sees(p_user uuid, p_sql text) returns int language plpgsql as $$
declare v_n int;
begin
  perform tests.authenticate(p_user);
  execute p_sql into v_n;
  perform tests.as_postgres();
  return v_n;
end $$;

create function pg_temp.refused(p_user uuid, p_sql text, p_code text, p_what text)
returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(p_user);
  v_out := throws_ok(p_sql, 'P0001', p_code, p_what);
  perform tests.as_postgres();
  return v_out;
end $$;

-- Everything the viewer can reach of the other: profile, photos, the view and rows.
create function pg_temp.reach(p_viewer uuid, p_other uuid) returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(p_viewer);
  select concat_ws(' ', public.can_see_profile(p_other), public.can_see_photos(p_other),
    (select count(*) from public.public_profiles p where p.id = p_other),
    (select count(*) from public.photos p where p.user_id = p_other),
    (select count(*) from storage.objects o
     where o.bucket_id = 'photos' and o.name like p_other::text || '/%')) into v_out;
  perform tests.as_postgres();
  return v_out;
end $$;

-- A mutual introduction and a booked date; t.<name>_d and t.<name>_c.
create function pg_temp.date(p_name text, p_one text, p_two text, p_days int)
returns void language plpgsql as $$
declare
  v_intro uuid := tests.create_intro(pg_temp.t(p_one), pg_temp.t(p_two), 'mutual');
  v_date uuid;
  v_slot uuid;
begin
  update public.introductions set mutual_at = now() where id = v_intro;
  insert into public.venue_slots (venue_id, starts_at, capacity)
  values (pg_temp.t('venue'), now() + make_interval(days => p_days), 5) returning id into v_slot;
  insert into public.dates (intro_id, offered_slot_ids, mutual_at, book_by)
  values (v_intro, array[v_slot], now(), now() + interval '72 hours') returning id into v_date;
  perform public.slot_take(v_slot);
  update public.dates set status = 'booked', confirmed_at = now(), slot_id = v_slot
  where id = v_date;
  perform set_config('t.' || p_name || '_d', v_date::text, true);
  perform set_config('t.' || p_name || '_c',
    (select id::text from public.conversations where date_id = v_date), true);
end $$;

create function pg_temp.report(p_user text, p_other text, p_category text, p_block boolean)
returns jsonb language sql as $$
  select pg_temp.call(pg_temp.t(p_user), format(
    'select public.report_user(%L, ''profile'', null, %L, ''what happened'', %L)',
    pg_temp.t(p_other), p_category, p_block));
$$;

-- The other person's card in a date and in its chat.
create function pg_temp.date_other(p_viewer text, p_date text) returns jsonb language sql as $$
  select pg_temp.call(pg_temp.t(p_viewer),
    format('select public.get_date(%L)', pg_temp.t(p_date))) -> 'other';
$$;
create function pg_temp.chat_other(p_viewer text, p_chat text) returns jsonb language sql as $$
  select pg_temp.call(pg_temp.t(p_viewer),
    format('select public.get_conversation(%L)', pg_temp.t(p_chat))) -> 'other';
$$;

grant execute on function pg_temp.t(text) to authenticated;

update public.cities set is_open = true where code = 'blr';
update public.app_config set value = 'false' where key = 'payments_enabled';
insert into public.venues (name, city_code, area_id, address)
values ('Quiet Cafe', 'blr', pg_temp.area('Indiranagar'), '1 Church Street');
select set_config('t.venue',
  (select id::text from public.venues where name = 'Quiet Cafe'), true);

select pg_temp.member(n.name, n.no, n.gender::public.gender) from (values
  ('bea', 1, 'woman'), ('arun', 2, 'man'), ('cara', 3, 'woman'), ('dev', 4, 'man'),
  ('esha', 5, 'woman'), ('farid', 6, 'man'), ('gia', 7, 'woman'), ('hari', 8, 'man'),
  ('ila', 9, 'woman'), ('jai', 10, 'man')) as n(name, no, gender);

---------------------------------------------------------------------------
-- A serious report ends what the two see of each other, block or no block
---------------------------------------------------------------------------
select pg_temp.date('ba', 'bea', 'arun', 3);
select is(pg_temp.reach(pg_temp.t('arun'), pg_temp.t('bea')), 't t 1 3 3',
  'before: a match sees the profile and photos');

select pg_temp.report('bea', 'arun', 'harassment', false);
select is((select count(*)::int from public.blocks), 0, 'without a block');
select is(pg_temp.reach(pg_temp.t('arun'), pg_temp.t('bea')), 'f f 0 0 0',
  'the reported member sees nothing of the reporter');
select pg_temp.refused(pg_temp.t('arun'),
  format('select public.get_profile(%L)', pg_temp.t('bea')), 'not_visible',
  'nor the profile call');
select is(pg_temp.call(pg_temp.t('arun'), 'select public.get_week_intros()') -> 'intros',
  '[]'::jsonb, 'the introduction and its note are gone');
select is(pg_temp.reach(pg_temp.t('bea'), pg_temp.t('arun')), 'f f 0 0 0',
  'and the other way round');
select is(pg_temp.chat_other('arun', 'ba_c') - 'age',
  jsonb_build_object('id', pg_temp.t('bea'), 'first_name', 'A member', 'area', null,
    'verified', false, 'private_photos', false, 'photo', null),
  'the old chat gives a blank card');
select is(pg_temp.date_other('arun', 'ba_d') ->> 'first_name', 'A member', 'so does the old date');
select is(pg_temp.date_other('bea', 'ba_d') ->> 'first_name', 'Arun',
  'the reporter still knows who it was');
select is(pg_temp.date_other('bea', 'ba_d') -> 'area', 'null'::jsonb, 'but not where they are');

update public.reports set status = 'dismissed' where reported_id = pg_temp.t('arun');
select is(pg_temp.reach(pg_temp.t('arun'), pg_temp.t('bea')), 'f f 0 0 0',
  'dismissing the report does not reopen it');

-- A lesser report without a block changes nothing between them.
select pg_temp.date('ef', 'esha', 'farid', 4);
select pg_temp.report('esha', 'farid', 'other', false);
select is(pg_temp.reach(pg_temp.t('farid'), pg_temp.t('esha')), 't t 1 3 3',
  'a P2 report on its own hides nothing');

-- The same at an event, where the two have no introduction.
with host as (
  insert into public.partners (name, kind, city_code, contact_email, vetted_at)
  values ('Run Club', 'run_club', 'blr', 'run@example.com', now()) returning id
), made as (
  insert into public.events (partner_id, city_code, venue_id, title, starts_at, ends_at,
    capacity, approved_at, submitted_at)
  select host.id, 'blr', pg_temp.t('venue'), 'Sunday run', now() - interval '4 hours',
    now() - interval '1 hour', 20, now(), now() from host returning id
)
insert into public.event_rsvps (event_id, user_id, status, checked_in_at)
select made.id, m.id, 'going', now() from made,
  (values (pg_temp.t('ila')), (pg_temp.t('jai'))) as m(id);
select is(pg_temp.reach(pg_temp.t('jai'), pg_temp.t('ila')), 't t 1 3 3',
  'at an event, both can see each other');
select pg_temp.call(pg_temp.t('ila'), format(
  'select public.report_user(%L, ''event'', null, ''scam'', ''asked for money'', false)',
  pg_temp.t('jai')));
-- Whether or not the report holds them back from others.
update public.reports set holds = false where reported_id = pg_temp.t('jai');
select is(pg_temp.reach(pg_temp.t('jai'), pg_temp.t('ila')), 'f f 0 0 0',
  'after a serious report they can''t');

---------------------------------------------------------------------------
-- Someone blocked, banned or gone is a blank card, not a live one
---------------------------------------------------------------------------
select pg_temp.date('cd', 'cara', 'dev', 5);
-- Cara turns 30 between the introduction and today.
update public.profiles
set birth_date = (current_date - interval '30 years' - interval '10 days')::date
where id = pg_temp.t('cara');
update public.introductions set sent_at = now() - interval '20 days'
where a_id = least(pg_temp.t('cara'), pg_temp.t('dev'))
  and b_id = greatest(pg_temp.t('cara'), pg_temp.t('dev'));
select is(pg_temp.chat_other('dev', 'cd_c') ->> 'age', '30', 'before: the live card');

select pg_temp.call(pg_temp.t('cara'),
  format('select to_jsonb(public.block_user(%L))', pg_temp.t('dev')));
update public.profiles set first_name = 'Nadia', area_id = pg_temp.area('Koramangala')
where id = pg_temp.t('cara');

select is(pg_temp.chat_other('dev', 'cd_c'),
  jsonb_build_object('id', pg_temp.t('cara'), 'first_name', 'A member', 'age', 29,
    'area', null, 'verified', false, 'private_photos', false, 'photo', null),
  'blocked: nothing new about them, and no name');
select is(pg_temp.date_other('dev', 'cd_d'), pg_temp.chat_other('dev', 'cd_c'),
  'the old date shows the same');
select is(pg_temp.chat_other('cara', 'cd_c') ->> 'first_name', 'Dev',
  'the one who blocked keeps the name');
select is(pg_temp.chat_other('cara', 'cd_c') -> 'area', 'null'::jsonb, 'without the area');

update public.profiles set onboarding_state = 'banned' where id = pg_temp.t('farid');
select is(pg_temp.date_other('esha', 'ef_d') ->> 'first_name', 'A member', 'a banned member too');
select is(pg_temp.date_other('esha', 'ef_d') -> 'area', 'null'::jsonb, 'with no area');
update public.profiles set onboarding_state = 'deleted', deleted_at = now()
where id = pg_temp.t('farid');
select is(pg_temp.date_other('esha', 'ef_d') ->> 'first_name', 'A member', 'and a deleted one');

---------------------------------------------------------------------------
-- On hold: no reading of anybody else
---------------------------------------------------------------------------
select pg_temp.date('gh', 'gia', 'hari', 6);
select is(pg_temp.reach(pg_temp.t('gia'), pg_temp.t('hari')), 't t 1 3 3', 'before the hold');
select isnt(pg_temp.call(pg_temp.t('gia'), format('select public.get_date(%L)',
  pg_temp.t('gh_d'))) #> '{slot,their_travel_minutes}', 'null'::jsonb, 'with their journey');

update public.profiles set suspended_at = now() where id = pg_temp.t('gia');
select is(pg_temp.reach(pg_temp.t('gia'), pg_temp.t('hari')), 'f f 0 0 0',
  'a suspended member sees no profile or photo');
select pg_temp.refused(pg_temp.t('gia'),
  format('select public.get_profile(%L)', pg_temp.t('hari')), 'not_visible', 'by any call');
select is(pg_temp.call(pg_temp.t('gia'), 'select public.get_week_intros()')
  - 'next_drop_at' - 'last_drop' - 'matching_open' - 'reveal' - 'paused' - 'had_intros',
  '{"intros": [], "suspended": true, "on_hold": true}'::jsonb,
  'no introductions, and is told why');
select is(pg_temp.date_other('gia', 'gh_d') ->> 'first_name', 'Hari',
  'their date still says who it was with');
select is(concat_ws(' ', pg_temp.date_other('gia', 'gh_d') -> 'area',
  pg_temp.date_other('gia', 'gh_d') #>> '{photo,locked}'), 'null true',
  'but no area and no picture');
select is(pg_temp.call(pg_temp.t('gia'), format('select public.get_date(%L)',
  pg_temp.t('gh_d'))) #> '{slot,their_travel_minutes}', 'null'::jsonb, 'and no journey time');
select is(pg_temp.sees(pg_temp.t('gia'),
  format('select count(*) from public.photos where user_id = %L', pg_temp.t('gia'))), 3,
  'their own photos stay theirs');
select is(pg_temp.reach(pg_temp.t('hari'), pg_temp.t('gia')), 't t 1 3 3',
  'the hold is on what they see, not on who sees them');

update public.profiles set suspended_at = null where id = pg_temp.t('gia');
select is(pg_temp.reach(pg_temp.t('gia'), pg_temp.t('hari')), 't t 1 3 3',
  'lifting it gives it all back');

select * from finish();
rollback;
