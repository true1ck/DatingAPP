-- Part of the day's sign-in texts is kept for numbers that already have an
-- account, staff hear well before a limit is reached, and one network address
-- may ask for enough codes for a room full of people.

alter table public.sms_sends add column member boolean not null default false;

-- The rule of every setting, with the new one.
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
      return case when public.json_int(v, 18, 60) then null else '18 to 60.' end;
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

insert into public.app_config (key, value, is_public, description) values
  ('sms_member_share_percent', '30', false,
   'Share of the day''s text messages kept for numbers that already have an account, in percent.');

-- Enough for an event where everyone is on one Wi-Fi. A figure staff have
-- chosen is left alone.
update public.app_config set value = '100'
where key = 'sms_ip_hourly_cap' and value = '30';

drop function public.sms_reserve(text, text);

create function public.sms_reserve(
  p_provider text, p_ip_hash text default null, p_user_id uuid default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_cap int := coalesce((public.cfg('sms_daily_cap') #>> '{}')::int, 500);
  v_ip_cap int := coalesce((public.cfg('sms_ip_hourly_cap') #>> '{}')::int, 100);
  v_share int := coalesce((public.cfg('sms_member_share_percent') #>> '{}')::int, 30);
  -- What numbers without an account may use between them in a day.
  v_open int := v_cap * (100 - v_share) / 100;
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_member boolean;
  v_sent int;
  v_new int;
  v_from_ip int := 0;
  v_id uuid;
begin
  v_member := exists (
    select 1 from auth.users u where u.id = p_user_id and u.phone_confirmed_at is not null);
  perform pg_advisory_xact_lock(hashtextextended('sms_reserve', 0));
  select count(*), count(*) filter (where not s.member) into v_sent, v_new
  from public.sms_sends s
  where s.created_at >= v_today::timestamp at time zone 'Asia/Kolkata';

  if v_sent >= v_cap then
    perform public.raise_alert('sms_cap_reached', 'p0', 'sms_cap:' || v_today,
      'The daily limit of sign-in texts is reached and nobody can get a code. Check for '
      || 'abuse, then raise sms_daily_cap.');
    return jsonb_build_object('refused', 'daily_cap');
  end if;
  if not v_member and v_new >= v_open then
    perform public.raise_alert('sms_newcomers_full', 'p0', 'sms_newcomers:' || v_today,
      'Today''s sign-in texts for new numbers are used up. Members can still sign in. Check '
      || 'for abuse, then raise sms_daily_cap.');
    return jsonb_build_object('refused', 'daily_cap');
  end if;
  if p_ip_hash is not null then
    select count(*) into v_from_ip from public.sms_sends s
    where s.ip_hash = p_ip_hash and s.created_at > now() - interval '1 hour';
    if v_from_ip >= v_ip_cap then
      return jsonb_build_object('refused', 'ip_limit');
    end if;
  end if;

  insert into public.sms_sends (ip_hash, provider, member)
  values (p_ip_hash, p_provider, v_member)
  returning id into v_id;

  -- Half way, there is still time to act.
  if (v_sent + 1) * 2 >= v_cap or (not v_member and (v_new + 1) * 2 >= v_open) then
    perform public.raise_alert('sms_cap_near', 'warn', 'sms_cap_near:' || v_today,
      'Half of today''s sign-in texts are used, in all or by new numbers. If you expect '
      || 'more people today, raise sms_daily_cap.');
  end if;
  if p_ip_hash is not null and (v_from_ip + 1) * 2 >= v_ip_cap then
    perform public.raise_alert('sms_ip_near', 'warn',
      'sms_ip_near:' || v_today || ':' || left(p_ip_hash, 16),
      'One network address has used half of its hourly sign-in texts. For an event on one '
      || 'Wi-Fi, raise sms_ip_hourly_cap; otherwise check for abuse.');
  end if;
  return jsonb_build_object('id', v_id);
end $$;

grant execute on function public.sms_reserve(text, text, uuid) to service_role;
