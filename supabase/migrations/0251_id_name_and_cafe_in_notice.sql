-- The notice left out that the name on the ID is kept, and that the café booked
-- is told who is coming; the line about email did not say it goes to cafés
-- too. New words, so everyone is asked again. The privacy page also gets the
-- date its text last changed.

-- The words apps and the website carry. A change of words replaces this and
-- moves `consent_notice_version` on.
create function public.notice_words_version() returns text
language sql immutable set search_path = '' as $$
  select 'v3'::text;
$$;

CREATE OR REPLACE FUNCTION public.data_handling()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
                then 'Email: Resend, outside India. It carries our email to you, if we have your '
                || 'address, and to the café you book.' end),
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
$function$;

alter table public.notice_told add column changed_at timestamptz not null default now();

CREATE OR REPLACE FUNCTION public.notice_follows_settings()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  update public.notice_told set facts = v_now, changed_at = now() where only_row;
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
end $function$;

CREATE OR REPLACE FUNCTION public.get_public_config()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'maintenance', public.cfg('maintenance'),
    'maintenance_message', public.cfg('maintenance_message'),
    'min_app_version', public.cfg('min_app_version'),
    'store_url', public.cfg('store_url'),
    'min_join_age', public.cfg('min_join_age'),
    'consent_notice_version', public.cfg('consent_notice_version'),
    'notice_words_version', public.notice_words_version(),
    'notice_changed_on', (
      select to_char(greatest(c.updated_at, t.changed_at) at time zone 'Asia/Kolkata', 'YYYY-MM-DD')
      from public.app_config c, public.notice_told t
      where c.key = 'consent_notice_version'),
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
$function$;

update public.notice_told set facts = public.data_handling(), changed_at = now() where only_row;
update public.app_config set value = to_jsonb(public.next_notice_version(value #>> '{}'))
where key = 'consent_notice_version';
