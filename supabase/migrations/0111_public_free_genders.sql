-- The website has to say who is not charged, so visitors can read the setting.
-- Otherwise as in 0024.

create or replace function public.get_public_config() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'maintenance', public.cfg('maintenance'),
    'maintenance_message', public.cfg('maintenance_message'),
    'min_app_version', public.cfg('min_app_version'),
    'store_url', public.cfg('store_url'),
    'min_join_age', public.cfg('min_join_age'),
    'consent_notice_version', public.cfg('consent_notice_version'),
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
