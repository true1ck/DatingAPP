-- A café shut for a holiday had to take each time off one by one, typing the
-- reason every time. It can now close whole days at once.

create function public.partner_days_close(first_day date, last_day date, reason text)
returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_partner uuid := public.require_partner();
  v_reason text := btrim(coalesce(partner_days_close.reason, ''));
  v_from date := partner_days_close.first_day;
  v_to date := partner_days_close.last_day;
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_ids uuid[];
  v_id uuid;
  v_moved int;
  v_total int := 0;
  v_venue uuid;
  v_name text;
begin
  if char_length(v_reason) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 500 characters.';
  elsif v_from is null or v_to is null or v_from < v_today or v_to < v_from
        or v_to - v_from > 30 then
    raise exception using errcode = 'P0001', message = 'invalid_days',
      detail = 'Choose the first and last day, from today, at most 31 days.';
  end if;
  select array_agg(s.id order by s.starts_at, s.id) into v_ids
  from public.venue_slots s
  join public.venues c on c.id = s.venue_id and c.partner_id = v_partner
  where s.cancelled_at is null and s.starts_at > now()
    and (s.starts_at at time zone 'Asia/Kolkata')::date between v_from and v_to;
  if v_ids is null then
    return jsonb_build_object('times', 0, 'dates_moved', 0);
  end if;

  -- Introductions and dates before the slots, the order everything else uses.
  perform 1 from public.introductions i
  where i.id in (select d.intro_id from public.dates d where d.slot_id = any (v_ids))
  order by i.id for update;
  perform 1 from public.dates d where d.slot_id = any (v_ids) order by d.id for update;
  -- All off sale before any date moves, so none is offered a day that is closing.
  update public.venue_slots s set cancelled_at = now() where s.id = any (v_ids);

  foreach v_id in array v_ids loop
    v_moved := public.withdraw_slot(v_id);
    v_total := v_total + v_moved;
    perform public.audit('partner', 'slot_cancelled', 'venue_slot', v_id::text,
      jsonb_build_object('reason', v_reason, 'dates_moved', v_moved));
  end loop;

  select c.id, c.name into v_venue, v_name
  from public.venue_slots s join public.venues c on c.id = s.venue_id
  where s.id = v_ids[1];
  -- One notice for staff, however many times it was. The reason stays in the record.
  perform public.raise_alert('cafe_cannot_host', 'warn',
    format('cafe_days:%s:%s:%s', v_partner, v_from, v_to),
    format('%s closed %s to %s: %s times taken off, %s dates moved.', v_name,
      to_char(v_from, 'FMDD Mon'), to_char(v_to, 'FMDD Mon'), cardinality(v_ids), v_total),
    jsonb_build_object('venue_id', v_venue, 'slot_id', v_ids[1]));
  return jsonb_build_object('times', cardinality(v_ids), 'dates_moved', v_total);
end $$;
grant execute on function public.partner_days_close(date, date, text) to authenticated;
