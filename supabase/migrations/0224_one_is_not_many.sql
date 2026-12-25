-- "Waiting over a day: 1 identity calls."

-- As before (0182).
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
    format('Waiting over a day: %s %s, %s flagged %s.',
      v_profiles, case when v_profiles = 1 then 'profile' else 'profiles' end,
      v_content, case when v_content = 1 then 'item' else 'items' end));
  v_bad := v_bad || public.health_flag('calls_late',
    v_calls > 0, 'warn',
    format('Waiting over a day: %s identity %s.',
      v_calls, case when v_calls = 1 then 'call' else 'calls' end));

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
