-- Row-level security and column grants, exercised as real client roles.
begin;
select plan(49);

select set_config('t.asha', tests.create_member('+919000000001', 'active', 'woman')::text, true);
select set_config('t.ravi', tests.create_member('+919000000002', 'active', 'man')::text, true);
select set_config('t.zed', tests.create_member('+919000000003', 'active', 'man')::text, true);

insert into public.photos (user_id, id, storage_path, position, moderation)
select u::uuid, pid, u || '/checked/' || pid || '.jpg', pos, m::public.moderation_status
from (values
  (current_setting('t.ravi'), gen_random_uuid(), 0, 'approved'),
  (current_setting('t.ravi'), gen_random_uuid(), 1, 'pending')
) as v(u, pid, pos, m);
insert into public.profile_prompts (user_id, prompt_id, answer, position, moderation)
values (current_setting('t.ravi')::uuid, 'sunday_looks_like', 'Filter coffee and a long run', 0,
        'approved');

---------------------------------------------------------------------------
-- Strangers see nothing.
---------------------------------------------------------------------------
select tests.authenticate(current_setting('t.asha')::uuid);
select is((select count(*)::int from public.profiles), 1, 'a member reads only their own profile');
select is((select count(*)::int from public.private_details), 1,
  'a member reads only their own private details');
select is((select count(*)::int from public.public_profiles
           where id = current_setting('t.ravi')::uuid), 0,
  'no public profile without an introduction');
select is((select count(*)::int from public.photos), 0, 'no photos without an introduction');

---------------------------------------------------------------------------
-- Protected columns.
---------------------------------------------------------------------------
select lives_ok($$ update public.profiles set job_title = 'Designer' $$,
  'a member can edit their job title');
select throws_ok($$ update public.profiles set onboarding_state = 'active' $$, '42501', null,
  'a member cannot move their own onboarding state');
select throws_ok($$ update public.profiles set birth_date = '1990-01-01' $$, '42501', null,
  'a member cannot change their birth date');
select throws_ok($$ update public.profiles set reliability = 1 $$, '42501', null,
  'a member cannot reset reliability');
select throws_ok($$ update public.profiles set invites_left = 99 $$, '42501', null,
  'a member cannot mint invites');
select throws_ok($$ update public.profiles set gender = 'man' $$, '42501', 'protected_field',
  'gender cannot be changed once set');
select throws_ok($$ update public.profiles set city_code = 'pnq' $$, '42501', 'protected_field',
  'city cannot be changed once set');
select throws_ok(
  $$ update public.profiles set area_id =
       (select id from public.areas where city_code = 'pnq' limit 1) $$,
  'P0001', 'area_not_in_city', 'the area must be in the member''s city');
select throws_ok($$ select doc_fingerprint from public.private_details $$, '42501', null,
  'the document fingerprint is never readable');
select throws_ok(
  $$ insert into public.photos (user_id, storage_path, position, moderation)
     values (auth.uid(), auth.uid() || '/x.jpg', 0, 'approved') $$,
  '42501', null, 'a member cannot insert a pre-approved photo');
select throws_ok($$ update public.photos set moderation = 'approved' $$, '42501', null,
  'a member cannot approve their own photo');
select throws_ok(
  $$ insert into public.profile_prompts (user_id, prompt_id, answer, position, moderation)
     values (auth.uid(), 'known_for', 'being very punctual', 1, 'approved') $$,
  '42501', null, 'a member cannot insert a pre-approved prompt');
select throws_ok($$ insert into public.staff_roles (user_id, role) values (auth.uid(), 'owner') $$,
  '42501', null, 'a member cannot make themselves staff');
select throws_ok($$ update public.app_config set value = '0' $$, '42501', null,
  'a member cannot change config');
select is((select count(*)::int from public.app_config where key = 'weights'), 0,
  'matching weights are not visible to members');
select is((select count(*)::int from public.app_config where key = 'date_pass_price_paise'), 1,
  'public config is visible to members');

---------------------------------------------------------------------------
-- A proposed pair is invisible; a sent one opens the other profile.
---------------------------------------------------------------------------
select tests.as_postgres();
select set_config('t.intro',
  tests.create_intro(current_setting('t.asha')::uuid, current_setting('t.ravi')::uuid,
                     'proposed')::text, true);
select tests.authenticate(current_setting('t.asha')::uuid);
select is((select count(*)::int from public.introductions), 0, 'proposed pairs are hidden');
select is((select count(*)::int from public.public_profiles
           where id = current_setting('t.ravi')::uuid), 0,
  'a proposed pair does not open the profile');

select tests.as_postgres();
update public.introductions set status = 'sent', sent_at = now(),
  expires_at = now() + interval '48 hours' where id = current_setting('t.intro')::uuid;
select tests.authenticate(current_setting('t.asha')::uuid);
select is((select count(*)::int from public.introductions), 1, 'a sent introduction is visible');
select throws_ok($$ select note_for_b from public.introductions $$, '42501', null,
  'the other person''s note is not readable');
select throws_ok($$ select final_score from public.introductions $$, '42501', null,
  'scores are not readable');
select throws_ok($$ update public.introductions set status = 'mutual' $$, '42501', null,
  'a member cannot force a mutual match');
select is((select count(*)::int from public.public_profiles
           where id = current_setting('t.ravi')::uuid), 1,
  'a sent introduction opens the public profile');
select is((select count(*)::int from public.photos), 1, 'only approved photos of the other show');
select is((select count(*)::int from public.profile_prompts), 1,
  'approved prompts of the other show');

-- Private photos stay hidden until their owner says yes to the viewer.
select tests.as_postgres();
update public.profiles set private_photos = true where id = current_setting('t.ravi')::uuid;
select tests.authenticate(current_setting('t.asha')::uuid);
select is((select count(*)::int from public.photos), 0, 'private photos are hidden before a yes');
select tests.as_postgres();
insert into public.intro_responses (intro_id, user_id, kind)
values (current_setting('t.intro')::uuid, current_setting('t.ravi')::uuid, 'yes');
select tests.authenticate(current_setting('t.asha')::uuid);
select is((select count(*)::int from public.photos), 1, 'private photos open after their yes');
select is((select count(*)::int from public.intro_responses), 0,
  'the other person''s response is not directly readable');

-- The city can hide all photos until mutual.
select tests.as_postgres();
update public.feature_flags set enabled = true where key = 'photos_hidden_until_mutual';
select tests.authenticate(current_setting('t.asha')::uuid);
select is((select count(*)::int from public.photos), 0,
  'the hidden-until-mutual flag hides photos');
select tests.as_postgres();
update public.feature_flags set enabled = false where key = 'photos_hidden_until_mutual';

-- A block closes everything, both ways.
insert into public.blocks (blocker_id, blocked_id)
values (current_setting('t.ravi')::uuid, current_setting('t.asha')::uuid);
select tests.authenticate(current_setting('t.asha')::uuid);
select is((select count(*)::int from public.public_profiles
           where id = current_setting('t.ravi')::uuid), 0, 'a block hides the profile');
select is((select count(*)::int from public.photos), 0, 'a block hides the photos');
select is((select count(*)::int from public.blocks), 0, 'the blocked person cannot see the block');
select tests.as_postgres();
delete from public.blocks;

---------------------------------------------------------------------------
-- Dates, chat and share links.
---------------------------------------------------------------------------
update public.introductions set status = 'mutual' where id = current_setting('t.intro')::uuid;
select set_config('t.date',
  tests.create_date(current_setting('t.intro')::uuid)::text, true);
with c as (
  insert into public.conversations (date_id, a_id, b_id)
  select current_setting('t.date')::uuid, least(a, b), greatest(a, b)
  from (select current_setting('t.asha')::uuid a, current_setting('t.ravi')::uuid b) s
  -- A booked date already has one.
  on conflict (date_id) do update set date_id = excluded.date_id
  returning id)
select set_config('t.conv', id::text, true) from c;
insert into public.messages (id, conversation_id, sender_id, body, held) values
  (gen_random_uuid(), current_setting('t.conv')::uuid, current_setting('t.ravi')::uuid,
   'See you there', false),
  (gen_random_uuid(), current_setting('t.conv')::uuid, current_setting('t.ravi')::uuid,
   'held for review', true);
insert into public.share_links (date_id, user_id, expires_at)
values (current_setting('t.date')::uuid, current_setting('t.asha')::uuid, now() + interval '1 day');

select tests.authenticate(current_setting('t.asha')::uuid);
select is((select count(*)::int from public.messages), 1, 'the recipient does not see held messages');
select is((select count(*)::int from public.share_links), 1, 'the owner sees their share link');
select matches((select token from public.share_links), '^[A-Za-z0-9_-]{24}$',
  'share tokens are URL-safe');
select tests.authenticate(current_setting('t.ravi')::uuid);
select is((select count(*)::int from public.messages), 2, 'the sender still sees a held message');
select is((select count(*)::int from public.share_links), 0,
  'the other person on the date cannot read the share link');
select throws_ok($$ select cancel_reason from public.dates $$, '42501', null,
  'cancel reasons are private');
select tests.authenticate(current_setting('t.zed')::uuid);
select is((select count(*)::int from public.dates)
          + (select count(*)::int from public.conversations)
          + (select count(*)::int from public.messages), 0,
  'an outsider sees no date, conversation or message');

---------------------------------------------------------------------------
-- Partners and staff.
---------------------------------------------------------------------------
select tests.as_postgres();
with p as (
  insert into public.partners (name, kind, city_code, contact_email)
  values ('Run Club', 'run_club', 'blr', 'a@example.com'),
         ('Mixers', 'event_host', 'blr', 'b@example.com')
  returning id, name)
select set_config('t.p1', (select id::text from p where name = 'Run Club'), true),
       set_config('t.p2', (select id::text from p where name = 'Mixers'), true);
select set_config('t.puser', tests.create_web_user('partner@example.com')::text, true);
insert into public.partner_users values
  (current_setting('t.puser')::uuid, current_setting('t.p1')::uuid);
insert into public.events (partner_id, city_code, title, starts_at, ends_at, capacity)
values (current_setting('t.p1')::uuid, 'blr', 'Mine', now() + interval '1 day',
        now() + interval '1 day 2 hours', 20),
       (current_setting('t.p2')::uuid, 'blr', 'Theirs', now() + interval '1 day',
        now() + interval '1 day 2 hours', 20);

select is((select picks_close_at - ends_at from public.events where title = 'Mine'),
  interval '48 hours', 'picks close 48 hours after an event');
select tests.authenticate(current_setting('t.puser')::uuid);
select is((select string_agg(title, ',') from public.events), 'Mine',
  'a partner sees only their own events');
select throws_ok($$ update public.events set approved_at = now() $$, '42501', null,
  'a partner cannot approve their own event');

select tests.as_postgres();
select set_config('t.reviewer', tests.create_staff('reviewer@example.com', 'reviewer')::text, true);
insert into public.match_runs (city_code, kind, params) values ('blr', 'weekly', '{}');
select tests.authenticate(current_setting('t.asha')::uuid);
select is((select count(*)::int from public.match_runs), 0, 'members cannot read match runs');
select tests.authenticate(current_setting('t.reviewer')::uuid);
select is((select count(*)::int from public.match_runs), 1, 'a reviewer can read match runs');

---------------------------------------------------------------------------
-- Deleting an account keeps money records without the person.
---------------------------------------------------------------------------
select tests.as_postgres();
insert into public.payments (user_id, date_id, purpose, amount_paise, status, idempotency_key)
values (current_setting('t.ravi')::uuid, current_setting('t.date')::uuid, 'date_pass', 39900,
        'captured', 'k1');
insert into public.reports (reporter_id, reported_id, context_type, category)
values (current_setting('t.asha')::uuid, current_setting('t.ravi')::uuid, 'chat', 'scam');
delete from auth.users where id = current_setting('t.ravi')::uuid;
select is(
  (select row(count(*), count(user_id), count(date_id), sum(amount_paise))::text
   from public.payments),
  '(1,0,0,39900)', 'the payment survives, unlinked from the deleted member');

select * from finish();
rollback;
