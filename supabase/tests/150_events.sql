-- WP8: events and partners. Vetting, approval, tickets with a waiting list and a
-- balance rule, the door, picks and who may see whom, and the partner's screens.
begin;
select no_plan();

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;

create function pg_temp.keep(p_name text, p_value text) returns void language sql as $$
  select set_config('t.' || p_name, p_value, true);
$$;

create function pg_temp.member(p_name text, p_phone text, p_gender public.gender)
returns uuid language plpgsql as $$
declare v_id uuid := tests.create_member(p_phone, 'active', p_gender);
begin
  update public.profiles set first_name = initcap(p_name),
    interested_in = array['woman', 'man', 'nonbinary']::public.gender[],
    area_id = (select id from public.areas where city_code = 'blr' order by name limit 1)
  where id = v_id;
  perform pg_temp.keep(p_name, v_id::text);
  return v_id;
end $$;

create function pg_temp.photo(p_user uuid) returns void language plpgsql as $$
declare v_id uuid := gen_random_uuid(); v_path text := p_user || '/checked/' || v_id || '.jpg';
begin
  insert into storage.objects (bucket_id, name) values ('photos', v_path);
  insert into public.photos (user_id, id, storage_path, position, moderation, width, height)
  values (p_user, v_id, v_path, 0, 'approved', 800, 1000);
end $$;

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

create function pg_temp.refused(p_who text, p_sql text, p_code text, p_what text)
returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  v_out := throws_ok(p_sql, 'P0001', p_code, p_what);
  perform tests.as_postgres();
  return v_out;
end $$;

create function pg_temp.denied(p_who text, p_sql text, p_what text)
returns text language plpgsql as $$
declare v_out text;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  v_out := throws_ok(p_sql, '42501', null, p_what);
  perform tests.as_postgres();
  return v_out;
end $$;

-- What one statement returns, as that person.
create function pg_temp.value(p_who text, p_sql text) returns text language plpgsql as $$
declare v_result text;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  execute p_sql into v_result;
  perform tests.as_postgres();
  return v_result;
end $$;

create function pg_temp.save(p_who text, p_event jsonb, p_submit boolean default false)
returns jsonb language sql as $$
  select pg_temp.call(p_who,
    format('select public.partner_event_save(%L::jsonb, %L)', p_event, p_submit));
$$;

create function pg_temp.hint(p_who text, p_event jsonb, p_submit boolean default true)
returns jsonb language plpgsql as $$
declare v_hint text;
begin
  perform tests.authenticate(pg_temp.t(p_who));
  begin
    perform public.partner_event_save(p_event, p_submit);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
  end;
  perform tests.as_postgres();
  return (select jsonb_agg(x order by x) from jsonb_array_elements_text(v_hint::jsonb) x);
end $$;

create function pg_temp.form(p_more jsonb default '{}') returns jsonb language sql as $$
  select jsonb_build_object(
    'title', 'Sunday run and coffee',
    'description', 'Five easy kilometres, then filter coffee.',
    'starts_at', now() + interval '10 days',
    'ends_at', now() + interval '10 days 3 hours',
    'venue_id', current_setting('t.venue'),
    'capacity', 4,
    'price_paise', 20000) || p_more;
$$;

-- An approved event made straight in the table, for scenes that need one.
create function pg_temp.event(
  p_name text, p_partner text, p_capacity int default 20, p_more interval default '5 days',
  p_share numeric default null
) returns uuid language plpgsql as $$
declare v_id uuid;
begin
  insert into public.events (partner_id, city_code, venue_id, title, starts_at, ends_at,
    capacity, target_women_share, approved_at, submitted_at)
  values (pg_temp.t(p_partner), 'blr', pg_temp.t('venue'), initcap(p_name), now() + p_more,
    now() + p_more + interval '3 hours', p_capacity, p_share, now(), now())
  returning id into v_id;
  perform pg_temp.keep(p_name, v_id::text);
  return v_id;
end $$;

create function pg_temp.rsvp(p_who text, p_event text, p_going boolean default true)
returns jsonb language sql as $$
  select pg_temp.call(p_who,
    format('select public.rsvp_event(%L, %L)', pg_temp.t(p_event), p_going));
$$;

create function pg_temp.status(p_who text, p_event text) returns text language sql as $$
  select status from public.event_rsvps
  where user_id = pg_temp.t(p_who) and event_id = pg_temp.t(p_event);
$$;

create function pg_temp.ticket(p_who text, p_event text) returns text language sql as $$
  select ticket_code from public.event_rsvps
  where user_id = pg_temp.t(p_who) and event_id = pg_temp.t(p_event);
$$;

create function pg_temp.door(p_host text, p_event text, p_code text) returns jsonb
language sql as $$
  select pg_temp.call(p_host,
    format('select public.partner_check_in(%L, %L)', pg_temp.t(p_event), p_code));
$$;

create function pg_temp.move(p_event text, p_start interval) returns void language sql as $$
  update public.events set starts_at = now() + p_start,
    ends_at = now() + p_start + interval '3 hours'
  where id = pg_temp.t(p_event);
$$;

create function pg_temp.sent(p_who text, p_kind text) returns int language sql as $$
  select count(*)::int from public.notifications
  where user_id = pg_temp.t(p_who) and kind = p_kind;
$$;

---------------------------------------------------------------------------
-- People, a café, two hosts
---------------------------------------------------------------------------
select pg_temp.keep('owner', tests.create_staff('owner@events.test', 'owner')::text);
select pg_temp.keep('reviewer', tests.create_staff('reviewer@events.test', 'reviewer')::text);
select pg_temp.keep('safety', tests.create_staff('safety@events.test', 'safety')::text);
select pg_temp.keep('host', tests.create_web_user('host@events.test')::text);
select pg_temp.keep('rival', tests.create_web_user('rival@events.test')::text);
with v as (
  insert into public.venues (name, city_code, area_id, address)
  select 'Lakeside Cafe', 'blr', id, '2 Lake Road' from public.areas
  where city_code = 'blr' order by name limit 1
  returning id)
select pg_temp.keep('venue', id::text) from v;

select pg_temp.refused('reviewer', 'select public.admin_partners()', 'not_allowed',
  'only an owner sees partners');
select pg_temp.refused('owner', $$ select public.admin_partner_save('{"name": "X"}') $$,
  'invalid_partner', 'a partner needs a kind, a city and an address');
select pg_temp.keep('partner', pg_temp.call('owner', $$ select public.admin_partner_save(
  '{"name": "Run Club", "kind": "run_club", "city_code": "blr",
    "contact_email": "club@events.test"}') $$) ->> 'id');
select pg_temp.keep('other', pg_temp.call('owner', $$ select public.admin_partner_save(
  '{"name": "Mixers", "kind": "event_host", "city_code": "blr",
    "contact_email": "mix@events.test", "share_bps": 1000}') $$) ->> 'id');
insert into public.partner_users (user_id, partner_id)
values (pg_temp.t('host'), pg_temp.t('partner')), (pg_temp.t('rival'), pg_temp.t('other'));

select is(pg_temp.call('owner', format($$ select public.admin_partner_vet(%L,
    '{"video_call": true, "two_references": true}') $$, pg_temp.t('partner'))) ->> 'live',
  'false', 'half a checklist is not live');
select pg_temp.refused('owner', format($$ select public.admin_partner_vet(%L,
    '{"video_call": "yes"}') $$, pg_temp.t('partner')), 'invalid_partner',
  'a tick is true or false');

---------------------------------------------------------------------------
-- A draft, sent, looked at
---------------------------------------------------------------------------
select pg_temp.refused('reviewer', 'select public.partner_events_list()', 'not_allowed',
  'partner calls need a partner account');
select is(pg_temp.hint('host', '{"title": "x", "capacity": "many", "starts_at": "soon"}'),
  '["capacity", "ends_at", "starts_at", "title", "venue_id"]'::jsonb,
  'the form says which fields are wrong');
select is(pg_temp.hint('host', pg_temp.form(jsonb_build_object(
    'starts_at', '2027-03-01T10:00:00', 'age_min', 30, 'age_max', 25,
    'target_women_share', 2, 'price_paise', -1))),
  '["age_max", "price_paise", "starts_at", "target_women_share"]'::jsonb,
  'times need their offset, ages and money must make sense');
select pg_temp.refused('host', format('select public.partner_event_save(%L::jsonb, false)',
    pg_temp.form('{"description": "Message me on whatsapp"}')),
  'contains_contact_details', 'no contact details in the words');

select pg_temp.keep('draft', pg_temp.save('host', pg_temp.form()) ->> 'event_id');
select is((select submitted_at from public.events where id = pg_temp.t('draft')), null,
  'saved as a draft');
select is(pg_temp.call('reviewer', 'select public.admin_events_queue()'), '[]'::jsonb,
  'a draft is nobody else''s business');
select is(pg_temp.save('host',
    jsonb_build_object('event_id', pg_temp.t('draft'), 'capacity', 30), true) ->> 'status',
  'waiting_approval', 'changing one field and sending it');
select is((select title || '/' || capacity || '/' || target_women_share || '/' || price_paise
  from public.events where id = pg_temp.t('draft')), 'Sunday run and coffee/30/0.500/20000',
  'keeps the rest, with an even split by default');
select is(pg_temp.call('reviewer', 'select public.admin_events_queue()') #>> '{0,partner,name}',
  'Run Club', 'it is in the queue');
select is((select x ->> 'count' from jsonb_array_elements(
    pg_temp.call('reviewer', 'select public.admin_home()') -> 'queues') x
  where x ->> 'queue' = 'events'), '1', 'and counted on the home page');

select pg_temp.refused('safety', format($$ select public.admin_event_decide(%L, 'approve') $$,
  pg_temp.t('draft')), 'not_allowed', 'safety staff don''t approve events');
select pg_temp.refused('reviewer', format($$ select public.admin_event_decide(%L, 'maybe') $$,
  pg_temp.t('draft')), 'invalid_decision', 'approve or ask for changes');
select pg_temp.refused('reviewer', format($$ select public.admin_event_decide(%L, 'approve') $$,
  pg_temp.t('draft')), 'partner_not_vetted', 'an unvetted host can''t go live');
select pg_temp.refused('reviewer', format(
  $$ select public.admin_event_decide(%L, 'request_changes') $$, pg_temp.t('draft')),
  'note_required', 'changes need saying');
select is(pg_temp.call('reviewer', format(
    $$ select public.admin_event_decide(%L, 'request_changes', 'Say where to meet.') $$,
    pg_temp.t('draft'))) ->> 'status', 'draft', 'sent back');
select is(pg_temp.call('host', 'select public.partner_events_list()') #>> '{0,review_note}',
  'Say where to meet.', 'the host reads why');
select pg_temp.refused('reviewer', format($$ select public.admin_event_decide(%L, 'approve') $$,
  pg_temp.t('draft')), 'not_pending', 'nothing to decide until it is sent again');

select pg_temp.call('owner', format($$ select public.admin_partner_vet(%L,
  '{"video_call": true, "two_references": true, "venue_permission": true,
    "code_of_conduct": true, "note": "Spoke on video."}') $$, pg_temp.t('partner')));
select pg_temp.call('owner', format($$ select public.admin_partner_vet(%L,
  '{"video_call": true, "two_references": true, "venue_permission": true,
    "code_of_conduct": true}') $$, pg_temp.t('other')));
select is(pg_temp.call('owner', 'select public.admin_partners()') #>> '{1,live}', 'true',
  'vetted in full, the host is live');

-- A picture, into the host's own draft only.
select lives_ok(format($$ select pg_temp.run('host',
  'insert into storage.objects (bucket_id, name) values (''event-assets'', ''%s/cover.jpg'')') $$,
  pg_temp.t('draft')), 'the host uploads a picture');
select pg_temp.denied('rival', format(
  $$ insert into storage.objects (bucket_id, name) values ('event-assets', '%s/x.jpg') $$,
  pg_temp.t('draft')), 'another host can''t');
select pg_temp.denied('host', format(
  $$ insert into storage.objects (bucket_id, name) values ('event-assets', '%s/a/x.jpg') $$,
  pg_temp.t('draft')), 'nor into folders below');
select is(pg_temp.value('rival',
  $$ select count(*) from storage.objects where bucket_id = 'event-assets' $$), '0',
  'and no host can list the pictures');
select is(pg_temp.hint('host', jsonb_build_object('event_id', pg_temp.t('draft'),
    'image_path', pg_temp.t('draft') || '/missing.jpg'), false), '["image_path"]'::jsonb,
  'the picture has to be there');
select is(pg_temp.save('host', jsonb_build_object('event_id', pg_temp.t('draft'),
    'image_path', pg_temp.t('draft') || '/cover.jpg'), true) ->> 'image_path',
  pg_temp.t('draft') || '/cover.jpg', 'and then it is');
select is(pg_temp.call('reviewer', format($$ select public.admin_event_decide(%L, 'approve') $$,
  pg_temp.t('draft'))) ->> 'status', 'live', 'approved');
select is(pg_temp.save('host', jsonb_build_object('event_id', pg_temp.t('draft'),
    'title', 'Something else'), false) #>> '{change,title}', 'Something else',
  'an approved event can be edited');
select isnt((select title from public.events where id = pg_temp.t('draft')::uuid),
  'Something else', 'but what members see doesn''t change');
select pg_temp.denied('rival', format(
  $$ insert into storage.objects (bucket_id, name) values ('event-assets', '%s/y.jpg') $$,
  pg_temp.t('draft')), 'another host can''t add a picture to it');
select is(pg_temp.save('host', jsonb_build_object('event_id', pg_temp.t('draft'),
    'title', (select title from public.events where id = pg_temp.t('draft')::uuid)), false)
  -> 'change', 'null'::jsonb, 'putting it back drops the change');

---------------------------------------------------------------------------
-- What members see
---------------------------------------------------------------------------
select pg_temp.member('asha', '+919800001501', 'woman');
select pg_temp.member('bela', '+919800001502', 'woman');
select pg_temp.member('cara', '+919800001503', 'woman');
select pg_temp.member('ravi', '+919800001504', 'man');
select pg_temp.member('sam', '+919800001505', 'man');
select pg_temp.member('omar', '+919800001506', 'man');
select pg_temp.member('noor', '+919800001507', 'nonbinary');
select pg_temp.member('pune', '+919800001508', 'woman');
select pg_temp.member('tester', '+910000001509', 'woman');
update public.profiles set city_code = 'pnq', area_id = null where id = pg_temp.t('pune');

select pg_temp.keep('listed', pg_temp.call('asha', 'select public.list_events()')::text);
select is(current_setting('t.listed')::jsonb #>> '{upcoming,0,host}', 'Run Club',
  'the approved event is listed');
select ok((current_setting('t.listed')::jsonb #> '{upcoming,0}')
  ?& array['event_id', 'title', 'description', 'image_url', 'host', 'venue', 'starts_at',
    'ends_at', 'age_min', 'age_max', 'price_paise', 'capacity', 'going', 'spots_left',
    'my_rsvp', 'picks'], 'with every key of the card');
select is(current_setting('t.listed')::jsonb #>> '{upcoming,0,venue,name}', 'Lakeside Cafe',
  'and the café');
select is(pg_temp.call('pune', 'select public.list_events()') -> 'upcoming', '[]'::jsonb,
  'not to another city');
select is(pg_temp.call('tester', 'select public.list_events()') -> 'upcoming', '[]'::jsonb,
  'nor to the other world');
select pg_temp.refused('pune', format('select public.get_event(%L)', pg_temp.t('draft')),
  'not_found', 'and not by its id');
select pg_temp.refused('tester', format('select public.rsvp_event(%L, true)', pg_temp.t('draft')),
  'not_found', 'nor a ticket');

select pg_temp.denied('asha', 'select review_note from public.events',
  'members can''t read the reviewer''s note');
select pg_temp.denied('asha', 'select vetting from public.partners',
  'or the vetting record');
select pg_temp.denied('asha', $$ select public.event_json(gen_random_uuid(), null) $$,
  'or the machinery');
select pg_temp.denied('asha', $$ select public.cancel_event(gen_random_uuid(), 'x') $$,
  'or cancel an event');
select pg_temp.denied('asha', 'select public.event_clock()', 'or run the clock');
select pg_temp.denied('asha', $$ select public.promote_waitlist(gen_random_uuid()) $$,
  'or jump the queue');

---------------------------------------------------------------------------
-- Tickets
---------------------------------------------------------------------------
select pg_temp.event('mixer', 'partner', 4, '5 days', 0.5);
select is(pg_temp.rsvp('ravi', 'mixer') #>> '{my_rsvp,status}', 'going', 'the first man');
select matches(pg_temp.ticket('ravi', 'mixer'), '^[2-9A-HJ-NP-Z]{6}$', 'has a short ticket code');
select is(pg_temp.rsvp('ravi', 'mixer') #>> '{my_rsvp,ticket_code}',
  pg_temp.ticket('ravi', 'mixer'), 'asking again changes nothing');
select is(pg_temp.rsvp('sam', 'mixer') #>> '{my_rsvp,status}', 'going', 'the second man');
select is(pg_temp.rsvp('omar', 'mixer') #>> '{my_rsvp,status}', 'waitlisted',
  'the third man waits: half the places are for women');
select is(pg_temp.rsvp('omar', 'mixer') #> '{my_rsvp,ticket_code}', 'null'::jsonb,
  'with no ticket yet');
select is(pg_temp.rsvp('noor', 'mixer') #>> '{my_rsvp,status}', 'going',
  'someone nonbinary only needs a free place');
select is(pg_temp.rsvp('asha', 'mixer') #>> '{my_rsvp,status}', 'going', 'the first woman');
select is(pg_temp.rsvp('bela', 'mixer') #>> '{my_rsvp,status}', 'waitlisted',
  'the event is full');
select is(pg_temp.call('cara', format('select public.get_event(%L)', pg_temp.t('mixer')))
  ->> 'spots_left', '0', 'no places left');

select pg_temp.rsvp('noor', 'mixer', false);
select is(pg_temp.status('bela', 'mixer'), 'going',
  'the freed place goes to the first who fits, not the man ahead of her');
select is(pg_temp.status('omar', 'mixer'), 'waitlisted', 'he still waits');
select is(pg_temp.sent('bela', 'event_spot'), 1, 'she is told');
select pg_temp.rsvp('sam', 'mixer', false);
select is(pg_temp.status('omar', 'mixer'), 'going', 'a man leaves, the waiting man is in');

select pg_temp.rsvp('sam', 'mixer');
select pg_temp.rsvp('cara', 'mixer');
select pg_temp.rsvp('asha', 'mixer', false);
select is(pg_temp.status('cara', 'mixer'), 'going', 'a woman''s place goes to a woman');
select is(pg_temp.status('sam', 'mixer'), 'waitlisted', 'and not to a man');
select pg_temp.rsvp('bela', 'mixer', false);
select is(pg_temp.status('sam', 'mixer'), 'waitlisted',
  'a free place is still held for a woman');
select pg_temp.move('mixer', '23 hours');
select is(public.event_clock() ->> 'promoted', '1', 'a day before, the split is dropped');
select is(pg_temp.status('sam', 'mixer'), 'going', 'and he is in');
select is(pg_temp.rsvp('asha', 'mixer') #>> '{my_rsvp,status}', 'waitlisted',
  'capacity still holds');

select pg_temp.event('adults', 'partner');
update public.events set age_min = 35, age_max = 45 where id = pg_temp.t('adults');
select pg_temp.refused('asha', format('select public.rsvp_event(%L, true)', pg_temp.t('adults')),
  'age_out_of_range', 'another age group');
select pg_temp.event('open', 'partner');
update public.profiles set suspended_at = now() where id = pg_temp.t('omar');
select pg_temp.refused('omar', format('select public.rsvp_event(%L, true)', pg_temp.t('open')),
  'not_eligible', 'not while on hold');
update public.profiles set suspended_at = null where id = pg_temp.t('omar');
update public.profiles set paused_at = now() where id = pg_temp.t('omar');
select pg_temp.refused('omar', format('select public.rsvp_event(%L, true)', pg_temp.t('open')),
  'not_eligible', 'nor while paused');
update public.profiles set paused_at = null where id = pg_temp.t('omar');
select pg_temp.move('open', '-10 minutes');
select pg_temp.refused('omar', format('select public.rsvp_event(%L, true)', pg_temp.t('open')),
  'too_late', 'not once it has started');

select is(pg_temp.value('omar', 'select count(*) from public.event_rsvps'), '1',
  'a member reads only their own ticket');
select pg_temp.denied('omar', format(
  $$ update public.event_rsvps set status = 'going', checked_in_at = now()
     where event_id = %L $$, pg_temp.t('mixer')), 'and can''t change it');
select pg_temp.denied('omar', format(
  $$ insert into public.event_rsvps (event_id, user_id) values (%L, %L) $$,
  pg_temp.t('adults'), pg_temp.t('omar')), 'or make one');

---------------------------------------------------------------------------
-- Reminders
---------------------------------------------------------------------------
update public.event_rsvps set created_at = now() - interval '3 days'
where event_id = pg_temp.t('mixer') and user_id in (pg_temp.t('ravi'), pg_temp.t('sam'));
select is((public.event_clock() ->> 'reminded')::int, 2,
  'those who booked earlier are reminded the day before');
select is((public.event_clock() ->> 'reminded')::int, 0, 'once');
select is((select route from public.notifications
  where user_id = pg_temp.t('ravi') and kind = 'event_reminder'),
  '/events/' || pg_temp.t('mixer'), 'opening the event');

---------------------------------------------------------------------------
-- The door
---------------------------------------------------------------------------
select pg_temp.event('night', 'partner', 20, '3 days');
select pg_temp.event('second', 'partner', 20, '3 days 1 hour');
select pg_temp.event('theirs', 'other', 20, '3 days');
select pg_temp.rsvp(who, 'night') from unnest(array['asha', 'bela', 'cara', 'ravi', 'sam',
  'omar', 'noor']) as who;
select pg_temp.rsvp('asha', 'second');
select pg_temp.rsvp('asha', 'theirs');
update public.private_details set legal_name = 'Asha Kumari Rao'
where user_id = pg_temp.t('asha');
update public.private_details set legal_name = 'Ravi' where user_id = pg_temp.t('ravi');

select pg_temp.refused('host', format('select public.partner_check_in(%L, %L)',
  pg_temp.t('night'), pg_temp.ticket('asha', 'night')), 'not_open', 'not days early');
select pg_temp.move('night', '1 hour');
select pg_temp.move('second', '1 hour');
select pg_temp.move('theirs', '1 hour');
select is(pg_temp.door('host', 'night', pg_temp.ticket('asha', 'night')) - 'checked_in_at',
  '{"first_name": "Asha", "initial": "R", "already": false}'::jsonb,
  'in two hours before: a first name and one initial');
select is(pg_temp.door('host', 'night', pg_temp.ticket('asha', 'night')) ->> 'already', 'true',
  'the second scan says already');
select is(pg_temp.door('host', 'night', pg_temp.ticket('ravi', 'night')) -> 'initial',
  'null'::jsonb, 'no surname, no initial');
select pg_temp.refused('host', format('select public.partner_check_in(%L, %L)',
  pg_temp.t('night'), 'nonsense'), 'ticket_invalid', 'a made-up code');
select pg_temp.refused('host', format('select public.partner_check_in(%L, %L)',
  pg_temp.t('night'), pg_temp.ticket('asha', 'second')), 'wrong_event',
  'a ticket for the host''s other event');
select pg_temp.refused('host', format('select public.partner_check_in(%L, %L)',
  pg_temp.t('night'), pg_temp.ticket('asha', 'theirs')), 'ticket_invalid',
  'another host''s ticket is just invalid');
select pg_temp.refused('rival', format('select public.partner_check_in(%L, %L)',
  pg_temp.t('night'), pg_temp.ticket('bela', 'night')), 'not_found',
  'a host can''t work another''s door');
update public.profiles set suspended_at = now() where id = pg_temp.t('omar');
select pg_temp.refused('host', format('select public.partner_check_in(%L, %L)',
  pg_temp.t('night'), pg_temp.ticket('omar', 'night')), 'ticket_invalid',
  'someone on hold is turned away');
update public.profiles set suspended_at = null where id = pg_temp.t('omar');
select pg_temp.door('host', 'night', pg_temp.ticket(who, 'night'))
from unnest(array['bela', 'cara', 'sam', 'noor']) as who;

---------------------------------------------------------------------------
-- What a host may learn
---------------------------------------------------------------------------
select pg_temp.keep('guests', pg_temp.call('host',
  format('select public.partner_guest_list(%L)', pg_temp.t('night')))::text);
select is(jsonb_array_length(current_setting('t.guests')::jsonb), 7, 'the guest list');
select is((select array_agg(distinct k order by k)
  from jsonb_array_elements(current_setting('t.guests')::jsonb) g,
       jsonb_object_keys(g) k),
  array['checked_in_at', 'first_name', 'guest_ref', 'initial', 'status', 'verified'],
  'nothing more than these');
select ok(position(pg_temp.t('asha')::text in current_setting('t.guests')) = 0
  and position(pg_temp.ticket('asha', 'night') in current_setting('t.guests')) = 0
  and position('Kumari' in current_setting('t.guests')) = 0,
  'no account id, no ticket, no surname');
select pg_temp.refused('rival', format('select public.partner_guest_list(%L)',
  pg_temp.t('night')), 'not_found', 'not another host''s list');
select pg_temp.refused('rival', format('select public.partner_event_save(%L::jsonb, false)',
  jsonb_build_object('event_id', pg_temp.t('night'))), 'not_editable',
  'nor its form');
select pg_temp.refused('rival', format($$ select public.partner_event_cancel(%L, 'Because') $$,
  pg_temp.t('night')), 'not_editable', 'nor cancel it');
select is(pg_temp.value('rival', 'select string_agg(title, '','') from public.events'),
  'Theirs', 'the table shows a host only their own');
select is(pg_temp.value('rival', 'select count(*) from public.event_rsvps'), '0',
  'and no tickets');
select is(pg_temp.value('rival', 'select count(*) from public.event_picks'), '0', 'or picks');
select is(pg_temp.value('rival', 'select string_agg(name, '','') from public.partners'),
  'Mixers', 'or another partner');
select ok(not (pg_temp.call('rival', 'select public.partner_events_list()')::text
  like '%Sunday run%'), 'or their events by call');

select pg_temp.keep('mine', (select x::text from jsonb_array_elements(
  pg_temp.call('host', 'select public.partner_events_list()')) x
  where x ->> 'title' = 'Night'));
select is(current_setting('t.mine')::jsonb -> 'counts',
  '{"going": 7, "waitlisted": 0, "checked_in": 6, "women": 3, "men": 3, "nonbinary": 1}'
  ::jsonb, 'counts, with the split from five guests');
select is(current_setting('t.mine')::jsonb -> 'picks', 'null'::jsonb,
  'nothing about picks while they can change');
select is((select x -> 'counts' -> 'women' from jsonb_array_elements(
    pg_temp.call('host', 'select public.partner_events_list()')) x
  where x ->> 'title' = 'Second'), 'null'::jsonb, 'below five guests there is no split');

---------------------------------------------------------------------------
-- Picks, and who may see whom
---------------------------------------------------------------------------
select pg_temp.photo(pg_temp.t(who))
from unnest(array['asha', 'bela', 'cara', 'ravi', 'sam', 'omar']) as who;
update public.profiles set private_photos = true where id = pg_temp.t('cara');

select pg_temp.refused('ravi', format('select public.get_event_people(%L)', pg_temp.t('night')),
  'picks_closed', 'not before the event ends');
select is(pg_temp.value('ravi', format('select public.can_see_profile(%L)', pg_temp.t('asha'))),
  'false', 'and nobody is visible yet');
select pg_temp.move('night', '-4 hours');

select is((public.event_clock() ->> 'opened')::int, 6, 'everyone who came is told');
select is((public.event_clock() ->> 'opened')::int, 0, 'once');
select is((select route from public.notifications
  where user_id = pg_temp.t('ravi') and kind = 'picks_open'),
  '/events/' || pg_temp.t('night') || '/picks', 'opening the picks');

select pg_temp.keep('people', pg_temp.call('ravi',
  format('select public.get_event_people(%L)', pg_temp.t('night')))::text);
select is((select string_agg(x #>> '{person,first_name}', ',' order by 1)
  from jsonb_array_elements(current_setting('t.people')::jsonb) x),
  'Asha,Bela,Cara,Noor,Sam', 'everyone who checked in, not Omar who didn''t');
select is((select x #>> '{person,photo,locked}'
  from jsonb_array_elements(current_setting('t.people')::jsonb) x
  where x #>> '{person,first_name}' = 'Asha'), 'false', 'their pictures show');
select is((select x #> '{person,photo}'
  from jsonb_array_elements(current_setting('t.people')::jsonb) x
  where x #>> '{person,first_name}' = 'Cara') -> 'locked', 'true'::jsonb,
  'private photos stay locked');
select is(pg_temp.value('ravi', format(
  $$ select count(*) from storage.objects where bucket_id = 'photos' and name like '%s/%%' $$,
  pg_temp.t('asha'))), '1', 'the picture itself can be fetched');
select is(pg_temp.value('ravi', format(
  $$ select count(*) from storage.objects where bucket_id = 'photos' and name like '%s/%%' $$,
  pg_temp.t('cara'))), '0', 'a private one can''t');
select is(pg_temp.value('asha', format(
  $$ select count(*) from storage.objects where bucket_id = 'photos' and name like '%s/%%' $$,
  pg_temp.t('ravi'))), '1', 'and she can see his');
select is(pg_temp.value('omar', format(
  $$ select count(*) from storage.objects where bucket_id = 'photos' and name like '%s/%%' $$,
  pg_temp.t('asha'))), '0', 'someone who didn''t come sees nothing');
select lives_ok(format($$ select pg_temp.call('ravi', 'select public.get_profile(''%s'')') $$,
  pg_temp.t('asha')), 'a profile can be opened');
update public.profiles set suspended_at = now() where id = pg_temp.t('ravi');
select pg_temp.refused('ravi', format('select public.get_event_people(%L)', pg_temp.t('night')),
  'suspended', 'not while on hold');
update public.profiles set suspended_at = null where id = pg_temp.t('ravi');
select pg_temp.refused('omar', format('select public.get_event_people(%L)', pg_temp.t('night')),
  'not_attended', 'only for those who checked in');
select pg_temp.refused('omar', format(
  'select public.submit_event_picks(%L, array[%L]::uuid[])', pg_temp.t('night'),
  pg_temp.t('asha')), 'not_attended', 'and only they pick');

select pg_temp.refused('ravi', format(
  'select public.submit_event_picks(%L, array[%L]::uuid[])', pg_temp.t('night'),
  pg_temp.t('omar')), 'invalid_pick', 'not someone who didn''t come');
select pg_temp.refused('ravi', format(
  'select public.submit_event_picks(%L, array[%L]::uuid[])', pg_temp.t('night'),
  pg_temp.t('ravi')), 'invalid_pick', 'not oneself');
select is(pg_temp.call('ravi', format(
    'select public.submit_event_picks(%L, array[%L, %L, %L]::uuid[])', pg_temp.t('night'),
    pg_temp.t('asha'), pg_temp.t('bela'), pg_temp.t('asha'))) ->> 'saved', '2', 'two picks');
select is(pg_temp.call('ravi', format(
    'select public.submit_event_picks(%L, array[%L]::uuid[])', pg_temp.t('night'),
    pg_temp.t('asha'))) ->> 'saved', '1', 'a new list replaces the old');
select is((select x ->> 'picked' from jsonb_array_elements(pg_temp.call('ravi',
    format('select public.get_event_people(%L)', pg_temp.t('night')))) x
  where x #>> '{person,first_name}' = 'Asha'), 'true', 'marked in the list');
select is((pg_temp.call('ravi', format('select public.get_event(%L)', pg_temp.t('night')))
  -> 'picks') - 'closes_at', '{"open": true, "submitted": 1}'::jsonb, 'and on the event');
select pg_temp.call('asha', format(
  'select public.submit_event_picks(%L, array[%L]::uuid[])', pg_temp.t('night'),
  pg_temp.t('ravi')));
select is(pg_temp.value('asha', 'select count(*) from public.event_picks'), '1',
  'nobody reads who picked them');
select pg_temp.denied('asha', format(
  $$ insert into public.event_picks values (%L, %L, %L) $$,
  pg_temp.t('night'), pg_temp.t('asha'), pg_temp.t('sam')), 'or writes picks directly');

insert into public.blocks (blocker_id, blocked_id)
values (pg_temp.t('bela'), pg_temp.t('ravi'));
select is((select count(*)::int from jsonb_array_elements(pg_temp.call('ravi',
    format('select public.get_event_people(%L)', pg_temp.t('night')))) x
  where x #>> '{person,first_name}' = 'Bela'), 0, 'a block hides them from each other');
select pg_temp.refused('ravi', format(
  'select public.submit_event_picks(%L, array[%L]::uuid[])', pg_temp.t('night'),
  pg_temp.t('bela')), 'invalid_pick', 'and can''t be picked');
update public.profiles set suspended_at = now() where id = pg_temp.t('sam');
select is((select count(*)::int from jsonb_array_elements(pg_temp.call('ravi',
    format('select public.get_event_people(%L)', pg_temp.t('night')))) x
  where x #>> '{person,first_name}' = 'Sam'), 0, 'someone on hold is hidden');
update public.profiles set suspended_at = null where id = pg_temp.t('sam');

-- Picks close 48 hours after the end.
select pg_temp.move('night', '-52 hours');
select pg_temp.refused('ravi', format('select public.get_event_people(%L)', pg_temp.t('night')),
  'picks_closed', 'closed');
select pg_temp.refused('ravi', format(
  'select public.submit_event_picks(%L, array[%L]::uuid[])', pg_temp.t('night'),
  pg_temp.t('asha')), 'picks_closed', 'no more changes');
select is(pg_temp.value('ravi', format('select public.can_see_profile(%L)', pg_temp.t('cara'))),
  'false', 'and they are strangers again');
select is(pg_temp.call('ravi', 'select public.list_events()') #>> '{past,0,title}', 'Night',
  'it is among their past events');
select is((select x -> 'picks' from jsonb_array_elements(
    pg_temp.call('host', 'select public.partner_events_list()')) x
  where x ->> 'title' = 'Night'), '{"made": 2, "mutual": 1}'::jsonb,
  'the host learns how many, not who');

-- Matching is started for it, a week's grace for a machine that was off.
select vault.create_secret('http://unit.test', 'project_url');
select vault.create_secret('unit-test-cron-secret', 'cron_secret');
select pg_temp.move('night', '-6 days');
update public.partners set is_active = false where id = pg_temp.t('partner');
select public.start_event_runs();
select is((select count(*)::int from net.http_request_queue
  where convert_from(body, 'utf8')::jsonb ->> 'event_id' = pg_temp.t('night')::text), 0,
  'not for a host switched off');
update public.partners set is_active = true where id = pg_temp.t('partner');
select public.start_event_runs();
select is((select convert_from(body, 'utf8')::jsonb ->> 'kind' from net.http_request_queue
  where convert_from(body, 'utf8')::jsonb ->> 'event_id' = pg_temp.t('night')::text), 'event',
  'asked for, five days late');

---------------------------------------------------------------------------
-- A safety report from an event hides what the host has coming
---------------------------------------------------------------------------
select pg_temp.member('dev', '+919800001510', 'man');
select pg_temp.event('later', 'partner', 20, '8 days');
select pg_temp.rsvp('cara', 'later');
select pg_temp.keep('report', pg_temp.call('asha', format(
  $$ select public.report_user(%L, 'event', %L, 'harassment') $$,
  pg_temp.t('sam'), pg_temp.t('night'))) ->> 'report_id');
select is((select count(*)::int from jsonb_array_elements(
    pg_temp.call('dev', 'select public.list_events()') -> 'upcoming') x
  where x ->> 'host' = 'Run Club'), 0, 'hidden from those without a ticket');
select pg_temp.refused('dev', format('select public.rsvp_event(%L, true)', pg_temp.t('later')),
  'not_found', 'no new names');
select is(pg_temp.value('dev', format('select count(*) from public.events where id = %L',
  pg_temp.t('later'))), '0', 'nor through the table');
select is(pg_temp.call('cara', format('select public.get_event(%L)', pg_temp.t('later')))
  #>> '{my_rsvp,status}', 'going', 'ticket holders still see theirs');
select is((select count(*)::int from public.ops_alerts
  where kind = 'partner_held' and resolved_at is null), 1, 'staff are told');
select is((select x ->> 'held' from jsonb_array_elements(
    pg_temp.call('owner', 'select public.admin_partners()')) x where x ->> 'name' = 'Run Club'),
  'true', 'and see it on the partner');
update public.reports set status = 'dismissed', resolved_at = now()
where id = pg_temp.t('report');
select is((select count(*)::int from jsonb_array_elements(
    pg_temp.call('dev', 'select public.list_events()') -> 'upcoming') x
  where x ->> 'title' = 'Later'), 1, 'reviewed, it is back');
select public.event_clock();
select is((select count(*)::int from public.ops_alerts
  where kind = 'partner_held' and resolved_at is null), 0, 'and the alert closes');

---------------------------------------------------------------------------
-- Cancelling
---------------------------------------------------------------------------
select pg_temp.refused('host', format($$ select public.partner_event_cancel(%L, ' ') $$,
  pg_temp.t('later')), 'invalid_event', 'a reason, please');
select pg_temp.run('host', format($$ select public.partner_event_cancel(%L, 'Rain forecast') $$,
  pg_temp.t('later')));
select is(pg_temp.status('cara', 'later'), 'cancelled', 'tickets are cancelled');
select is(pg_temp.sent('cara', 'event_cancelled'), 1, 'and she is told');
select is(pg_temp.call('cara', format('select public.get_event(%L)', pg_temp.t('later')))
  - array['event_id', 'title', 'description', 'image_url', 'host', 'venue', 'starts_at',
    'ends_at', 'age_min', 'age_max', 'price_paise', 'capacity', 'going', 'picks'],
  '{"cancelled": true, "spots_left": 0,
    "my_rsvp": {"status": "cancelled", "ticket_code": null, "checked_in": false}}'::jsonb,
  'the event says so');
select is((select count(*)::int from jsonb_array_elements(
    pg_temp.call('cara', 'select public.list_events()') -> 'upcoming') x
  where x ->> 'title' = 'Later'), 0, 'off the list');
select pg_temp.refused('cara', format('select public.rsvp_event(%L, true)', pg_temp.t('later')),
  'not_found', 'no tickets for a cancelled event');
select pg_temp.refused('host', format($$ select public.partner_event_cancel(%L, 'Again') $$,
  pg_temp.t('later')), 'not_editable', 'once');

---------------------------------------------------------------------------
-- Codes and money
---------------------------------------------------------------------------
update public.app_config set value = '"https://mila.test/"' where key = 'site_url';
select is(pg_temp.call('host', $$ select public.partner_code_create('run-club') $$)
  - 'event_id',
  '{"code": "RUNCLUB", "uses": 0, "max_uses": null, "is_active": true,
    "url": "https://mila.test/p/RUNCLUB"}'::jsonb, 'a code of their choosing');
select is(pg_temp.call('host', format(
    'select public.partner_code_create(null, %L, 5)', pg_temp.t('second'))) ->> 'url'
  like 'https://mila.test/e/%', true, 'or a made-up one for an event');
select pg_temp.refused('rival', $$ select public.partner_code_create('RUNCLUB') $$,
  'code_taken', 'codes are one of a kind');
select pg_temp.refused('rival', $$ select public.partner_code_create('no') $$,
  'invalid_code', 'too short');
select pg_temp.refused('rival', format('select public.partner_code_create(null, %L)',
  pg_temp.t('night')), 'invalid_event', 'not for another host''s event');
select is(jsonb_array_length(pg_temp.call('rival', 'select public.partner_codes_list()')), 0,
  'nor their codes');

insert into public.partner_members (user_id, partner_id, code, share_until)
values (pg_temp.t('ravi'), pg_temp.t('partner'), 'RUNCLUB', now() + interval '6 months');
insert into public.payments (id, user_id, purpose, amount_paise, status, idempotency_key)
values ('00000000-0000-0000-0000-00000000e001', pg_temp.t('ravi'), 'date_pass', 39900,
  'captured', 'events-test');
insert into public.partner_ledger (partner_id, payment_id, amount_paise, created_at)
values (pg_temp.t('partner'), '00000000-0000-0000-0000-00000000e001', 9975, now()),
       (pg_temp.t('partner'), null, -975, now()),
       (pg_temp.t('partner'), null, 500, now() - interval '70 days');
select pg_temp.keep('board',
  pg_temp.call('host', 'select public.partner_dashboard()')::text);
select is(current_setting('t.board')::jsonb -> 'month',
  '{"members_brought": 1, "verified": 0, "passes": 1, "share_paise": 9000}'::jsonb,
  'this month');
select is(current_setting('t.board')::jsonb #>> '{all_time,share_paise}', '9500', 'ever');
select is(current_setting('t.board')::jsonb #>> '{referral,url}',
  'https://mila.test/p/RUNCLUB', 'the link to share');
select ok(jsonb_array_length(current_setting('t.board')::jsonb -> 'upcoming') > 0
  and position(pg_temp.t('ravi')::text in current_setting('t.board')) = 0,
  'what is coming up, and nobody''s id');
select pg_temp.keep('ledger',
  pg_temp.call('host', 'select public.partner_ledger_list()')::text);
select is((select sum((l ->> 'amount_paise')::int)::int
  from jsonb_array_elements(current_setting('t.ledger')::jsonb -> 'lines') l), 9000,
  'the month''s lines');
select is((select sum((m ->> 'total_paise')::int)::int
  from jsonb_array_elements(current_setting('t.ledger')::jsonb -> 'months') m),
  (select sum(amount_paise)::int from public.partner_ledger
   where partner_id = pg_temp.t('partner')), 'the months add up to the ledger');
select is(pg_temp.call('rival', 'select public.partner_ledger_list()'),
  '{"months": [], "lines": []}'::jsonb, 'another host sees none of it');

---------------------------------------------------------------------------
-- Staff take access and hosts away
---------------------------------------------------------------------------
select is(pg_temp.call('owner', format('select public.admin_partner_users(%L)',
  pg_temp.t('other'))) #>> '{0,email}', 'rival@events.test', 'who can sign in for a host');
select pg_temp.refused('reviewer', format('select public.admin_partner_user_remove(%L)',
  pg_temp.t('rival')), 'not_allowed', 'only an owner removes them');
select pg_temp.run('owner', format('select public.admin_partner_user_remove(%L)',
  pg_temp.t('rival')));
select pg_temp.refused('rival', 'select public.partner_dashboard()', 'not_allowed',
  'gone at once');
select pg_temp.refused('owner', format('select public.admin_partner_user_remove(%L)',
  pg_temp.t('rival')), 'invalid_partner', 'and only once');

select pg_temp.event('last', 'partner', 20, '9 days');
select pg_temp.rsvp('dev', 'last');
select pg_temp.call('owner', format(
  $$ select public.admin_partner_save('{"id": "%s", "is_active": false}') $$,
  pg_temp.t('partner')));
select is(pg_temp.status('dev', 'last'), 'cancelled',
  'switching a host off cancels what they had coming');
select is(pg_temp.sent('dev', 'event_cancelled'), 1, 'and tells the guests');
select pg_temp.refused('host', 'select public.partner_events_list()', 'not_allowed',
  'the host is out');

select * from finish();
rollback;
