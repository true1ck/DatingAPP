-- A text about a waiting introduction that is still unsent when the member has
-- answered, or it has closed, is dropped like the others that are overtaken.

-- As before (0204), with the above.
create or replace function public.text_is_moot(p_kind text, p_user_id uuid, p_payload jsonb)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
  select case
    -- A time fell through, and another has been held since or the news was read.
    when p_payload ->> 'about' like 'pick\_again:%' then not exists (
        select 1 from public.dates d
        where d.intro_id::text = p_payload ->> 'intro_id' and d.status = 'pending_slot'
          and d.slot_id is null and d.book_by > now()
          and public.date_can_be_arranged(d.id))
      or coalesce((
        select bool_and(public.notice_is_moot(x.value::uuid))
        from jsonb_array_elements_text(p_payload -> 'notices') x), false)
    -- "An introduction is waiting for your answer", when none is any more.
    when p_kind = 'intro_waiting' then not exists (
      select 1 from public.introductions i
      where p_user_id in (i.a_id, i.b_id) and i.status = 'sent' and i.expires_at > now()
        and not exists (select 1 from public.intro_responses r
                        where r.intro_id = i.id and r.user_id = p_user_id)
        and public.member_can_meet(i.a_id) and public.member_can_meet(i.b_id)
        and not public.pair_is_blocked(i.a_id, i.b_id))
    when p_kind = 'pick_time' then not exists (
      select 1 from public.dates d join public.introductions i on i.id = d.intro_id
      where p_user_id in (i.a_id, i.b_id) and d.status = 'pending_slot' and d.slot_id is null
        and d.book_by > now() and public.date_can_be_arranged(d.id))
    when p_kind = 'booking_due' and p_payload ? 'date_id' then not exists (
      select 1 from public.dates d
      where d.id::text = p_payload ->> 'date_id' and public.date_can_be_arranged(d.id)
        and ((d.status = 'pending_slot' and d.slot_id is not null
              and d.held_by is distinct from p_user_id and d.held_until > now())
          or (d.status = 'pending_payment' and d.payer_id = p_user_id and d.pay_by > now())))
    when p_kind = 'date_set' and p_payload ? 'date_id' then not exists (
      select 1 from public.dates d join public.venue_slots s on s.id = d.slot_id
      where d.id::text = p_payload ->> 'date_id' and d.status = 'booked' and s.starts_at > now())
    when p_kind = 'checkin_due' and exists (
      select 1 from public.date_checkins c
      where c.date_id::text = p_payload ->> 'date_id' and c.user_id = p_user_id
        and c.answered_at is not null) then true
    when p_kind in ('date_answer', 'date_review') and exists (
      select 1 from public.feedback f
      where f.date_id::text = p_payload ->> 'date_id' and f.user_id = p_user_id) then true
    when p_kind = 'call_missed' then not exists (
      select 1 from public.verifications v
      where v.user_id = p_user_id and v.status = 'pending' and v.step = 'call')
    -- Everything the one text stands for has been dealt with.
    else coalesce((
      select bool_and(public.notice_is_moot(x.value::uuid))
      from jsonb_array_elements_text(p_payload -> 'notices') x), false)
  end;
$$;
