-- The link on a cancelled event's poster said only that the code didn't work.
-- The answer stays `code_expired`, and now carries what was cancelled, so the
-- page can say so. The app reads the message as before.
-- Otherwise as in 0071.

create or replace function public.check_code(code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_ip text := public.client_ip();
  v_key uuid;
  v_message text;
  v_detail text;
  v_cancelled jsonb;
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
  elsif v_message = 'code_expired' then
    -- An event's code is printed on posters: what it said there, no more.
    select jsonb_build_object('starts_at', e.starts_at,
             'title', case when not public.partner_is_hidden(c.partner_id) then e.title end)
    into v_cancelled
    from public.partner_codes c
    join public.events e on e.id = c.event_id
    where c.code = public.normalize_code(check_code.code)
      and e.approved_at is not null and e.cancelled_at is not null;
  end if;
  return public.api_error(400, v_message, v_detail)
    || jsonb_strip_nulls(jsonb_build_object('cancelled_event', v_cancelled));
end $$;
