-- Service levels (plan section 19): the API answers 95 in 100 requests within
-- 400 ms and the service is up 99.5 % of the month. The host measures both from
-- the proxy's access log and the database's log every five minutes
-- (deploy/lib/service.sh) and reports counts here; nothing about any request.

create table public.service_samples (
  at timestamptz primary key,
  -- How long the counts cover.
  minutes int not null check (minutes between 1 and 1440),
  requests int not null check (requests >= 0),
  -- Answered with a server error (5xx).
  errors int not null check (errors >= 0),
  -- API requests that answer at once (not live connections, files or uploads),
  -- those of them done within 400 ms, and their 95th percentile.
  api_requests int not null check (api_requests >= 0),
  api_under_400 int not null check (api_under_400 >= 0),
  p95_ms int check (p95_ms >= 0),
  -- The minutes whose check passed: the API and the website answered through
  -- the proxy, the database behind them.
  healthy_minutes int not null check (healthy_minutes between 0 and minutes),
  -- Statements from the apps' API that took over 500 ms.
  slow_queries int not null default 0 check (slow_queries >= 0)
);
alter table public.service_samples enable row level security;

-- One open alert for each way of falling short, over the last hour.
create function public.service_watch(p_now timestamptz default now()) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v record;
begin
  select coalesce(sum(s.requests), 0) as requests, coalesce(sum(s.errors), 0) as errors,
    coalesce(sum(s.api_requests), 0) as api, coalesce(sum(s.api_under_400), 0) as quick,
    coalesce(sum(s.slow_queries), 0) as slow
  into v
  from public.service_samples s where s.at > p_now - interval '1 hour' and s.at <= p_now;

  -- Under 100 requests an hour, a few slow ones say nothing.
  if v.api >= 100 and v.quick * 100 < v.api * 95 then
    perform public.raise_alert('api_slow', 'warn', 'service:api_slow',
      format('The app is slow: %s of %s requests in the last hour took over 400 ms.',
             v.api - v.quick, v.api));
  else
    perform public.resolve_alert('service:api_slow');
  end if;

  -- 99.5 % leaves 5 in 1,000; fewer than 5 errors is not yet a pattern.
  if v.errors >= 5 and v.errors * 1000 > v.requests * 5 then
    perform public.raise_alert('api_errors', 'warn', 'service:api_errors',
      format('%s of %s requests in the last hour failed with a server error.',
             v.errors, v.requests));
  else
    perform public.resolve_alert('service:api_errors');
  end if;

  if v.slow > 0 then
    perform public.raise_alert('slow_queries', 'warn', 'service:slow_queries',
      format('%s database requests from the apps took over 500 ms in the last hour. See '
             || 'sudo mila logs db.', v.slow));
  else
    perform public.resolve_alert('service:slow_queries');
  end if;
end $$;

create function public.report_service_sample(
  p_minutes int, p_requests int, p_errors int, p_api_requests int, p_api_under_400 int,
  p_p95_ms int, p_healthy_minutes int, p_slow_queries int, p_at timestamptz default now()
) returns void
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.service_samples (at, minutes, requests, errors, api_requests,
    api_under_400, p95_ms, healthy_minutes, slow_queries)
  values (p_at, p_minutes, p_requests, p_errors, p_api_requests, p_api_under_400, p_p95_ms,
    least(p_healthy_minutes, p_minutes), p_slow_queries)
  on conflict (at) do nothing;
  delete from public.service_samples s where s.at < p_at - interval '90 days';
  perform public.service_watch(p_at);
end $$;
grant execute on function
  public.report_service_sample(int, int, int, int, int, int, int, int, timestamptz)
  to service_role;

-- The staff page: the last hour, the last 30 days, and each of those days.
create function public.admin_service_levels() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_from timestamptz := now() - interval '30 days';
  v_first timestamptz;
  v_hour jsonb;
  v_month jsonb;
begin
  perform public.require_staff(null);

  select jsonb_build_object(
      'requests', coalesce(sum(s.requests), 0), 'errors', coalesce(sum(s.errors), 0),
      'api_requests', coalesce(sum(s.api_requests), 0),
      'api_under_400', coalesce(sum(s.api_under_400), 0),
      'slow_queries', coalesce(sum(s.slow_queries), 0),
      'p95_ms', (select x.p95_ms from public.service_samples x
                 where x.p95_ms is not null order by x.at desc limit 1),
      'last_report', (select max(x.at) from public.service_samples x))
    into v_hour
  from public.service_samples s where s.at > now() - interval '1 hour';

  select min(s.at - make_interval(mins => s.minutes)) into v_first
  from public.service_samples s where s.at > v_from;

  select jsonb_build_object(
      'since', greatest(v_first, v_from),
      'requests', coalesce(sum(s.requests), 0), 'errors', coalesce(sum(s.errors), 0),
      'api_requests', coalesce(sum(s.api_requests), 0),
      'api_under_400', coalesce(sum(s.api_under_400), 0),
      -- A gap with no report counts as down: the PC, the database or the check was off.
      'uptime', case when v_first is not null then least(1, round(
        coalesce(sum(s.healthy_minutes), 0) * 60
        / greatest(extract(epoch from now() - greatest(v_first, v_from))::numeric, 60), 4)) end)
    into v_month
  from public.service_samples s where s.at > v_from;

  return jsonb_build_object('hour', v_hour, 'month', v_month, 'days', coalesce((
    select jsonb_agg(d.item order by d.day desc)
    from (
      select (s.at at time zone 'Asia/Kolkata')::date as day, jsonb_build_object(
          'day', (s.at at time zone 'Asia/Kolkata')::date,
          'requests', sum(s.requests), 'errors', sum(s.errors),
          'api_requests', sum(s.api_requests), 'api_under_400', sum(s.api_under_400),
          'worst_p95_ms', max(s.p95_ms) filter (where s.api_requests >= 20),
          'slow_queries', sum(s.slow_queries),
          'failed_minutes', sum(s.minutes - s.healthy_minutes)) as item
      from public.service_samples s where s.at > v_from
      group by 1
    ) d), '[]'::jsonb));
end $$;
grant execute on function public.admin_service_levels() to authenticated;

-- The database logs every statement over 500 ms (deploy/compose.yml). Not this
-- role's: psql run by hand or by `mila` writes values, passwords included, into
-- the statement itself.
do $$
begin
  alter role postgres set log_min_duration_statement = -1;
exception when insufficient_privilege then
  raise notice 'could not switch slow-statement logging off for the postgres role';
end $$;
