-- What members are told about where their data is and who handles it comes from
-- the settings, and they are asked again when it comes to say more.
begin;
select no_plan();

-- An installed server has answered these itself; all of this is rolled back.
update public.app_config set value = '""'
where key in ('legal_hosting', 'legal_identity_provider', 'legal_photo_provider');
update public.app_config set value = 'null' where key = 'host_services';

create function pg_temp.facts() returns jsonb language sql security definer as $$
  select public.get_public_config() -> 'data_handling';
$$;
create function pg_temp.lines() returns text language sql security definer as $$
  select string_agg(line, E'\n')
  from jsonb_array_elements_text(pg_temp.facts() -> 'others') t(line);
$$;
create function pg_temp.version() returns text language sql security definer as $$
  select public.cfg('consent_notice_version') #>> '{}';
$$;
create function pg_temp.save(p_key text, p_value jsonb) returns void language sql as $$
  update public.app_config set value = p_value where key = p_key;
$$;
-- What the server reports: nothing outside unless named here.
create function pg_temp.host(p_extra jsonb default '{}') returns void language sql as $$
  select pg_temp.save('host_services', jsonb_build_object('sms', 'MSG91', 'tunnel', false,
    'written_answers', false, 'intro_notes', false, 'chat_model', false, 'push', false,
    'email', false, 'error_reports', false, 'offsite_backup', false,
    'photo_rekognition', false) || p_extra);
$$;

-- Versions are counted from the one the migrations leave: each change of words
-- there moves it on.
select set_config('t.base', ltrim(pg_temp.version(), 'v'), true);
create function pg_temp.after(p_rounds int) returns text language sql as $$
  select 'v' || (current_setting('t.base')::int + p_rounds);
$$;
select ok(current_setting('t.base')::int >= 3, 'new words are a new version');
select is(public.get_public_config() ->> 'notice_words_version', public.notice_words_version(),
  'and apps are told which words to have');
select is(pg_temp.facts() ->> 'hosting', '', 'no host is claimed before one is set');
select doesnt_match(pg_temp.facts()::text, 'Mumbai|Supabase', 'none is built in');
select matches(pg_temp.lines(), 'When these features are switched on, written answers',
  'a server that has not said what it uses claims nothing either way');

-- Before anyone has agreed there is nobody to ask again.
select pg_temp.save('legal_hosting', '"our own server in Bengaluru, India"');
select pg_temp.save('legal_identity_provider', '"our own staff"');
select pg_temp.save('legal_photo_provider', '"our own staff"');
select pg_temp.host();
select is(pg_temp.version(), pg_temp.after(0), 'set up before the first member: no new version');
select is(pg_temp.facts() ->> 'hosting', 'our own server in Bengaluru, India', 'the host named');
select is(pg_temp.facts() ->> 'identity', 'our own staff', 'who checks identities');
select matches(pg_temp.lines(), 'MSG91', 'the text message service in use');
select doesnt_match(pg_temp.lines(), 'OpenAI|Anthropic|Cloudflare|Sentry|Resend|Firebase',
  'nothing that is not set up');

select set_config('t.m', tests.create_member('+919910000001')::text, true);
select ok(public.has_core_consent(current_setting('t.m')::uuid), 'she has agreed');

-- A processor that starts to be used.
select pg_temp.host('{"tunnel": true}');
select is(pg_temp.version(), pg_temp.after(1), 'a tunnel is added: everyone is asked again');
select matches(pg_temp.lines(), 'Cloudflare', 'and it is named');
select ok(not public.has_core_consent(current_setting('t.m')::uuid),
  'what she agreed to did not say it');
select is((select count(*)::int from public.audit_log
    where action = 'config_set' and target_id = 'consent_notice_version'), 1,
  'the change is in the settings history');
select pg_temp.host('{"tunnel": true, "push": true}');
select is(pg_temp.version(), pg_temp.after(1), 'more before anyone agrees to it is the same version');

create function pg_temp.agree() returns void language sql as $$
  insert into public.consents (user_id, purpose, notice_version, granted, created_at)
  values (current_setting('t.m')::uuid, 'core_service', pg_temp.version(), true,
          clock_timestamp());
$$;
select pg_temp.agree();

-- What goes away asks nothing; coming back is asked for again.
select pg_temp.host('{"push": true}');
select is(pg_temp.version(), pg_temp.after(1), 'a processor dropped: nobody is bothered');
select pg_temp.host('{"tunnel": true, "push": true}');
select is(pg_temp.version(), pg_temp.after(2), 'taken up again, it is asked about again');
select pg_temp.agree();

-- The chat check is named only when a model is set up and it is switched on.
select pg_temp.host('{"tunnel": true, "push": true, "chat_model": true}');
select doesnt_match(pg_temp.lines(), 'Anthropic', 'a key alone sends nothing');
select is(pg_temp.version(), pg_temp.after(2), 'so nothing changes');
select pg_temp.save('chat_ai_screening', 'true');
select matches(pg_temp.lines(), 'chat messages.*Anthropic', 'switched on, it is named');
select is(pg_temp.version(), pg_temp.after(3), 'and asked about');
select pg_temp.agree();

-- Kept for longer is news; for less, not.
select pg_temp.save('hard_delete_after_days', '14');
select pg_temp.save('inactivity_erase_months', '6');
select is(pg_temp.version(), pg_temp.after(3), 'erased sooner: nobody is asked');
select is((pg_temp.facts() ->> 'delete_days')::int, 14, 'the notice says the new time');
select pg_temp.save('hard_delete_after_days', '60');
select is(pg_temp.version(), pg_temp.after(4), 'kept longer: asked again');
select pg_temp.agree();
select pg_temp.save('legal_hosting', '"a rented server in Singapore"');
select is(pg_temp.version(), pg_temp.after(5), 'the data moves: asked again');
select pg_temp.save('support_email', '"help@example.test"');
select pg_temp.save('payments_enabled', 'true');
select is(pg_temp.version(), pg_temp.after(5), 'settings the notice does not speak of change nothing');

select is(public.next_notice_version('v1.4'), 'v2', 'a hand-written version still moves on');
select is(public.next_notice_version('draft'), 'v2', 'as does one with no number');

-- Staff may type who it is away from a host; what the server reports is its own.
select is(public.config_problem('legal_hosting', '"our own server"'), null, 'typed by staff');
select is(public.config_problem('host_services', '{}'), 'not_supported', 'reported only');

-- Email goes to the café booked too, whether or not a member gave an address.
select pg_temp.host('{"email": true}');
select matches(pg_temp.lines(), 'Resend, outside India\. .*to the café you book',
  'the email line says the café is written to');

select * from finish();
rollback;
