-- Asking for a sign-in code says nothing about the number asked about.
--
-- Every request is counted the same way, whoever it names: against the number,
-- the network address and the day. Nothing that can refuse a request, or change
-- what a later one is told, depends on whether the number has an account or is
-- blocked. What differs is only whether a text goes to that number, which the
-- one asking can't see: a blocked number gets none, and once new numbers have
-- used their part of the day, neither does a number without an account.

alter table public.sms_sends
  add column number_hash text,
  -- Counted like any other, with no text to go out.
  add column held boolean not null default false;
create index sms_sends_number_idx on public.sms_sends (number_hash, created_at);
comment on table public.sms_sends is
  'One row per request for a sign-in code, texted or not. Numbers and addresses are keyed '
  'hashes. Two days.';

drop function public.sms_reserve(text, text, uuid);

-- Counts one request for a code: {"id", "send"} or {"refused": why}. The
-- refusals, and their order, are the same for every number.
create function public.sms_reserve(
  p_provider text, p_ip_hash text default null, p_user_id uuid default null,
  p_number_hash text default null, p_silent boolean default false
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_cap int := coalesce((public.cfg('sms_daily_cap') #>> '{}')::int, 500);
  v_ip_cap int := coalesce((public.cfg('sms_ip_hourly_cap') #>> '{}')::int, 100);
  v_share int := coalesce((public.cfg('sms_member_share_percent') #>> '{}')::int, 30);
  -- After this many requests in a day, a number without an account gets no text.
  -- Members' requests count towards it too: if only new numbers' did, whether
  -- it had filled would tell the two apart.
  v_open int := v_cap * (100 - v_share) / 100;
  -- And after this many nobody may ask. Well above the cap, because a request
  -- that sends nothing costs an attacker nothing and must not shut members out.
  v_ceiling int := v_cap * 2;
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_member boolean;
  v_held boolean;
  v_asked int;
  v_texts int;
  v_from_ip int := 0;
  v_id uuid;
begin
  v_member := exists (
    select 1 from auth.users u where u.id = p_user_id and u.phone_confirmed_at is not null);
  perform pg_advisory_xact_lock(hashtextextended('sms_reserve', 0));

  if p_number_hash is not null then
    -- Auth waits 30 seconds between two codes for an account. A number without
    -- one is held to the same, so that both are counted alike.
    if exists (select 1 from public.sms_sends s where s.number_hash = p_number_hash
                 and s.created_at > now() - interval '30 seconds') then
      return jsonb_build_object('refused', 'too_soon');
    end if;
    if (select count(*) from public.sms_sends s where s.number_hash = p_number_hash
          and s.created_at > now() - interval '1 hour') >= 5 then
      return jsonb_build_object('refused', 'number_limit');
    end if;
  end if;
  if p_ip_hash is not null then
    select count(*) into v_from_ip from public.sms_sends s
    where s.ip_hash = p_ip_hash and s.created_at > now() - interval '1 hour';
    if v_from_ip >= v_ip_cap then
      return jsonb_build_object('refused', 'ip_limit');
    end if;
  end if;
  select count(*), count(*) filter (where not s.held) into v_asked, v_texts
  from public.sms_sends s
  where s.created_at >= v_today::timestamp at time zone 'Asia/Kolkata';
  if v_asked >= v_ceiling then
    perform public.raise_alert('sms_cap_reached', 'p0', 'sms_cap:' || v_today,
      'Requests for sign-in codes are at twice the day''s limit and nobody can get a code. '
      || 'Check for abuse, then raise sms_daily_cap.');
    return jsonb_build_object('refused', 'daily_cap');
  end if;

  v_held := coalesce(p_silent, false) or (not v_member and v_asked >= v_open);
  if not v_member and v_asked >= v_open then
    perform public.raise_alert('sms_newcomers_full', 'p0', 'sms_newcomers:' || v_today,
      'Today''s sign-in texts for new numbers are used up: they are told a code was sent '
      || 'and none is. Members still get theirs. Check for abuse, then raise sms_daily_cap.');
  end if;

  insert into public.sms_sends (ip_hash, provider, member, number_hash, held)
  values (p_ip_hash, p_provider, v_member, p_number_hash, v_held)
  returning id into v_id;

  if not v_held and v_texts + 1 >= v_cap then
    perform public.raise_alert('sms_cap_reached', 'p0', 'sms_cap_texts:' || v_today,
      'Today''s sign-in texts have reached sms_daily_cap. Only numbers with an account are '
      || 'still texted. Check for abuse, then raise it.');
  end if;
  -- Half way, there is still time to act.
  if (v_asked + 1) * 2 >= v_open then
    perform public.raise_alert('sms_cap_near', 'warn', 'sms_cap_near:' || v_today,
      'Half of the sign-in texts new numbers may use today are used. If you expect more '
      || 'people today, raise sms_daily_cap.');
  end if;
  if p_ip_hash is not null and (v_from_ip + 1) * 2 >= v_ip_cap then
    perform public.raise_alert('sms_ip_near', 'warn',
      'sms_ip_near:' || v_today || ':' || left(p_ip_hash, 16),
      'One network address has used half of its hourly sign-in texts. For an event on one '
      || 'Wi-Fi, raise sms_ip_hourly_cap; otherwise check for abuse.');
  end if;
  return jsonb_build_object('id', v_id, 'send', not v_held);
end $$;

grant execute on function public.sms_reserve(text, text, uuid, text, boolean) to service_role;

-- "Sent" now answers numbers Auth used to turn away, and Auth keeps an account
-- for each, with the number: also for one refused as under age. A sign-up nobody
-- finished in a day is removed.
select cron.schedule('purge-unfinished-sign-ups', '41 * * * *', $$
  delete from auth.users u
  where u.phone_confirmed_at is null and coalesce(u.phone, '') <> ''
    and coalesce(u.email, '') = '' and u.created_at < now() - interval '1 day'
$$);

update public.app_config
set description = 'Sign-in texts a day. New numbers may use what is not kept for members; '
  || 'nobody can ask for a code after twice this many requests.'
where key = 'sms_daily_cap';

-- As before (0039). A request with no text to go out says nothing about the vendor.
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
end $function$;
