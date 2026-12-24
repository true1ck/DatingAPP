-- Blocking or reporting someone dropped whatever was queued about the two of
-- them and not yet sent, a refund on its way among it. What still has to be
-- heard is kept, as when an account closes (0173).

-- As before (0022). Two people stop: their introduction and chat close and any
-- date to come is cancelled. p_actor is whoever chose it (their money follows
-- the usual rules); null returns everything to both.
create or replace function public.end_contact(p_one uuid, p_two uuid, p_actor uuid default null)
returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_intro record;
  v_date record;
  v_count int := 0;
begin
  for v_intro in
    select i.id from public.introductions i
    where i.a_id = least(p_one, p_two) and i.b_id = greatest(p_one, p_two)
    order by i.id for update
  loop
    -- Nothing already queued about each other arrives afterwards.
    delete from public.notifications n
    where n.user_id in (p_one, p_two) and n.sent_at is null
      and not public.notice_outlives(n.kind, n.payload)
      and (n.payload ->> 'intro_id' = v_intro.id::text
        or n.payload ->> 'date_id' in (
             select d.id::text from public.dates d where d.intro_id = v_intro.id)
        or n.payload ->> 'conversation_id' in (
             select c.id::text from public.conversations c
             join public.dates d on d.id = c.date_id where d.intro_id = v_intro.id));

    for v_date in
      select d.id, s.starts_at from public.dates d
      left join public.venue_slots s on s.id = d.slot_id
      where d.intro_id = v_intro.id
        and d.status in ('pending_slot', 'pending_payment', 'booked')
      for update of d
    loop
      -- A date already under way runs its course, check-ins and all.
      continue when v_date.starts_at <= now();
      perform public.cancel_booking(v_date.id, 'safety', p_actor, null, 'rules', true);
      v_count := v_count + 1;
    end loop;

    update public.introductions i
    set status = case when i.status in ('proposed', 'approved', 'held') then 'cancelled'
                      else 'closed' end::public.intro_status
    where i.id = v_intro.id and i.status in ('proposed', 'approved', 'held', 'sent', 'mutual');
  end loop;

  update public.conversations c set closed_at = now()
  where c.a_id = least(p_one, p_two) and c.b_id = greatest(p_one, p_two)
    and c.closed_at is null;
  return v_count;
end $$;
