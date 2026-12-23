-- WP10, numbers, config and housekeeping: staff read and change settings, flags,
-- cities, areas and travel times; the launch KPIs; health checks that raise
-- alerts; and what is kept for how long.

---------------------------------------------------------------------------
-- What each setting is for
---------------------------------------------------------------------------
alter table public.app_config add column description text not null default '';

update public.app_config c set description = d.description from (values
  ('api_url', 'Public address of the API, used in download links. Empty: the address the request came to.'),
  ('booking_window_hours', 'Hours two people have to book after both say yes.'),
  ('chat_ai_screening', 'Have the language model look at flagged chat messages.'),
  ('chat_close_days', 'Days a chat stays open after the date.'),
  ('consent_notice_version', 'Version of the privacy notice. Changing it asks everyone to agree again.'),
  ('count_ignored_intros', 'Pause members who keep ignoring introductions.'),
  ('date_pass_free_genders', 'Genders that never pay for a date pass.'),
  ('date_pass_price_paise', 'Price of one date pass, in paise.'),
  ('drop_time', 'Time of the weekly introductions, IST.'),
  ('drop_weekday', 'Day of the weekly introductions, 1 is Monday.'),
  ('emergency_number', 'Emergency number shown on safety screens.'),
  ('explore_share', 'Share of introductions that try someone outside the usual pattern.'),
  ('grievance_officer', 'Grievance officer, as published.'),
  ('gst_rate_bps', 'GST rate in basis points; 1800 is 18 percent. 0 while not registered.'),
  ('gstin', 'GST registration number, shown on receipts.'),
  ('hard_delete_after_days', 'Days between deleting an account and erasing it.'),
  ('inactivity_erase_months', 'Months unused after which an account is erased, after two notices.'),
  ('intro_note_max_chars', 'Longest "why you two" note.'),
  ('intro_window_hours', 'Hours an introduction stays open.'),
  ('maintenance', 'Show the maintenance screen.'),
  ('maintenance_message', 'What the maintenance screen says.'),
  ('matching_age_range', 'Youngest and oldest age the engine matches.'),
  ('max_intros_by_gender', 'New introductions a member gets in a week.'),
  ('max_pairs_per_person', 'Most open introductions one person can be in at once.'),
  ('min_app_version', 'Oldest app version still served.'),
  ('min_join_age', 'Youngest age allowed to join.'),
  ('min_mutual_score', 'Lowest match score an introduction may have.'),
  ('note_max_chars', 'Longest note a member sends with a yes.'),
  ('note_review_terms', 'Words that hold a note or message for a reviewer.'),
  ('pause_after_ignored_weeks', 'Weeks of ignored introductions before a pause.'),
  ('payment_hold_minutes', 'Minutes a picked time is held for payment.'),
  ('payments_enabled', 'Charge for date passes.'),
  ('payments_keys_present', 'Reported by the server: whether the Razorpay keys are set.'),
  ('photo_auto_moderation', 'Not built: photos are reviewed by staff, or by Rekognition set on the host.'),
  ('privacy_contact', 'Who to write to about personal data, as published.'),
  ('safety_phone', 'The safety team''s phone number, if there is one.'),
  ('site_url', 'Address of the website, used in links that are shared and mailed.'),
  ('slot_hold_hours', 'Hours a picked time is held for the other person to confirm.'),
  ('sms_daily_cap', 'Most text messages sent in a day.'),
  ('sms_ip_hourly_cap', 'Most sign-in codes one network address may ask for in an hour.'),
  ('staff_mfa_required', 'Staff pages need the authenticator code.'),
  ('store_url', 'App Store and Play Store addresses.'),
  ('support_email', 'Support address shown to members.'),
  ('verification_call_window', 'Hours, IST, when identity-check calls are made.'),
  ('verification_mode', 'How identity is checked: manual, cashfree, or sandbox outside production.'),
  ('weights', 'How much each part of the match score counts. They add up to 1.')
) as d(key, description)
where c.key = d.key;

---------------------------------------------------------------------------
-- One rule per setting
---------------------------------------------------------------------------
create function public.json_int(p jsonb, p_low bigint, p_high bigint) returns boolean
language sql immutable set search_path = '' as $$
  select case when jsonb_typeof(p) = 'number' and (p #>> '{}') ~ '^[0-9]{1,12}$'
              then (p #>> '{}')::bigint between p_low and p_high else false end;
$$;

create function public.json_num(p jsonb, p_low numeric, p_high numeric) returns boolean
language sql immutable set search_path = '' as $$
  select case when jsonb_typeof(p) = 'number'
              then (p #>> '{}')::numeric between p_low and p_high else false end;
$$;

create function public.json_text(p jsonb, p_pattern text) returns boolean
language sql immutable set search_path = '' as $$
  select case when jsonb_typeof(p) = 'string' then (p #>> '{}') ~ p_pattern else false end;
$$;

-- An object with exactly these keys.
create function public.json_keys(p jsonb, p_keys text[]) returns boolean
language sql immutable set search_path = '' as $$
  select case when jsonb_typeof(p) = 'object'
              then (select coalesce(array_agg(k order by k), '{}') from jsonb_object_keys(p) k)
                   = (select array_agg(k order by k) from unnest(p_keys) k)
              else false end;
$$;

-- Null when the value will do; 'unknown_key', 'not_supported', or what it has
-- to look like.
create function public.config_problem(p_key text, p_value jsonb) returns text
language plpgsql immutable set search_path = '' as $$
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
end $$;

-- Flags that exist but switch nothing in this version.
create function public.flag_supported(p_key text) returns boolean
language sql immutable set search_path = '' as $$
  select p_key not in ('man_first_mode', 'voice_interview', 'pass_via_iap',
                       'chat_on_mutual_yes');
$$;

---------------------------------------------------------------------------
-- Staff: settings, flags, cities
---------------------------------------------------------------------------
create function public.admin_city_json(p_city public.cities) returns jsonb
language sql immutable set search_path = '' as $$
  select jsonb_build_object('code', (p_city).code, 'name', (p_city).name,
    'is_open', (p_city).is_open, 'weekly_matching_open', (p_city).weekly_matching_open,
    'require_pair_review', (p_city).require_pair_review,
    'max_male_share', (p_city).max_male_share);
$$;

create function public.admin_config() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  return jsonb_build_object(
    'config', (
      select jsonb_agg(jsonb_build_object('key', c.key, 'value', c.value,
               'is_public', c.is_public, 'description', c.description,
               'updated_at', c.updated_at, 'editable', c.key <> 'payments_keys_present')
               order by c.key)
      from public.app_config c),
    'flags', (
      select jsonb_agg(jsonb_build_object('key', f.key, 'city_code', f.city_code,
               'enabled', f.enabled, 'supported', public.flag_supported(f.key))
               order by f.key, f.city_code nulls first)
      from public.feature_flags f),
    'cities', (select jsonb_agg(public.admin_city_json(c) order by c.name)
               from public.cities c),
    'history', coalesce((
      select jsonb_agg(jsonb_build_object('at', h.created_at, 'by', u.email,
               'action', h.action, 'key', h.target_id,
               'before', h.meta -> 'before', 'after', h.meta -> 'after') order by h.id desc)
      from (select a.* from public.audit_log a
            where a.action in ('config_set', 'flag_set', 'city_set', 'area_saved',
                               'travel_set')
            order by a.id desc limit 100) h
      left join auth.users u on u.id = h.actor_id), '[]'::jsonb));
end $$;
grant execute on function public.admin_config() to authenticated;

create function public.admin_config_set(key text, value jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_key text := admin_config_set.key;
  v_value jsonb := coalesce(admin_config_set.value, 'null'::jsonb);
  v_row public.app_config;
  v_before jsonb;
  v_problem text;
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  select * into v_row from public.app_config c where c.key = v_key for update;
  v_problem := public.config_problem(v_key, v_value);
  if v_row.key is null or v_problem = 'unknown_key' then
    raise exception using errcode = 'P0001', message = 'unknown_key',
      detail = 'No such setting.';
  elsif v_problem = 'not_supported' then
    raise exception using errcode = 'P0001', message = 'not_supported',
      detail = 'That can''t be set here.';
  elsif v_problem is not null then
    raise exception using errcode = 'P0001', message = 'invalid_value', detail = v_problem;
  end if;
  -- Turning the second factor on from a session that has none would shut out
  -- whoever did it, and perhaps everyone.
  if v_key = 'staff_mfa_required' and v_value = 'true'::jsonb
     and coalesce(auth.jwt() ->> 'aal', '') <> 'aal2' then
    raise exception using errcode = 'P0001', message = 'mfa_needed',
      detail = 'Set up your authenticator and sign in with its code, then turn this on.';
  end if;
  v_before := v_row.value;
  if v_before is distinct from v_value then
    update public.app_config c set value = v_value, updated_at = now() where c.key = v_key
    returning * into v_row;
    perform public.audit('staff', 'config_set', 'config', v_key,
      jsonb_build_object('before', v_before, 'after', v_value));
  end if;
  return jsonb_build_object('key', v_row.key, 'value', v_row.value,
    'updated_at', v_row.updated_at);
end $$;
grant execute on function public.admin_config_set(text, jsonb) to authenticated;

create function public.admin_flag_set(key text, city_code text, enabled boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_key text := admin_flag_set.key;
  v_city text := nullif(admin_flag_set.city_code, '');
  v_enabled boolean := admin_flag_set.enabled;
  v_before boolean;
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  if not exists (select 1 from public.feature_flags f
                 where f.key = v_key and f.city_code is null) then
    raise exception using errcode = 'P0001', message = 'unknown_key', detail = 'No such flag.';
  elsif not public.flag_supported(v_key) then
    raise exception using errcode = 'P0001', message = 'not_supported',
      detail = 'That isn''t built yet.';
  elsif v_city is not null
        and not exists (select 1 from public.cities c where c.code = v_city) then
    raise exception using errcode = 'P0001', message = 'invalid_value', detail = 'No such city.';
  elsif v_city is null and v_enabled is null then
    raise exception using errcode = 'P0001', message = 'invalid_value',
      detail = 'On or off.';
  end if;
  select f.enabled into v_before from public.feature_flags f
  where f.key = v_key and f.city_code is not distinct from v_city for update;
  if v_enabled is null then
    -- A city goes back to following everywhere else.
    delete from public.feature_flags f where f.key = v_key and f.city_code = v_city;
  else
    insert into public.feature_flags as f (key, city_code, enabled)
    values (v_key, v_city, v_enabled)
    on conflict (key, city_code) do update set enabled = excluded.enabled, updated_at = now();
  end if;
  if v_before is distinct from v_enabled then
    perform public.audit('staff', 'flag_set', 'flag',
      v_key || coalesce('@' || v_city, ''),
      jsonb_build_object('before', v_before, 'after', v_enabled));
  end if;
  return jsonb_build_object('key', v_key, 'city_code', v_city, 'enabled', v_enabled);
end $$;
grant execute on function public.admin_flag_set(text, text, boolean) to authenticated;

create function public.admin_city_set(
  city_code text, is_open boolean default null, weekly_matching_open boolean default null,
  require_pair_review boolean default null, max_male_share numeric default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_old public.cities;
  v_new public.cities;
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  select * into v_old from public.cities c where c.code = admin_city_set.city_code for update;
  if v_old.code is null then
    raise exception using errcode = 'P0001', message = 'invalid_value', detail = 'No such city.';
  end if;
  v_new := v_old;
  v_new.is_open := coalesce(admin_city_set.is_open, v_old.is_open);
  v_new.weekly_matching_open :=
    coalesce(admin_city_set.weekly_matching_open, v_old.weekly_matching_open);
  v_new.require_pair_review :=
    coalesce(admin_city_set.require_pair_review, v_old.require_pair_review);
  v_new.max_male_share := coalesce(admin_city_set.max_male_share, v_old.max_male_share);
  if v_new.max_male_share not between 0 and 1 then
    raise exception using errcode = 'P0001', message = 'invalid_value',
      detail = 'The share of men is a number from 0 to 1.';
  elsif v_new.weekly_matching_open and not v_new.is_open then
    raise exception using errcode = 'P0001', message = 'invalid_value',
      detail = 'Weekly introductions need the city to be open.';
  end if;
  update public.cities c set is_open = v_new.is_open,
    weekly_matching_open = v_new.weekly_matching_open,
    require_pair_review = v_new.require_pair_review, max_male_share = v_new.max_male_share
  where c.code = v_old.code
  returning * into v_new;
  if public.admin_city_json(v_new) is distinct from public.admin_city_json(v_old) then
    perform public.audit('staff', 'city_set', 'city', v_old.code,
      jsonb_build_object('before', public.admin_city_json(v_old),
                         'after', public.admin_city_json(v_new)));
  end if;
  return public.admin_city_json(v_new);
end $$;
grant execute on function public.admin_city_set(text, boolean, boolean, boolean, numeric)
  to authenticated;

---------------------------------------------------------------------------
-- Staff: areas and travel times
---------------------------------------------------------------------------
create function public.admin_areas(city_code text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  return jsonb_build_object(
    'areas', coalesce((
      select jsonb_agg(jsonb_build_object('area_id', a.id, 'city_code', a.city_code,
               'name', a.name,
               'lat', round(extensions.st_y(a.centroid::extensions.geometry)::numeric, 6),
               'lng', round(extensions.st_x(a.centroid::extensions.geometry)::numeric, 6),
               'members', (select count(*) from public.profiles p where p.area_id = a.id),
               'venues', (select count(*) from public.venues v where v.area_id = a.id))
               order by a.name)
      from public.areas a where a.city_code = admin_areas.city_code), '[]'::jsonb),
    'travel', coalesce((
      select jsonb_agg(jsonb_build_object('from_area_id', t.from_area,
               'to_area_id', t.to_area, 'minutes', t.minutes)
               order by t.from_area, t.to_area)
      from public.area_travel_minutes t
      join public.areas a on a.id = t.from_area
      where a.city_code = admin_areas.city_code), '[]'::jsonb));
end $$;
grant execute on function public.admin_areas(text) to authenticated;

create function public.admin_area_save(
  city_code text, name text, lat double precision, lng double precision,
  area_id uuid default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_city text := admin_area_save.city_code;
  v_name text := btrim(coalesce(admin_area_save.name, ''));
  v_lat double precision := admin_area_save.lat;
  v_lng double precision := admin_area_save.lng;
  v_old public.areas;
  v_id uuid;
  v_added int := 0;
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  if not exists (select 1 from public.cities c where c.code = v_city) then
    raise exception using errcode = 'P0001', message = 'invalid_value', detail = 'No such city.';
  elsif char_length(v_name) not between 2 and 60 then
    raise exception using errcode = 'P0001', message = 'invalid_value',
      detail = 'Give the area a name of 2 to 60 characters.';
  elsif v_lat is null or v_lng is null or v_lat not between 6 and 37
        or v_lng not between 68 and 98 then
    raise exception using errcode = 'P0001', message = 'invalid_value',
      detail = 'Give the middle of the area as a latitude and longitude in India.';
  end if;
  if admin_area_save.area_id is not null then
    select * into v_old from public.areas a
    where a.id = admin_area_save.area_id and a.city_code = v_city for update;
    if v_old.id is null then
      raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such area.';
    end if;
  end if;
  if exists (select 1 from public.areas a
             where a.city_code = v_city and lower(a.name) = lower(v_name)
               and a.id is distinct from v_old.id) then
    raise exception using errcode = 'P0001', message = 'invalid_value',
      detail = 'There is already an area with that name.';
  end if;
  if v_old.id is null then
    insert into public.areas (city_code, name, centroid)
    values (v_city, v_name,
      extensions.st_setsrid(extensions.st_makepoint(v_lng, v_lat), 4326)::extensions.geography)
    returning id into v_id;
    -- An estimate from the straight line, as the seed makes; admin_travel_set
    -- puts measured times over it.
    insert into public.area_travel_minutes (from_area, to_area, minutes)
    select x.from_area, x.to_area,
           case when x.from_area = x.to_area then 10
                else least(300, round(12 + extensions.st_distance(f.centroid, t.centroid)
                                          / 1000 * 3.4))::int end
    from (select v_id as from_area, a.id as to_area from public.areas a
          where a.city_code = v_city
          union
          select a.id, v_id from public.areas a where a.city_code = v_city) x
    join public.areas f on f.id = x.from_area
    join public.areas t on t.id = x.to_area
    on conflict (from_area, to_area) do nothing;
    get diagnostics v_added = row_count;
  else
    update public.areas a set name = v_name, centroid =
      extensions.st_setsrid(extensions.st_makepoint(v_lng, v_lat), 4326)::extensions.geography
    where a.id = v_old.id;
    v_id := v_old.id;
  end if;
  perform public.audit('staff', 'area_saved', 'area', v_id::text,
    jsonb_build_object(
      'before', case when v_old.id is not null then jsonb_build_object('name', v_old.name) end,
      'after', jsonb_build_object('name', v_name, 'lat', v_lat, 'lng', v_lng)));
  return jsonb_build_object('area_id', v_id, 'travel_added', v_added);
end $$;
grant execute on function public.admin_area_save(
  text, text, double precision, double precision, uuid) to authenticated;

-- [{"from_area_id", "to_area_id", "minutes", "both_ways"?}]; both_ways unless
-- it is false. All or nothing.
create function public.admin_travel_set(times jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_times jsonb := admin_travel_set.times;
  v_row jsonb;
  v_from uuid;
  v_to uuid;
  v_count int := 0;
  v_rows int;
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  if jsonb_typeof(v_times) is distinct from 'array'
     or jsonb_array_length(v_times) not between 1 and 5000 then
    raise exception using errcode = 'P0001', message = 'invalid_value',
      detail = 'Give between 1 and 5000 travel times.';
  end if;
  for v_row in select * from jsonb_array_elements(v_times) loop
    begin
      v_from := (v_row ->> 'from_area_id')::uuid;
      v_to := (v_row ->> 'to_area_id')::uuid;
    exception when others then
      v_from := null;
    end;
    if v_from is null or v_to is null or not public.json_int(v_row -> 'minutes', 0, 300)
       or not exists (select 1 from public.areas f
                      join public.areas t on t.city_code = f.city_code
                      where f.id = v_from and t.id = v_to) then
      raise exception using errcode = 'P0001', message = 'invalid_value',
        detail = 'Each needs two areas of one city and 0 to 300 minutes.';
    end if;
    insert into public.area_travel_minutes as m (from_area, to_area, minutes)
    select distinct x.f, x.t, (v_row ->> 'minutes')::int
    from (values (v_from, v_to),
                 (case when coalesce(v_row ->> 'both_ways', 'true') <> 'false' then v_to end,
                  v_from)) as x(f, t)
    where x.f is not null
    on conflict (from_area, to_area) do update
      set minutes = excluded.minutes, refreshed_at = now();
    get diagnostics v_rows = row_count;
    v_count := v_count + v_rows;
  end loop;
  perform public.audit('staff', 'travel_set', 'travel', 'batch',
    jsonb_build_object('after', jsonb_build_object('rows', v_count)));
  return jsonb_build_object('updated', v_count);
end $$;
grant execute on function public.admin_travel_set(jsonb) to authenticated;

---------------------------------------------------------------------------
-- Numbers (plan section 19). Test members never count.
---------------------------------------------------------------------------
create view public.kpi_members with (security_invoker = true) as
  select p.id, p.gender, p.city_code, p.onboarding_state,
    (select min(coalesce(v.completed_at, v.created_at)) from public.verifications v
     where v.user_id = p.id and v.status = 'passed') as verified_at,
    (select min(a.created_at) from public.audit_log a
     where a.action = 'profile_approve' and a.target_id = p.id::text) as approved_at,
    (select min(i.sent_at) from public.introductions i
     where p.id in (i.a_id, i.b_id)) as first_intro_at
  from public.profiles p
  where not p.is_test;

-- A member showed when the other said so; with nothing said, when they checked
-- in or wrote about the date themselves.
create function public.date_showed(p_date_id uuid, p_user_id uuid, p_said boolean)
returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(p_said,
    exists (select 1 from public.date_checkins c
            where c.date_id = p_date_id and c.user_id = p_user_id
              and c.answer in ('all_good', 'left'))
    or exists (select 1 from public.feedback f
               where f.date_id = p_date_id and f.user_id = p_user_id));
$$;

create view public.kpi_intros with (security_invoker = true) as
  select i.id, i.city_code, i.a_id, i.b_id, i.sent_at, i.mutual_at,
    d.id as date_id, d.status as date_status, d.confirmed_at, s.starts_at,
    coalesce(d.confirmed_at is not null or d.status in ('booked', 'completed', 'no_show'),
             false) as booked,
    coalesce(d.status in ('completed', 'no_show'), false) as over,
    coalesce(d.meet_again_both, false) as meet_again,
    case when d.status in ('completed', 'no_show') then
      public.date_showed(d.id, i.a_id, d.a_showed)
      and public.date_showed(d.id, i.b_id, d.b_showed) else false end as both_showed
  from public.introductions i
  join public.profiles a on a.id = i.a_id and not a.is_test
  join public.profiles b on b.id = i.b_id and not b.is_test
  left join public.dates d on d.intro_id = i.id
  left join public.venue_slots s on s.id = d.slot_id;

create function public.admin_metrics(
  city_code text default null, from_date date default null, to_date date default null
) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_city text := nullif(admin_metrics.city_code, '');
  v_to date := coalesce(admin_metrics.to_date, (now() at time zone 'Asia/Kolkata')::date);
  v_from date := coalesce(admin_metrics.from_date,
                          coalesce(admin_metrics.to_date,
                                   (now() at time zone 'Asia/Kolkata')::date) - 55);
  v_start timestamptz;
  v_end timestamptz;
  v_tiles jsonb;
  v_weeks jsonb;
  v_partners jsonb;
begin
  perform public.require_staff(null);
  if v_from > v_to or v_to - v_from > 400 then
    raise exception using errcode = 'P0001', message = 'invalid_value',
      detail = 'Choose a period of up to 400 days.';
  elsif v_city is not null
        and not exists (select 1 from public.cities c where c.code = v_city) then
    raise exception using errcode = 'P0001', message = 'invalid_value', detail = 'No such city.';
  end if;
  v_start := v_from::timestamp at time zone 'Asia/Kolkata';
  v_end := (v_to + 1)::timestamp at time zone 'Asia/Kolkata';

  with members as (
    select * from public.kpi_members m where v_city is null or m.city_code = v_city
  ),
  intros as (
    select * from public.kpi_intros i where v_city is null or i.city_code = v_city
  ),
  verified as (
    select * from members m
    where m.verified_at < v_end and m.onboarding_state not in ('banned', 'deleted')
  ),
  cohort as (
    select w.phone_e164 from public.waitlist w
    where w.created_at >= v_start and w.created_at < v_end
      and not public.is_test_phone(w.phone_e164)
      and (v_city is null or w.city_code = v_city)
  ),
  held as (
    select * from intros i where i.over and i.starts_at >= v_start and i.starts_at < v_end
  ),
  men as (
    select distinct m.id from members m
    join intros i on m.id in (i.a_id, i.b_id)
    where m.gender = 'man' and i.mutual_at >= v_start and i.mutual_at < v_end
  ),
  meetups as (
    select e.id, e.starts_at from public.events e
    where e.partner_id is not null and e.approved_at is not null and e.cancelled_at is null
      and not e.is_test and e.starts_at >= v_start and e.starts_at < v_end
      and (v_city is null or e.city_code = v_city)
  ),
  brought as (
    select distinct pm.user_id from meetups e
    join public.partner_codes c on c.event_id = e.id
    join public.partner_members pm on pm.code = c.code
    join members m on m.id = pm.user_id
    where m.verified_at <= e.starts_at + interval '14 days'
  ),
  waits as (
    select extract(epoch from m.first_intro_at - m.approved_at) / 86400 as days
    from members m
    where m.approved_at >= v_start and m.approved_at < v_end
      and m.first_intro_at >= m.approved_at
  ),
  tiles(ord, key, kind, n, d, target) as (
    select 1, 'women_share', 'ratio',
      (select count(*) from verified where gender = 'woman')::numeric,
      (select count(*) from verified)::numeric, 0.40::numeric
    union all select 2, 'waitlist_to_verified', 'ratio',
      (select count(*) from cohort w where exists (
         select 1 from public.private_details pd join members m on m.id = pd.user_id
         where pd.phone_e164 = w.phone_e164 and m.verified_at is not null)),
      (select count(*) from cohort), 0.50
    union all select 3, 'mutual_rate', 'ratio',
      (select count(*) from intros where sent_at >= v_start and sent_at < v_end
         and mutual_at is not null),
      (select count(*) from intros where sent_at >= v_start and sent_at < v_end), 0.30
    union all select 4, 'booked_rate', 'ratio',
      (select count(*) from intros where mutual_at >= v_start and mutual_at < v_end
         and booked),
      (select count(*) from intros where mutual_at >= v_start and mutual_at < v_end), 0.40
    union all select 5, 'show_up_rate', 'ratio',
      (select count(*) from held where both_showed), (select count(*) from held), 0.90
    union all select 6, 'meet_again_rate', 'ratio',
      (select count(*) from held where date_status = 'completed' and meet_again),
      (select count(*) from held where date_status = 'completed'), null
    union all select 7, 'paying_men', 'ratio',
      (select count(*) from men m where exists (
         select 1 from public.payments y where y.user_id = m.id and y.purpose = 'date_pass'
           and y.status in ('captured', 'refunded', 'partially_refunded')
           and y.created_at < v_end)),
      (select count(*) from men), null
    union all select 8, 'verified_per_event', 'ratio',
      (select count(*) from brought), (select count(*) from meetups), 10
    union all select 9, 'days_to_first_intro', 'median',
      (select round(percentile_cont(0.5) within group (order by days)::numeric, 2)
       from waits),
      (select count(*) from waits), 10
    union all select 10, 'dates_booked', 'count',
      (select count(*) from intros where confirmed_at >= v_start and confirmed_at < v_end),
      null, null
    union all select 11, 'passes_sold', 'count',
      (select count(*) from public.payments y join members m on m.id = y.user_id
       where y.purpose = 'date_pass'
         and y.status in ('captured', 'refunded', 'partially_refunded')
         and y.created_at >= v_start and y.created_at < v_end),
      null, null
  )
  select jsonb_agg(jsonb_build_object(
      'key', t.key,
      'value', case t.kind
        when 'ratio' then case when t.d > 0 then round(t.n / t.d, 4) end
        else t.n end,
      'numerator', t.n, 'denominator', t.d, 'target', t.target) order by t.ord)
  into v_tiles from tiles t;

  -- Each week's introductions, followed to where they got.
  select jsonb_agg(jsonb_build_object('week', w.week,
      'sent', c.sent, 'mutual', c.mutual, 'booked', c.booked, 'completed', c.completed,
      'both_showed', c.both_showed, 'meet_again', c.meet_again) order by w.week)
  into v_weeks
  from (select g::date as week
        from generate_series(date_trunc('week', v_from::timestamp), v_to::timestamp,
                             interval '7 days') g) w
  cross join lateral (
    select count(*) as sent,
           count(*) filter (where i.mutual_at is not null) as mutual,
           count(*) filter (where i.booked) as booked,
           count(*) filter (where i.date_status = 'completed') as completed,
           count(*) filter (where i.both_showed) as both_showed,
           count(*) filter (where i.meet_again) as meet_again
    from public.kpi_intros i
    where (v_city is null or i.city_code = v_city)
      and i.sent_at >= greatest(w.week::timestamp at time zone 'Asia/Kolkata', v_start)
      and i.sent_at < least((w.week + 7)::timestamp at time zone 'Asia/Kolkata', v_end)) c;

  select coalesce(jsonb_agg(jsonb_build_object(
      'partner_id', p.id, 'name', p.name, 'city_code', p.city_code,
      'events', (select count(*) from public.events e
                 where e.partner_id = p.id and e.approved_at is not null
                   and e.cancelled_at is null and not e.is_test
                   and e.starts_at >= v_start and e.starts_at < v_end),
      'members_brought', (select count(*) from public.partner_members pm
                          join public.kpi_members m on m.id = pm.user_id
                          where pm.partner_id = p.id and pm.attributed_at >= v_start
                            and pm.attributed_at < v_end),
      'verified', (select count(*) from public.partner_members pm
                   join public.kpi_members m on m.id = pm.user_id
                   where pm.partner_id = p.id and m.verified_at >= v_start
                     and m.verified_at < v_end),
      'passes', (select count(*) from (
                   select l.payment_id from public.partner_ledger l
                   where l.partner_id = p.id and l.payment_id is not null
                   group by l.payment_id
                   having sum(l.amount_paise) > 0 and min(l.created_at) >= v_start
                      and min(l.created_at) < v_end) x),
      'share_paise', (select coalesce(sum(l.amount_paise), 0) from public.partner_ledger l
                      where l.partner_id = p.id and l.created_at >= v_start
                        and l.created_at < v_end)) order by p.name, p.id), '[]'::jsonb)
  into v_partners
  from public.partners p
  where v_city is null or p.city_code = v_city;

  return jsonb_build_object('from_date', v_from, 'to_date', v_to, 'city_code', v_city,
    'tiles', v_tiles, 'weeks', coalesce(v_weeks, '[]'::jsonb), 'partners', v_partners);
end $$;
grant execute on function public.admin_metrics(text, date, date) to authenticated;

---------------------------------------------------------------------------
-- Health: every five minutes, what is wrong becomes an alert, and what is
-- right again closes it
---------------------------------------------------------------------------
-- The machine the stack runs on, as `mila` on the host last saw it.
create table public.host_health (
  only_row boolean primary key default true check (only_row),
  disk_used_percent smallint not null check (disk_used_percent between 0 and 100),
  last_backup_at timestamptz,
  reported_at timestamptz not null default now()
);
alter table public.host_health enable row level security;  -- functions only

create function public.report_host_health(
  disk_used_percent int, last_backup_at timestamptz default null
) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  insert into public.host_health (disk_used_percent, last_backup_at)
  values (report_host_health.disk_used_percent, report_host_health.last_backup_at)
  on conflict (only_row) do update set
    disk_used_percent = excluded.disk_used_percent,
    last_backup_at = coalesce(excluded.last_backup_at, public.host_health.last_backup_at),
    reported_at = now();
end $$;
grant execute on function public.report_host_health(int, timestamptz) to service_role;

-- How long a job may go without running before that is news. Null: not judged.
create function public.cron_max_gap(p_schedule text) returns interval
language sql immutable set search_path = '' as $$
  select case
    when p_schedule ~ '^[0-9]+ seconds?$' or p_schedule = '* * * * *' then interval '10 minutes'
    when p_schedule ~ '^\*/[0-9]+ \* \* \* \*$' then
      greatest(substring(p_schedule from '^\*/([0-9]+)')::int * 3, 10) * interval '1 minute'
    when p_schedule ~ '^[0-9]+ \* \* \* \*$' then interval '3 hours'
    when p_schedule ~ '^[0-9]+ [0-9]+ \* \* \*$' then interval '27 hours'
    when p_schedule ~ '^[0-9]+ [0-9]+ \* \* [0-9]$' then interval '8 days'
  end;
$$;

create function public.health_flag(
  p_key text, p_bad boolean, p_severity text, p_text text, p_context jsonb default '{}'
) returns text
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(p_bad, false) then
    perform public.raise_alert(split_part(p_key, ':', 1), p_severity, 'health:' || p_key,
      p_text, p_context);
    return p_key;
  end if;
  perform public.resolve_alert('health:' || p_key);
  return null;
end $$;

create function public.health_watch(p_now timestamptz default now()) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_bad text[] := array[]::text[];
  v_job record;
  v_city record;
  v_host public.host_health;
  v_n int;
  v_total int;
  v_profiles int;
  v_content int;
  v_calls int;
begin
  for v_job in
    select j.jobname, j.schedule, last.status, ran.start_time
    from cron.job j
    left join (select distinct on (d.jobid) d.jobid, d.status from cron.job_run_details d
               where d.status in ('succeeded', 'failed')
               order by d.jobid, d.start_time desc) last on last.jobid = j.jobid
    left join (select d.jobid, max(d.start_time) as start_time from cron.job_run_details d
               group by d.jobid) ran on ran.jobid = j.jobid
    where j.active and j.jobname is not null
  loop
    v_bad := v_bad || public.health_flag('cron_failed:' || v_job.jobname,
      v_job.status = 'failed', 'warn',
      format('The scheduled job %s failed on its last run.', v_job.jobname));
    v_bad := v_bad || public.health_flag('cron_stale:' || v_job.jobname,
      v_job.start_time < p_now - public.cron_max_gap(v_job.schedule), 'warn',
      format('The scheduled job %s has not run when it should have.', v_job.jobname));
  end loop;

  select count(*) into v_n from net._http_response r
  where r.created > p_now - interval '15 minutes'
    and (r.status_code >= 500 or r.error_msg is not null or r.timed_out);
  v_bad := v_bad || public.health_flag('edge_errors', v_n >= 3, 'warn',
    format('%s scheduled calls to the functions failed in the last 15 minutes.', v_n));

  select count(*) into v_n from public.notifications n
  where n.sent_at is null and n.channel <> 'in_app'
    and coalesce(n.next_attempt_at, n.scheduled_for) < p_now - interval '10 minutes';
  v_bad := v_bad || public.health_flag('outbox_stuck', v_n > 0, 'p0',
    format('%s messages have waited more than 10 minutes to be sent.', v_n));

  select count(*) into v_n from public.payments y
  join public.dates d on d.id = y.date_id and d.status = 'pending_payment'
  where y.purpose = 'date_pass' and y.status = 'captured'
    and y.updated_at < p_now - interval '10 minutes'
    and not exists (select 1 from public.refunds r
                    where r.payment_id = y.id and r.status <> 'failed');
  v_bad := v_bad || public.health_flag('captured_not_booked', v_n > 0, 'p0',
    format('%s payments were taken but the date is not booked.', v_n));

  select count(*) filter (where not s.ok), count(*) into v_n, v_total
  from public.sms_sends s where s.created_at > p_now - interval '1 hour';
  v_bad := v_bad || public.health_flag('otp_failures',
    v_total >= 5 and v_n::numeric / greatest(v_total, 1) >= 0.3, 'p0',
    format('%s of %s sign-in codes failed to send in the last hour.', v_n, v_total));

  for v_city in
    select c.code, c.name, c.weekly_matching_open,
      (select coalesce(sum(s.capacity - s.booked), 0) from public.venue_slots s
       join public.venues v on v.id = s.venue_id and v.is_active and v.city_code = c.code
       where s.cancelled_at is null and s.starts_at > p_now + interval '24 hours'
         and s.starts_at < p_now + interval '7 days') as free
    from public.cities c
  loop
    v_bad := v_bad || public.health_flag('slots_low:' || v_city.code,
      v_city.weekly_matching_open and v_city.free < 10, 'warn',
      format('%s has %s free places at cafes in the coming week.', v_city.name, v_city.free),
      jsonb_build_object('city_code', v_city.code));
  end loop;

  select count(*) into v_profiles from public.profiles p
  where p.onboarding_state = 'profile_submitted' and not p.is_test
    and p.profile_submitted_at < p_now - interval '24 hours';
  select count(*) into v_content from public.moderation_queue m
  where m.status = 'pending' and m.created_at < p_now - interval '24 hours';
  select count(*) into v_calls from public.verifications v
  join public.profiles p on p.id = v.user_id and not p.is_test
  where v.status = 'pending' and v.step = 'call'
    and coalesce(v.selfie_at, v.created_at) < p_now - interval '24 hours';
  v_bad := v_bad || public.health_flag('review_late',
    v_profiles + v_content + v_calls > 0, 'warn',
    format('Waiting over a day: %s profiles, %s flagged items, %s identity calls.',
           v_profiles, v_content, v_calls));

  select count(*) into v_n from public.profiles p
  where p.onboarding_state = 'deleted' and p.erase_after < p_now - interval '48 hours'
    and not public.erasure_is_held(p.id);
  v_bad := v_bad || public.health_flag('erasure_late', v_n > 0, 'warn',
    format('%s deleted accounts are more than two days past their erasure.', v_n));

  select * into v_host from public.host_health;
  v_bad := v_bad || public.health_flag('disk_full', v_host.disk_used_percent >= 85,
    case when v_host.disk_used_percent >= 95 then 'p0' else 'warn' end,
    format('The disk is %s percent full.', v_host.disk_used_percent));
  v_bad := v_bad || public.health_flag('backup_old',
    v_host.reported_at is not null
    and coalesce(v_host.last_backup_at, '-infinity') < p_now - interval '26 hours', 'p0',
    'No backup has finished in the last day.');
  v_bad := v_bad || public.health_flag('host_silent',
    v_host.reported_at < p_now - interval '1 hour', 'warn',
    'The host has not reported its disk and backups for over an hour.');

  return jsonb_build_object('raised', to_jsonb(array_remove(v_bad, null)));
end $$;
grant execute on function public.health_watch(timestamptz) to service_role;

---------------------------------------------------------------------------
-- Money notices keep what happened, not who paid how
---------------------------------------------------------------------------
create function public.without_payer(p_value jsonb) returns jsonb
language plpgsql stable set search_path = '' as $$
begin
  case jsonb_typeof(p_value)
    when 'object' then
      return coalesce((
        select jsonb_object_agg(x.key, public.without_payer(x.value))
        from jsonb_each(p_value) x
        where x.key not in ('contact', 'email', 'vpa', 'card', 'card_id', 'bank', 'wallet',
                            'customer_id', 'token_id', 'acquirer_data', 'upi',
                            'bank_account')), '{}'::jsonb);
    when 'array' then
      return coalesce((select jsonb_agg(public.without_payer(e))
                       from jsonb_array_elements(p_value) e), '[]'::jsonb);
    else
      return p_value;
  end case;
end $$;

create function public.payment_events_minimise() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.payload := public.without_payer(new.payload);
  return new;
end $$;
create trigger payment_events_minimise before insert or update of payload
  on public.payment_events for each row execute function public.payment_events_minimise();

update public.payment_events set payload = payload;

---------------------------------------------------------------------------
-- What is kept for how long
---------------------------------------------------------------------------
create function public.retention_sweep(p_now timestamptz default now()) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_out jsonb := '{}'::jsonb;
  v_n int;
begin
  delete from public.notifications n where n.scheduled_for < p_now - interval '90 days';
  get diagnostics v_n = row_count;
  v_out := v_out || jsonb_build_object('notifications', v_n);

  delete from public.support_requests s
  where s.status = 'closed' and s.closed_at < p_now - interval '365 days';
  get diagnostics v_n = row_count;
  v_out := v_out || jsonb_build_object('support_requests', v_n);

  -- A row whose file is still to be removed stays until it has been.
  delete from public.data_requests d
  where d.status in ('done', 'failed') and d.file_path is null
    and d.requested_at < p_now - interval '365 days';
  get diagnostics v_n = row_count;
  v_out := v_out || jsonb_build_object('data_requests', v_n);

  delete from public.waitlist w
  where w.admitted_at < p_now - interval '365 days'
    and not exists (select 1 from public.private_details d where d.phone_e164 = w.phone_e164);
  get diagnostics v_n = row_count;
  v_out := v_out || jsonb_build_object('waitlist', v_n);

  delete from public.devices d where d.last_seen_at < p_now - interval '270 days';
  get diagnostics v_n = row_count;
  v_out := v_out || jsonb_build_object('devices', v_n);

  delete from public.pair_scores s using public.match_runs r
  where r.id = s.run_id and r.started_at < p_now - interval '180 days';
  get diagnostics v_n = row_count;
  v_out := v_out || jsonb_build_object('pair_scores', v_n);

  delete from public.match_run_pool s using public.match_runs r
  where r.id = s.run_id and r.started_at < p_now - interval '180 days';
  get diagnostics v_n = row_count;
  v_out := v_out || jsonb_build_object('match_run_pool', v_n);

  -- The photo-mismatch decisions are what new complaints are counted from.
  delete from public.moderation_queue q
  where q.status <> 'pending' and q.decided_at < p_now - interval '365 days'
    and q.reason is distinct from 'did_not_match_photos';
  get diagnostics v_n = row_count;
  v_out := v_out || jsonb_build_object('moderation_queue', v_n);

  delete from public.ops_alerts a where a.resolved_at < p_now - interval '180 days';
  get diagnostics v_n = row_count;
  v_out := v_out || jsonb_build_object('ops_alerts', v_n);

  delete from public.access_changes a where a.done_at < p_now - interval '90 days';
  get diagnostics v_n = row_count;
  v_out := v_out || jsonb_build_object('access_changes', v_n);

  delete from public.share_links s where s.expires_at < p_now - interval '30 days';
  get diagnostics v_n = row_count;
  v_out := v_out || jsonb_build_object('share_links', v_n);

  delete from public.erased_blocks b where b.expires_at < p_now;
  get diagnostics v_n = row_count;
  v_out := v_out || jsonb_build_object('erased_blocks', v_n);
  return v_out;
end $$;
grant execute on function public.retention_sweep(timestamptz) to service_role;

select cron.schedule('health-watch', '*/5 * * * *', 'select public.health_watch()');
select cron.schedule('retention-sweep', '23 2 * * *', 'select public.retention_sweep()');
