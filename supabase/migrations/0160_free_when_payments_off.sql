-- Switching payments off left dates waiting to be paid for: nobody could pay
-- any more, so they lapsed. So did they when the Razorpay keys went. Whatever
-- stops the charging now does what a price of ₹0 does (0146): those dates are
-- confirmed and both people are told. A payment that still arrives for one is
-- returned (book_paid_date answers late_payment).

create or replace function public.book_dates_now_free() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_date record;
begin
  if public.payments_on() then
    return null;
  end if;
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

drop trigger app_config_price_gone on public.app_config;
create trigger app_config_charging_stopped after update of value on public.app_config
  for each row
  when (new.key in ('payments_enabled', 'payments_keys_present', 'date_pass_price_paise')
        and old.value is distinct from new.value)
  execute function public.book_dates_now_free();
