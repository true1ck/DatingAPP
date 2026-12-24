-- Alerts go to who can act on them, and say what is so.
--
-- * "Waiting over a day" counted identity calls with the reviewers' queues, so
--   the reviewer, who cannot make calls, was offered it and safety was not.
-- * The alert after the drop was due still read as though it were to come.
-- * Settings were named by their keys.

-- As before (0181).
create or replace function public.alert_roles(p_kind text, p_severity text)
returns public.staff_role[]
language sql immutable set search_path = '' as $$
  select case
    when p_kind in ('report_p0', 'report_p1', 'chat_scam', 'checkin_missed', 'checkin_help',
                    'reported_has_dates', 'late_refund', 'erasure_held')
      then array['owner', 'safety']
    when p_kind = 'support_safety' then array['owner', 'safety', 'support']
    -- Identity calls are made by safety staff.
    when p_kind = 'calls_late' then array['owner', 'safety']
    when p_kind in ('match_run_failed', 'match_run_missing', 'match_run_slow',
                    'drop_run_missing', 'drop_not_sent', 'drop_unreviewed', 'review_late',
                    'cafe_event_clash')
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

-- As before (0120), with late identity calls on their own.
CREATE OR REPLACE FUNCTION public.health_watch(p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  from public.sms_sends s where s.created_at > p_now - interval '1 hour' and not s.held;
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
      -- One warning a city: the sharper one from `check_slot_supply` stands alone.
      v_city.weekly_matching_open and v_city.free < 10 and not exists (
        select 1 from public.ops_alerts a
        where a.dedupe_key = 'slots_low:' || v_city.code and a.resolved_at is null), 'warn',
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
  -- Two kinds, as different people can act on them.
  v_bad := v_bad || public.health_flag('review_late',
    v_profiles + v_content > 0, 'warn',
    format('Waiting over a day: %s profiles, %s flagged items.', v_profiles, v_content));
  v_bad := v_bad || public.health_flag('calls_late',
    v_calls > 0, 'warn',
    format('Waiting over a day: %s identity calls.', v_calls));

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
end $function$;

-- As before (0145), saying when the drop is already overdue.
create or replace function public.drop_watch(p_now timestamptz default now()) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_today date := (p_now at time zone 'Asia/Kolkata')::date;
  v_weekday int := (public.cfg('drop_weekday') #>> '{}')::int;
  v_date date;
  v_at timestamptz;
  v_late boolean;
  v_city record;
  v_runs int;
  v_unsent int;
  v_unreviewed int;
begin
  foreach v_date in array array[v_today, v_today + 1] loop
    continue when extract(isodow from v_date)::int <> v_weekday;
    v_at := public.drop_at(v_date);
    if p_now >= v_at - interval '60 minutes' and p_now < v_at - interval '30 minutes' then
      v_late := false;
    elsif p_now >= v_at + interval '10 minutes' and p_now < v_at + interval '40 minutes' then
      v_late := true;
    else
      continue;
    end if;

    for v_city in
      select c.code, c.name, c.require_pair_review from public.cities c
      where c.weekly_matching_open and not public.drop_week_taken(c.code, v_date)
      order by c.code
    loop
      select count(*) filter (where r.status <> 'failed'),
             count(*) filter (where r.status in ('running', 'proposed', 'approved'))
        into v_runs, v_unsent
      from public.match_runs r
      where r.city_code = v_city.code and r.kind in ('weekly', 'manual')
        and r.week_start = v_date and coalesce(r.params ->> 'test', '') <> 'true';

      if v_runs = 0 and v_late then
        -- Its own notice, in place of the earlier one, which may have been taken.
        perform public.resolve_alert(format('drop_run_missing:%s:%s', v_city.code, v_date));
        perform public.raise_alert('drop_run_missing', 'warn',
          format('drop_run_missing:%s:%s:late', v_city.code, v_date),
          format('The %s drop was due %s IST and has not gone: there is no matching run. '
                 || 'Run it now.', v_city.name, public.format_when(v_at)),
          jsonb_build_object('city_code', v_city.code, 'week_start', v_date));
      elsif v_runs = 0 then
        perform public.raise_alert('drop_run_missing', 'warn',
          format('drop_run_missing:%s:%s', v_city.code, v_date),
          format('No matching run for %s yet. The drop is due %s IST.',
                 v_city.name, public.format_when(v_at)),
          jsonb_build_object('city_code', v_city.code, 'week_start', v_date));
      elsif v_late and v_unsent > 0 then
        perform public.raise_alert('drop_not_sent', 'warn',
          format('drop_not_sent:%s:%s', v_city.code, v_date),
          format('The %s drop has not been sent. Send it from the matching page.', v_city.name),
          jsonb_build_object('city_code', v_city.code, 'week_start', v_date));
      elsif not v_late and v_city.require_pair_review then
        select count(*) into v_unreviewed
        from public.introductions i join public.match_runs r on r.id = i.run_id
        where r.city_code = v_city.code and r.week_start = v_date and i.status = 'proposed'
          and coalesce(r.params ->> 'test', '') <> 'true';
        if v_unreviewed > 0 then
          perform public.raise_alert('drop_unreviewed', 'warn',
            format('drop_unreviewed:%s:%s', v_city.code, v_date),
            format('%s pairs in %s are not reviewed. They are held %s IST.', v_unreviewed,
                   v_city.name, public.format_when(v_at - interval '30 minutes')),
            jsonb_build_object('city_code', v_city.code, 'week_start', v_date,
                               'pairs', v_unreviewed));
        end if;
      end if;
    end loop;
  end loop;
end $$;

-- The settings by the names the Settings page gives them, wherever an alert is
-- raised from.
create function public.ops_alerts_in_words() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.text := replace(replace(new.text,
    'sms_ip_hourly_cap', 'the "SMS IP hourly cap" setting'),
    'sms_daily_cap', 'the "SMS daily cap" setting');
  return new;
end $$;
create trigger ops_alerts_in_words before insert on public.ops_alerts
  for each row execute function public.ops_alerts_in_words();
