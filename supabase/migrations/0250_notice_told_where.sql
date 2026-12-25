-- The API's role loads safeupdate, which refuses a write with no WHERE. The
-- record of what the notice had told had one, so no setting the notice speaks
-- of could be saved from the staff pages.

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
  update public.notice_told set facts = v_now where only_row;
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
