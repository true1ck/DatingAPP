-- Holding a time and taking it back asks nothing of the other person, so it
-- can't be used to text them again and again.

-- As before (0200), with the above.
create or replace function public.release_slot(date_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  v_uid uuid := public.require_consented_member();
  v_date public.dates := public.lock_my_date(release_slot.date_id, v_uid);
  v_other uuid := public.other_of_date(v_date.id, v_uid);
  v_how text;
begin
  if v_date.status in ('pending_slot', 'pending_payment') and v_date.slot_id is not null then
    -- Far more than anyone arranging a date needs; a repeat with nothing held
    -- isn't counted.
    if not public.consume_rate_limit(v_uid, 'release_slot', 10, 86400) then
      raise exception using errcode = 'P0001', message = 'release_limit',
        detail = 'You''ve let go of too many times today. Try again tomorrow.';
    end if;
    update public.payments p set released_at = now()
    where p.date_id = v_date.id and p.status in ('created', 'authorized', 'failed')
      and p.released_at is null;
    -- Taking back one's own pick is not turning a time down.
    v_how := case when v_date.status = 'pending_slot' and v_date.held_by = v_uid
                  then 'took_back' else 'declined' end;
    if v_how = 'declined' then
      update public.dates d set declined_slot_ids = d.declined_slot_ids || v_date.slot_id
      where d.id = v_date.id;
    end if;
    if public.reopen_booking(v_date.id) = 'reopened' then
      update public.dates d set released_by = v_uid, released_how = v_how
      where d.id = v_date.id;
      -- A time turned down is news each time: the other had to pick it. One
      -- taken back by whoever picked it is theirs alone to repeat, so the other
      -- hears of it at most once a day for a date.
      perform public.tell_date(v_date.id, v_other, 'slot_released',
        v_date.id::text || ':' || case when v_how = 'took_back'
          then 'took_back:' || (now() at time zone 'Asia/Kolkata')::date
          else (v_date.offers_round + 1)::text end);
    end if;
  elsif v_date.status <> 'pending_slot' then
    raise exception using errcode = 'P0001', message = 'not_open',
      detail = 'There is no held time to release.';
  end if;
  return public.date_card(v_date.id, v_uid);
end $$;
