-- Staff see a payment's refunds wherever they see the payment, and the
-- refunded lists show one from the moment it is made, not only once the
-- provider has confirmed it.

create function public.admin_member_payments(user_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.require_staff(array['owner', 'support', 'safety']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(public.admin_payment_json(p.id) order by p.created_at desc, p.id)
    from public.payments p where p.user_id = admin_member_payments.user_id), '[]'::jsonb);
end $$;
grant execute on function public.admin_member_payments(uuid) to authenticated;

CREATE OR REPLACE FUNCTION public.admin_payments(status text DEFAULT NULL::text, q text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
declare
  v_status text := admin_payments.status;
  v_q text := btrim(coalesce(admin_payments.q, ''));
  v_digits text;
  v_phone text;
  v_id uuid;
  v_found jsonb;
begin
  perform public.require_staff(array['owner', 'support']::public.staff_role[]);
  if v_status is not null and v_status <> 'problem' and v_status <> all (
      enum_range(null::public.payment_status)::text[]) then
    raise exception using errcode = 'P0001', message = 'invalid_status',
      detail = 'Choose a payment status, or problem.';
  end if;
  if v_q <> '' and char_length(v_q) < 2 then
    raise exception using errcode = 'P0001', message = 'too_short',
      detail = 'Type at least 2 characters.';
  end if;
  if v_q ~ '^\+?[0-9 ()-]{10,}$' then
    v_digits := regexp_replace(v_q, '\D', '', 'g');
    v_phone := '+' || case when length(v_digits) = 10 then '91' else '' end || v_digits;
  elsif v_q ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    v_id := v_q::uuid;
  end if;

  select coalesce(jsonb_agg(public.admin_payment_json(y.id) order by y.created_at desc, y.id),
                  '[]'::jsonb)
  into v_found
  from (
    select p.* from public.payments p
    where (v_status is null
        or (v_status <> 'problem' and p.status::text = v_status)
        -- A refund on its way already shows under Refunded or Partly refunded.
        or (p.status in ('captured', 'partially_refunded')
            and public.payment_remaining(p.id) < p.amount_paise
            and v_status = case when public.payment_remaining(p.id) = 0 then 'refunded'
                                else 'partially_refunded' end)
        or (v_status = 'problem' and (p.problem is not null or exists (
              select 1 from public.refunds r where r.payment_id = p.id
                and (r.status = 'failed' and r.last_error is distinct from 'superseded'
                     or r.status = 'pending' and r.created_at < now() - interval '1 day')))))
      and (v_q = '' or case
        when v_id is not null then p.id = v_id or p.user_id = v_id or p.date_id = v_id
        when v_phone is not null then exists (
          select 1 from public.private_details d
          where d.user_id = p.user_id and d.phone_e164 = v_phone)
        else lower(p.invoice_number) = lower(v_q) or p.razorpay_order_id = v_q
          or p.razorpay_payment_id = v_q
          or exists (select 1 from public.profiles m
                     where m.id = p.user_id and starts_with(lower(m.first_name), lower(v_q)))
        end)
    order by p.created_at desc, p.id limit 200) as y;

  -- What was typed may be a phone number: it stays out of the log.
  if v_q <> '' then
    perform public.audit('staff', 'payment_search', 'payment', null,
      jsonb_build_object('found', jsonb_array_length(v_found)));
  end if;
  return v_found;
end $function$;
