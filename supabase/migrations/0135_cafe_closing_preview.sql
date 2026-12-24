-- "Close these days" did it at once, with no count of what would go: a wrong
-- last day cancels and refunds every first date in a month. The café now sees
-- what a range holds before it says yes.

create function public.partner_days_preview(first_day date, last_day date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_partner uuid := public.require_partner();
  v_from date := partner_days_preview.first_day;
  v_to date := partner_days_preview.last_day;
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_out jsonb;
begin
  -- The days `partner_days_close` takes.
  if v_from is null or v_to is null or v_from < v_today or v_to < v_from
     or v_to - v_from > 30 then
    raise exception using errcode = 'P0001', message = 'invalid_days',
      detail = 'Choose the first and last day, from today, at most 31 days.';
  end if;
  select jsonb_build_object('times', count(distinct s.id),
    'booked', count(d.id) filter (where d.status = 'booked'),
    'being_booked', count(d.id) filter (where d.status in ('pending_slot', 'pending_payment')))
  into v_out
  from public.venue_slots s
  join public.venues c on c.id = s.venue_id and c.partner_id = v_partner
  left join public.dates d on d.slot_id = s.id
    and d.status in ('pending_slot', 'pending_payment', 'booked')
  where s.cancelled_at is null and s.starts_at > now()
    and (s.starts_at at time zone 'Asia/Kolkata')::date between v_from and v_to;
  return v_out;
end $$;
grant execute on function public.partner_days_preview(date, date) to authenticated;
