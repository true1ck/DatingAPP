-- Acknowledging an alert tells everyone else that someone has it. The read-only
-- role could do that, also to "a P1 report is waiting". Now an alert is taken
-- only by someone whose role can act on it.

create or replace function public.admin_ack_alert(alert_id uuid)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_staff uuid := public.require_staff(null);
  v_alert public.ops_alerts;
begin
  select * into v_alert from public.ops_alerts a where a.id = admin_ack_alert.alert_id;
  if v_alert.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such alert.';
  end if;
  perform public.require_staff(case
    when v_alert.severity = 'p0' or v_alert.kind in ('report_p0', 'report_p1', 'chat_scam',
        'checkin_missed', 'checkin_help', 'reported_has_dates')
      then array['owner', 'safety']::public.staff_role[]
    when v_alert.kind = 'support_safety'
      then array['owner', 'safety', 'support']::public.staff_role[]
    -- Everyone but the analyst, who only reads.
    else array['owner', 'reviewer', 'safety', 'support']::public.staff_role[]
  end);
  update public.ops_alerts a
  set acked_by = v_staff, acked_at = now(), next_send_at = null
  where a.id = admin_ack_alert.alert_id and a.acked_at is null;
  if found then
    perform public.audit('staff', 'alert_acked', 'ops_alert', alert_id::text);
  end if;
end $$;
