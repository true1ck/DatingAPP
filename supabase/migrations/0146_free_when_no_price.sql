-- A date pass priced at ₹0 is free. With payments on, people were still sent to
-- pay it, and a payment of ₹0 can't be made, so their date was never confirmed.

create or replace function public.payments_on() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((public.cfg('payments_enabled') #>> '{}')::boolean, false)
     and coalesce((public.cfg('payments_keys_present') #>> '{}')::boolean, false)
     and coalesce((public.cfg('date_pass_price_paise') #>> '{}')::int, 0) > 0;
$$;

-- Dates waiting to be paid for when the price becomes ₹0 are confirmed, and
-- both people are told. A payment that still arrives for one is returned
-- (book_paid_date answers late_payment).
create function public.book_dates_now_free() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_date record;
begin
  for v_date in
    select d.id, d.intro_id, i.a_id, i.b_id
    from public.dates d
    join public.introductions i on i.id = d.intro_id
    join public.venue_slots s on s.id = d.slot_id
    where d.status = 'pending_payment' and d.pay_by > now()
      and s.cancelled_at is null and s.starts_at > now()
    order by d.id
  loop
    if public.member_can_meet(v_date.a_id) and public.member_can_meet(v_date.b_id)
       and not public.pair_is_blocked(v_date.a_id, v_date.b_id) then
      perform 1 from public.introductions i where i.id = v_date.intro_id for update;
      perform public.confirm_booking(v_date.id);
    end if;
  end loop;
  return null;
end $$;

create trigger app_config_price_gone after update of value on public.app_config
  for each row
  when (new.key = 'date_pass_price_paise' and new.value = '0'::jsonb
        and old.value is distinct from new.value)
  execute function public.book_dates_now_free();
