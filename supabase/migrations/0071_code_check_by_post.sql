-- A code is checked by POST only, so the limit on wrong codes covers every check.

create or replace function public.check_code(code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_ip text := public.client_ip();
  v_key uuid;
  v_message text;
  v_detail text;
begin
  -- Before the code is looked at. (There is no method when the database calls
  -- this itself.)
  if coalesce(nullif(current_setting('request.method', true), ''), 'POST') <> 'POST' then
    return public.api_error(405, 'method_not_allowed', 'Send this as a POST.');
  end if;
  if v_ip is null then
    return public.code_info(check_code.code);
  end if;
  v_key := md5('ip:' || v_ip)::uuid;

  if public.attempts_in_window(v_key, 'code', 900) >= 30 then
    return public.api_error(429, 'rate_limited',
      'Too many tries. Wait a while and try again.');
  end if;
  begin
    return public.code_info(check_code.code);
  exception when sqlstate 'P0001' then
    get stacked diagnostics v_message = message_text, v_detail = pg_exception_detail;
  end;
  if v_message = 'code_invalid' then
    perform public.consume_rate_limit(v_key, 'code', 30, 900);
  end if;
  return public.api_error(400, v_message, v_detail);
end $$;
