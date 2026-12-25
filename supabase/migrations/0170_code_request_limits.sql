-- Asking for codes for numbers that aren't yours can't use up the day's texts
-- or a person's codes for the hour.
--
-- Only a request with a text to go out counts towards the day: what numbers
-- without an account may use of it, and the ceiling. A number's five codes an
-- hour are five from one network address, so nobody else's requests are among
-- them; from everywhere together it is fifteen.
--
-- Refusals still depend only on what was asked, never on the number asked
-- about: every request counts against the number and the address, texted or
-- not. Whether a text goes out is not quite the same: only texted requests
-- count towards the day, so the request that fills new numbers' part of it can
-- show on one's own number (accepted; see the runbook's known limits).

create index sms_sends_texts_idx on public.sms_sends (created_at) where not held;

create or replace function public.sms_reserve(
  p_provider text, p_ip_hash text default null, p_user_id uuid default null,
  p_number_hash text default null, p_silent boolean default false
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_cap int := coalesce((public.cfg('sms_daily_cap') #>> '{}')::int, 500);
  v_ip_cap int := coalesce((public.cfg('sms_ip_hourly_cap') #>> '{}')::int, 100);
  v_share int := coalesce((public.cfg('sms_member_share_percent') #>> '{}')::int, 30);
  -- After this many texts in a day, a number without an account gets none.
  -- Members' texts count towards it too: if only new numbers' did, whether it
  -- had filled would tell the two apart.
  v_open int := v_cap * (100 - v_share) / 100;
  -- And after this many nobody may ask: well above the cap, so that members
  -- can still sign in once it is reached.
  v_ceiling int := v_cap * 2;
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_member boolean;
  v_held boolean;
  v_texts int;
  v_number int;
  v_pair int;
  v_from_ip int := 0;
  v_id uuid;
begin
  v_member := exists (
    select 1 from auth.users u where u.id = p_user_id and u.phone_confirmed_at is not null);
  perform pg_advisory_xact_lock(hashtextextended('sms_reserve', 0));

  if p_number_hash is not null then
    -- Auth waits 30 seconds between two codes for an account, wherever they are
    -- asked from. A number without one is held to the same.
    if exists (select 1 from public.sms_sends s where s.number_hash = p_number_hash
                 and s.created_at > now() - interval '30 seconds') then
      return jsonb_build_object('refused', 'too_soon');
    end if;
    select count(*), count(*) filter (where s.ip_hash is not distinct from p_ip_hash)
    into v_number, v_pair
    from public.sms_sends s
    where s.number_hash = p_number_hash and s.created_at > now() - interval '1 hour';
    if v_pair >= 5 or v_number >= 15 then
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
  select count(*) into v_texts from public.sms_sends s
  where not s.held and s.created_at >= v_today::timestamp at time zone 'Asia/Kolkata';
  if v_texts >= v_ceiling then
    perform public.raise_alert('sms_cap_reached', 'p0', 'sms_cap:' || v_today,
      'Sign-in texts are at twice the day''s limit and nobody can get a code. Check for '
      || 'abuse, then raise sms_daily_cap.');
    return jsonb_build_object('refused', 'daily_cap');
  end if;

  v_held := coalesce(p_silent, false) or (not v_member and v_texts >= v_open);
  if not v_member and v_texts >= v_open then
    perform public.raise_alert('sms_newcomers_full', 'p0', 'sms_newcomers:' || v_today,
      'Today''s sign-in texts for new numbers are used up: they are told a code was sent '
      || 'and none is. Members still get theirs. Check for abuse, then raise sms_daily_cap.');
  end if;

  insert into public.sms_sends (ip_hash, provider, member, number_hash, held)
  values (p_ip_hash, p_provider, v_member, p_number_hash, v_held)
  returning id into v_id;

  if not v_held then
    if v_texts + 1 >= v_cap then
      perform public.raise_alert('sms_cap_reached', 'p0', 'sms_cap_texts:' || v_today,
        'Today''s sign-in texts have reached sms_daily_cap. Only numbers with an account are '
        || 'still texted. Check for abuse, then raise it.');
    end if;
    -- Half way, there is still time to act.
    if (v_texts + 1) * 2 >= v_open then
      perform public.raise_alert('sms_cap_near', 'warn', 'sms_cap_near:' || v_today,
        'Half of the sign-in texts new numbers may use today are used. If you expect more '
        || 'people today, raise sms_daily_cap.');
    end if;
  end if;
  if p_ip_hash is not null and (v_from_ip + 1) * 2 >= v_ip_cap then
    perform public.raise_alert('sms_ip_near', 'warn',
      'sms_ip_near:' || v_today || ':' || left(p_ip_hash, 16),
      'One network address has used half of its hourly sign-in texts. For an event on one '
      || 'Wi-Fi, raise sms_ip_hourly_cap; otherwise check for abuse.');
  end if;
  return jsonb_build_object('id', v_id, 'send', not v_held);
end $$;

update public.app_config
set description = 'Sign-in texts a day. New numbers may use what is not kept for members; '
  || 'nobody can ask for a code after twice this many texts.'
where key = 'sms_daily_cap';
