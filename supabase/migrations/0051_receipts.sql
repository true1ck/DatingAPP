-- A receipt that can be kept: what was paid for, when and how, and who sold it.

---------------------------------------------------------------------------
-- Who sells. The same two facts the website's legal pages are built with.
---------------------------------------------------------------------------
insert into public.app_config (key, value, is_public, description) values
  ('legal_entity_name', '""', false,
   'Legal name of the business that sells date passes, shown on receipts.'),
  ('legal_entity_address', '""', false, 'Registered address, shown on receipts.')
on conflict (key) do nothing;

-- 0027's, with the two settings above.
create or replace function public.config_problem(p_key text, p_value jsonb) returns text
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
end $$;

---------------------------------------------------------------------------
-- The seller and the tax as they were when the money was taken: registering
-- later must not turn an old receipt into a tax invoice.
---------------------------------------------------------------------------
alter table public.payments add column receipt_seller jsonb;

create function public.receipt_seller_now() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'name', coalesce(public.cfg('legal_entity_name') #>> '{}', ''),
    'address', coalesce(public.cfg('legal_entity_address') #>> '{}', ''),
    'gstin', coalesce(public.cfg('gstin') #>> '{}', ''),
    'gst_rate_bps', coalesce((public.cfg('gst_rate_bps') #>> '{}')::int, 0));
$$;

create function public.payments_receipt_snapshot() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.invoice_number is not null and new.receipt_seller is null then
    new.receipt_seller := public.receipt_seller_now();
  end if;
  return new;
end $$;
create trigger payments_receipt_snapshot
  before insert or update of invoice_number on public.payments
  for each row execute function public.payments_receipt_snapshot();

---------------------------------------------------------------------------
-- One receipt, for the member who paid. Open in any account state: a
-- suspended member is owed their receipts too.
---------------------------------------------------------------------------
create function public.get_receipt(payment_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_row public.payments;
  v_seller jsonb;
  v_now jsonb := public.receipt_seller_now();
  v_gstin text;
  v_rate int;
  v_taxable bigint;
  v_when bigint;
begin
  select * into v_row from public.payments p
  where p.id = get_receipt.payment_id and p.user_id = auth.uid()
    and p.invoice_number is not null;
  if not found then
    raise exception 'not_found' using errcode = 'P0001',
      detail = 'There is no receipt to show.';
  end if;
  v_seller := coalesce(v_row.receipt_seller, '{}'::jsonb);
  v_gstin := coalesce(v_seller ->> 'gstin', '');
  v_rate := coalesce((v_seller ->> 'gst_rate_bps')::int, 0);
  if v_gstin <> '' then
    v_taxable := round(v_row.amount_paise * 10000.0 / (10000 + v_rate));
  end if;
  -- Razorpay's own time of the payment, in seconds.
  if v_row.raw ->> 'created_at' ~ '^[0-9]{1,12}$' then
    v_when := (v_row.raw ->> 'created_at')::bigint;
  end if;
  return jsonb_build_object(
    'payment_id', v_row.id,
    'receipt_number', v_row.invoice_number,
    'tax_invoice', v_gstin <> '',
    'paid_at', coalesce(to_timestamp(v_when), v_row.created_at),
    'amount_paise', v_row.amount_paise,
    'currency', 'INR',
    'status', v_row.status,
    'method', v_row.raw ->> 'method',
    'reference', v_row.razorpay_payment_id,
    'purpose', v_row.purpose,
    -- The café and time paid for; nothing about the other person.
    'starts_at', coalesce(
      (select s.starts_at from public.venue_slots s where s.id = v_row.slot_id),
      (select e.starts_at from public.events e where e.id = v_row.event_id)),
    'venue', (select public.venue_json(s.venue_id) from public.venue_slots s
              where s.id = v_row.slot_id),
    'event_title', (select e.title from public.events e where e.id = v_row.event_id),
    'seller', jsonb_build_object(
      'name', coalesce(nullif(v_seller ->> 'name', ''), v_now ->> 'name'),
      'address', coalesce(nullif(v_seller ->> 'address', ''), v_now ->> 'address'),
      'gstin', v_gstin),
    'gst_rate_bps', case when v_gstin <> '' then v_rate end,
    'taxable_paise', v_taxable,
    'gst_paise', v_row.amount_paise - v_taxable,
    'refunds', coalesce((
      select jsonb_agg(jsonb_build_object('amount_paise', r.amount_paise,
               'status', r.status, 'at', r.created_at) order by r.created_at, r.id)
      from public.refunds r where r.payment_id = v_row.id), '[]'::jsonb));
end $$;
grant execute on function public.get_receipt(uuid) to authenticated;
