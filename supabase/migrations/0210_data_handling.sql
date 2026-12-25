-- The notice a member agreed to named one host and fixed companies, whatever
-- the server really was. Who handles the data now comes from the settings the
-- website is built from and from what the server is set up to use, and a member
-- is asked again when the notice comes to say more than it did.

insert into public.app_config (key, value, description) values
  ('legal_hosting', '""', 'Where members'' data is kept, as the privacy notice says it.'),
  ('legal_identity_provider', '""', 'Who checks identities, as the privacy notice says it.'),
  ('legal_photo_provider', '""', 'Who checks photos, as the privacy notice says it.'),
  ('host_services', 'null', 'Reported by the server: the outside services it is set up to use.')
-- `mila` may have written one already.
on conflict (key) do update set description = excluded.description;

-- What the notice says that settings can change. `others` are whole sentences,
-- shown as they are by the app and the website. A server that has not said what
-- it uses (host_services) gets sentences that claim nothing either way.
create function public.data_handling() returns jsonb
language sql stable security definer set search_path = '' as $$
  with server as (
    select coalesce(jsonb_typeof(public.cfg('host_services')) = 'object', false) as known,
           public.cfg('host_services') as s
  )
  select jsonb_build_object(
    'hosting', coalesce(public.cfg('legal_hosting') #>> '{}', ''),
    'identity', coalesce(public.cfg('legal_identity_provider') #>> '{}', ''),
    'photo', coalesce(public.cfg('legal_photo_provider') #>> '{}', ''),
    'delete_days', (public.cfg('hard_delete_after_days') #>> '{}')::int,
    'inactive_months', (public.cfg('inactivity_erase_months') #>> '{}')::int,
    'others', (
      select jsonb_agg(l.line order by l.n)
      from server, lateral (values
        (1, case s ->> 'sms'
              when 'MSG91' then 'SMS codes and messages: MSG91.'
              when 'Twilio' then 'SMS codes and messages: Twilio, outside India.'
              else 'SMS codes and messages: a text message service.' end),
        (2, 'Payments, if you make any: Razorpay.'),
        (3, case when public.cfg('verification_mode') = '"cashfree"'::jsonb
              then 'ID checks through DigiLocker: Cashfree.' end),
        (4, case when (s ->> 'photo_rekognition')::boolean
              then 'Automatic photo checks: Amazon Rekognition.' end),
        (5, case
              when not known
                then 'Notifications, when switched on: Google (Firebase) and Apple, outside India.'
              when (s ->> 'push')::boolean
                then 'Notifications: Google (Firebase) and Apple, outside India.' end),
        (6, case
              when not known then 'Email, when switched on: Resend, outside India.'
              when (s ->> 'email')::boolean
                then 'Email, if we have your address: Resend, outside India.' end),
        (7, case when (s ->> 'tunnel')::boolean
              then 'Internet connection: Cloudflare. What you send us passes through it, it can '
                || 'read it, and it may handle it outside India.' end),
        (8, case
              when not known then 'Error reports, when switched on: Sentry, outside India.'
              when (s ->> 'error_reports')::boolean then 'Error reports: Sentry, outside India.' end),
        (9, case when (s ->> 'offsite_backup')::boolean
              then 'Backups: an encrypted copy is kept with an online storage service.' end),
        (10, case when not known
              then 'When these features are switched on, written answers go to OpenAI to be '
                || 'compared, interview answers and prompts to Anthropic to write introduction '
                || 'notes, and some chat messages, without names, to Anthropic to check for '
                || 'scams. Both are outside India.' end),
        (11, case when (s ->> 'written_answers')::boolean
              then 'Your written answers are sent to OpenAI, outside India, to compare them.' end),
        (12, case when (s ->> 'intro_notes')::boolean
              then 'Your interview answers and prompts are sent to Anthropic, outside India, to '
                || 'write introduction notes.' end),
        (13, case when (s ->> 'chat_model')::boolean
                and public.cfg('chat_ai_screening') = 'true'::jsonb
              then 'Some chat messages, with the few before them and no names, are sent to '
                || 'Anthropic, outside India, to check for scams and abuse.' end),
        (14, 'In a browser, some fonts load from Google, which sees your internet address.')
      ) l(n, line)
      where l.line is not null));
$$;

-- Whether the notice now says something that someone who agreed to the earlier
-- one was not told: a new name, a new sentence, or data kept longer. A line that
-- only goes away asks nothing of anyone.
create function public.notice_asks_again(p_told jsonb, p_now jsonb) returns boolean
language sql immutable set search_path = '' as $$
  select coalesce(
    exists (select 1 from unnest(array['hosting', 'identity', 'photo']) k
            where p_now ->> k <> '' and p_now ->> k is distinct from p_told ->> k)
    or exists (select 1 from jsonb_array_elements_text(p_now -> 'others') n(line)
               where not (p_told -> 'others') ? n.line)
    or (p_now ->> 'delete_days')::int > (p_told ->> 'delete_days')::int
    or (p_now ->> 'inactive_months')::int > (p_told ->> 'inactive_months')::int,
    false);
$$;

-- Always `v` and a number above the last: older apps read the number and ask
-- to be updated rather than show words that are no longer the notice.
create function public.next_notice_version(p_version text) returns text
language sql immutable set search_path = '' as $$
  select 'v' || greatest(2,
    coalesce((regexp_match(p_version, '^v?([0-9]{1,9})'))[1]::bigint, 1) + 1);
$$;

-- What the notice in force has told members.
create table public.notice_told (
  only_row boolean primary key default true check (only_row),
  facts jsonb not null
);
alter table public.notice_told enable row level security;

create function public.notice_follows_settings() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_now jsonb := public.data_handling();
  v_told jsonb;
  v_version text;
  v_next text;
begin
  select t.facts into v_told from public.notice_told t for update;
  if v_told is not distinct from v_now then
    return null;
  end if;
  update public.notice_told set facts = v_now;
  v_version := public.cfg('consent_notice_version') #>> '{}';
  -- Before anyone has agreed there is nobody to ask again.
  if public.notice_asks_again(v_told, v_now) and exists (
      select 1 from public.consents c
      where c.purpose = 'core_service' and c.granted and c.notice_version = v_version) then
    v_next := public.next_notice_version(v_version);
    update public.app_config set value = to_jsonb(v_next) where key = 'consent_notice_version';
    perform public.audit('system', 'config_set', 'config', 'consent_notice_version',
      jsonb_build_object('before', v_version, 'after', v_next));
  end if;
  return null;
end $$;

-- The words changed with this release, so everyone is asked again.
update public.app_config set value = to_jsonb(public.next_notice_version(value #>> '{}'))
where key = 'consent_notice_version';
insert into public.notice_told (facts) values (public.data_handling());
create trigger app_config_notice after insert or update on public.app_config
  for each statement execute function public.notice_follows_settings();

-- As before (0111), also saying who handles the data, and which words an app
-- needs to show. `notice_words_version` changes only with the words themselves
-- (apps and website carry them); `consent_notice_version` each time members are
-- asked to agree again.
create or replace function public.get_public_config() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'maintenance', public.cfg('maintenance'),
    'maintenance_message', public.cfg('maintenance_message'),
    'min_app_version', public.cfg('min_app_version'),
    'store_url', public.cfg('store_url'),
    'min_join_age', public.cfg('min_join_age'),
    'consent_notice_version', public.cfg('consent_notice_version'),
    'notice_words_version', 'v2',
    'data_handling', public.data_handling(),
    'drop_weekday', public.cfg('drop_weekday'),
    'drop_time', public.cfg('drop_time'),
    'intro_window_hours', public.cfg('intro_window_hours'),
    'note_max_chars', public.cfg('note_max_chars'),
    'date_pass', jsonb_build_object('enabled', public.payments_on(),
                                    'price_paise', public.cfg('date_pass_price_paise')),
    'date_pass_free_genders', public.cfg('date_pass_free_genders'),
    'verification_mode', case
      when public.cfg('verification_mode') = '"sandbox"'::jsonb and public.is_production()
        then '"manual"'::jsonb
      else public.cfg('verification_mode') end,
    'site_url', public.cfg('site_url'),
    'support_email', public.cfg('support_email'),
    'privacy_contact', public.cfg('privacy_contact'),
    'grievance_officer', public.cfg('grievance_officer'),
    'emergency_number', public.cfg('emergency_number'),
    'safety_phone', public.cfg('safety_phone'));
$$;

-- As before (0137), also for the settings above.
CREATE OR REPLACE FUNCTION public.config_problem(p_key text, p_value jsonb)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare
  v jsonb := coalesce(p_value, 'null'::jsonb);
  v_nil boolean := jsonb_typeof(coalesce(p_value, 'null'::jsonb)) = 'null';
  c_email constant text := '^[^[:space:]@<>"'',;]+@[^[:space:]@<>"'',;]+\.[^[:space:]@<>"'',;]+$';
  -- Plain http only for a machine under development.
  c_url constant text := '^(https://[A-Za-z0-9.-]+|http://(localhost|127\.0\.0\.1|'
    || 'host\.docker\.internal|[a-z0-9.-]+\.test))(:[0-9]{1,5})?(/[^[:space:]]*[^/[:space:]])?$';
  c_time constant text := '([01][0-9]|2[0-3]):[0-5][0-9]';
begin
  case
    when p_key = 'payments_keys_present' then
      return 'not_supported';
    when p_key = 'host_services' then
      return 'not_supported';
    when p_key in ('legal_hosting', 'legal_identity_provider', 'legal_photo_provider') then
      return case when jsonb_typeof(v) = 'string' and char_length(v #>> '{}') <= 200 then null
                  else 'Up to 200 characters, or empty.' end;
    when p_key = 'photo_auto_moderation' then
      return case when v = 'false'::jsonb then null else 'not_supported' end;
    when p_key in ('chat_ai_screening', 'count_ignored_intros', 'maintenance',
                   'payments_enabled', 'staff_mfa_required') then
      return case when jsonb_typeof(v) = 'boolean' then null else 'Use true or false.' end;
    when p_key = 'booking_window_hours' then
      return case when public.json_int(v, 1, 336) then null else 'Whole hours, 1 to 336.' end;
    when p_key = 'chat_close_days' then
      return case when public.json_int(v, 1, 90) then null else 'Whole days, 1 to 90.' end;
    when p_key = 'date_pass_price_paise' then
      return case when public.json_int(v, 0, 0) or public.json_int(v, 100, 1000000) then null
                  else 'Paise: 0, or 100 to 1000000.' end;
    when p_key = 'drop_weekday' then
      return case when public.json_int(v, 1, 7) then null else '1 (Monday) to 7.' end;
    when p_key = 'gst_rate_bps' then
      return case when public.json_int(v, 0, 2800) then null else 'Basis points, 0 to 2800.' end;
    when p_key = 'hard_delete_after_days' then
      return case when public.json_int(v, 1, 90) then null else 'Whole days, 1 to 90.' end;
    when p_key = 'inactivity_erase_months' then
      return case when public.json_int(v, 6, 36) then null else 'Whole months, 6 to 36.' end;
    when p_key = 'intro_note_max_chars' then
      return case when public.json_int(v, 40, 500) then null else '40 to 500 characters.' end;
    when p_key = 'intro_window_hours' then
      return case when public.json_int(v, 12, 168) then null else 'Whole hours, 12 to 168.' end;
    when p_key = 'max_pairs_per_person' then
      return case when public.json_int(v, 1, 10) then null else '1 to 10.' end;
    when p_key = 'min_join_age' then
      -- The website, the terms and the identity call all promise 21 and over.
      return case when public.json_int(v, 21, 60) then null
                  else '21 to 60: every page promises 21 and over.' end;
    when p_key = 'note_max_chars' then
      return case when public.json_int(v, 20, 140) then null else '20 to 140 characters.' end;
    when p_key = 'pause_after_ignored_weeks' then
      return case when public.json_int(v, 1, 12) then null else '1 to 12 weeks.' end;
    when p_key = 'payment_hold_minutes' then
      return case when public.json_int(v, 15, 1440) then null
                  else 'Whole minutes, 15 to 1440.' end;
    when p_key = 'slot_hold_hours' then
      return case when public.json_int(v, 1, 168) then null else 'Whole hours, 1 to 168.' end;
    when p_key = 'sms_daily_cap' then
      return case when public.json_int(v, 0, 100000) then null else '0 to 100000.' end;
    when p_key = 'sms_member_share_percent' then
      return case when public.json_int(v, 0, 90) then null else 'A percentage from 0 to 90.' end;
    when p_key = 'sms_ip_hourly_cap' then
      return case when public.json_int(v, 1, 10000) then null else '1 to 10000.' end;
    when p_key in ('explore_share', 'min_mutual_score') then
      return case when public.json_num(v, 0, 1) then null else 'A number from 0 to 1.' end;
    when p_key = 'consent_notice_version' then
      return case when public.json_text(v, '^[A-Za-z0-9._-]{1,32}$') then null
                  else 'Letters, digits, dots and dashes, up to 32.' end;
    when p_key = 'drop_time' then
      return case when public.json_text(v, '^' || c_time || '$') then null
                  else 'A time as HH:MM.' end;
    when p_key = 'verification_call_window' then
      return case when public.json_text(v, '^' || c_time || '-' || c_time || '$')
                       and split_part(v #>> '{}', '-', 1) < split_part(v #>> '{}', '-', 2)
                  then null else 'Two times as HH:MM-HH:MM, the earlier first.' end;
    when p_key = 'verification_mode' then
      return case when v #>> '{}' in ('manual', 'cashfree', 'sandbox') then null
                  else 'manual, cashfree or sandbox.' end;
    when p_key = 'emergency_number' then
      return case when public.json_text(v, '^\+?[0-9]{3,15}$') then null
                  else 'A phone number, digits only.' end;
    when p_key = 'safety_phone' then
      return case when v_nil or public.json_text(v, '^\+?[0-9]{3,15}$') then null
                  else 'A phone number, or nothing.' end;
    when p_key = 'legal_entity_name' then
      return case when jsonb_typeof(v) = 'string' and char_length(v #>> '{}') <= 160 then null
                  else 'Up to 160 characters, or empty.' end;
    when p_key = 'legal_entity_address' then
      return case when jsonb_typeof(v) = 'string' and char_length(v #>> '{}') <= 400 then null
                  else 'Up to 400 characters, or empty.' end;
    when p_key = 'gstin' then
      return case when public.json_text(v,
                    '^([0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][0-9A-Z]Z[0-9A-Z])?$')
                  then null else 'A 15-character GSTIN, or empty.' end;
    when p_key = 'support_email' then
      return case when public.json_text(v, '^$') or public.json_text(v, c_email) then null
                  else 'An email address, or empty.' end;
    when p_key = 'site_url' then
      return case when public.json_text(v, '^$') or public.json_text(v, c_url) then null
                  else 'An https address without a trailing slash, or empty.' end;
    when p_key = 'api_url' then
      return case when v_nil or public.json_text(v, c_url) then null
                  else 'An https address without a trailing slash, or nothing.' end;
    when p_key = 'maintenance_message' then
      return case when v_nil or (jsonb_typeof(v) = 'string'
                                 and char_length(v #>> '{}') between 1 and 300) then null
                  else 'Up to 300 characters, or nothing.' end;
    when p_key in ('grievance_officer', 'privacy_contact') then
      return case when public.json_keys(v, array['name', 'email'])
                       and public.json_text(v -> 'name', '^.{0,100}$')
                       and (public.json_text(v -> 'email', '^$')
                            or public.json_text(v -> 'email', c_email))
                  then null else '{"name", "email"}; both may be empty.' end;
    when p_key = 'matching_age_range' then
      return case when public.json_keys(v, array['min', 'max'])
                       and public.json_int(v -> 'min', 18, 99)
                       and public.json_int(v -> 'max', 18, 99)
                       and (v ->> 'min')::int <= (v ->> 'max')::int
                  then null else '{"min", "max"} with 18 to 99.' end;
    when p_key = 'max_intros_by_gender' then
      return case when public.json_keys(v, array['woman', 'man', 'nonbinary'])
                       and public.json_int(v -> 'woman', 0, 10)
                       and public.json_int(v -> 'man', 0, 10)
                       and public.json_int(v -> 'nonbinary', 0, 10)
                  then null else '{"woman", "man", "nonbinary"} with 0 to 10.' end;
    when p_key = 'min_app_version' then
      return case when public.json_keys(v, array['ios', 'android'])
                       and public.json_text(v -> 'ios', '^[0-9]{1,4}(\.[0-9]{1,4}){2}$')
                       and public.json_text(v -> 'android', '^[0-9]{1,4}(\.[0-9]{1,4}){2}$')
                  then null else '{"ios", "android"} as 1.2.3.' end;
    when p_key = 'store_url' then
      return case when public.json_keys(v, array['ios', 'android'])
                       and (v -> 'ios' = 'null'::jsonb or public.json_text(v -> 'ios', c_url))
                       and (v -> 'android' = 'null'::jsonb
                            or public.json_text(v -> 'android', c_url))
                  then null else '{"ios", "android"}, each an https address or nothing.' end;
    when p_key = 'weights' then
      if public.json_keys(v, array['values', 'nice_to_haves', 'lifestyle', 'written', 'taste'])
         and public.json_num(v -> 'values', 0, 1)
         and public.json_num(v -> 'nice_to_haves', 0, 1)
         and public.json_num(v -> 'lifestyle', 0, 1)
         and public.json_num(v -> 'written', 0, 1)
         and public.json_num(v -> 'taste', 0, 1) then
        if abs((select sum(x.value::numeric) from jsonb_each_text(v) x) - 1) <= 0.001 then
          return null;
        end if;
      end if;
      return 'The five parts, each 0 to 1, adding up to 1.';
    when p_key = 'date_pass_free_genders' then
      if jsonb_typeof(v) = 'array' and jsonb_array_length(v) <= 3 then
        if not exists (select 1 from jsonb_array_elements(v) e
                       where jsonb_typeof(e) <> 'string'
                          or e #>> '{}' not in ('woman', 'man', 'nonbinary'))
           and (select count(distinct e) from jsonb_array_elements(v) e)
               = jsonb_array_length(v) then
          return null;
        end if;
      end if;
      return 'A list of woman, man, nonbinary.';
    when p_key = 'note_review_terms' then
      if jsonb_typeof(v) = 'array' and jsonb_array_length(v) <= 500 then
        if not exists (select 1 from jsonb_array_elements(v) e
                       where not public.json_text(e, '^[a-z0-9][a-z0-9 ]{0,39}$')) then
          return null;
        end if;
      end if;
      return 'A list of up to 500 words in lower-case letters and digits.';
    else
      return 'unknown_key';
  end case;
end $function$;
