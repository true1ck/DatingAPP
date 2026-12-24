-- Acknowledging stops the resends and tells the others it is in hand, so it is
-- for those who can open the thing behind the alert: support could take a
-- missing matching run, a reviewer the café times. The website asks the same
-- (apps/web/lib/admin/overview.ts).

create function public.alert_roles(p_kind text, p_severity text)
returns public.staff_role[]
language sql immutable set search_path = '' as $$
  select case
    when p_kind in ('report_p0', 'report_p1', 'chat_scam', 'checkin_missed', 'checkin_help',
                    'reported_has_dates', 'late_refund', 'erasure_held')
      then array['owner', 'safety']
    when p_kind = 'support_safety' then array['owner', 'safety', 'support']
    when p_kind in ('match_run_failed', 'match_run_missing', 'match_run_slow',
                    'drop_run_missing', 'drop_not_sent', 'drop_unreviewed', 'review_late')
      then array['owner', 'reviewer']
    when p_kind in ('captured_not_booked', 'payment_unknown', 'payment_amount_mismatch',
                    'payment_event_failed', 'refund_failed', 'refund_mismatch',
                    'refund_retrying', 'refund_stuck', 'export_failed', 'erasure_late')
      then array['owner', 'support']
    -- Venues, partners, settings, staff and the server: the owner's pages.
    when p_kind in ('slots_low', 'slots_none', 'cafe_cannot_host', 'cafe_not_told',
                    'partner_held', 'payments_keys_missing', 'push_auth_failed', 'mfa_locked',
                    'access_change', 'cron_failed', 'cron_stale', 'edge_errors',
                    'outbox_stuck', 'otp_failures', 'disk_full', 'backup_old', 'host_silent',
                    'host')
      or p_kind like 'sms\_%'
      then array['owner']
    -- One not listed that rings: whoever is on call.
    when p_severity = 'p0' then array['owner', 'safety']
    else array['owner']
  end::public.staff_role[];
$$;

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
  perform public.require_staff(public.alert_roles(v_alert.kind, v_alert.severity));
  update public.ops_alerts a
  set acked_by = v_staff, acked_at = now(), next_send_at = null
  where a.id = admin_ack_alert.alert_id and a.acked_at is null;
  if found then
    perform public.audit('staff', 'alert_acked', 'ops_alert', alert_id::text);
  end if;
end $$;
