-- A cancelled time listed the dates that had it as "booked": how far each had
-- got with that time, worded as if it still were. Now each also says where the
-- date stands today.

create or replace function public.admin_slot_history(slot_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare v_slot uuid := admin_slot_history.slot_id;
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  return jsonb_build_object(
    'cancellations', coalesce((
      select jsonb_agg(jsonb_build_object('at', l.created_at, 'by_kind', l.actor_kind,
               'by', u.email, 'reason', l.meta ->> 'reason',
               'dates_moved', l.meta -> 'dates_moved') order by l.id desc)
      from public.audit_log l left join auth.users u on u.id = l.actor_id
      where l.action = 'slot_cancelled' and l.target_type = 'venue_slot'
        and l.target_id = v_slot::text), '[]'::jsonb),
    'dates', coalesce((
      select jsonb_agg(jsonb_build_object('date_id', d.id, 'was', w.was,
               'status', d.status,
               -- The time it has now, where it has one, and where that is.
               'starts_at', s.starts_at, 'venue_name', v.name,
               'members', (
                 select jsonb_agg(jsonb_build_object('id', p.id, 'first_name', p.first_name)
                                  order by p.first_name, p.id)
                 from public.introductions i
                 join public.profiles p on p.id in (i.a_id, i.b_id)
                 where i.id = d.intro_id))
             order by w.withdrawn_at, d.id)
      from public.slot_withdrawals w
      join public.dates d on d.id = w.date_id
      left join public.venue_slots s on s.id = d.slot_id
      left join public.venues v on v.id = s.venue_id
      where w.slot_id = v_slot), '[]'::jsonb));
end $$;
