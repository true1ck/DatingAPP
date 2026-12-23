-- Idempotency and rate limiting for Edge Functions and RPCs.

create table public.idempotency_keys (
  key uuid not null,
  user_id uuid not null,
  endpoint text not null,
  response jsonb not null,
  created_at timestamptz not null default now(),
  -- Scoped to the caller: a key alone must never replay someone else's response.
  primary key (user_id, endpoint, key)
);
alter table public.idempotency_keys enable row level security;

create table public.rate_limits (
  user_id uuid not null,
  bucket text not null,
  window_start timestamptz not null,
  count int not null default 0,
  primary key (user_id, bucket, window_start)
);
alter table public.rate_limits enable row level security;

-- Counts one call and returns false once the fixed window is over its limit.
create function public.consume_rate_limit(
  p_user_id uuid, p_bucket text, p_limit int, p_window_seconds int
) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_window timestamptz := to_timestamp(
    floor(extract(epoch from now()) / p_window_seconds) * p_window_seconds);
  v_count int;
begin
  insert into public.rate_limits as r (user_id, bucket, window_start, count)
  values (p_user_id, p_bucket, v_window, 1)
  on conflict (user_id, bucket, window_start) do update set count = r.count + 1
  returning r.count into v_count;
  return v_count <= p_limit;
end $$;
grant execute on function public.consume_rate_limit(uuid, text, int, int) to service_role;

select cron.schedule('purge-api-bookkeeping', '23 * * * *', $$
  delete from public.idempotency_keys where created_at < now() - interval '24 hours';
  delete from public.rate_limits where window_start < now() - interval '1 day';
  delete from public.blocked_phones where expires_at < now();
$$);
