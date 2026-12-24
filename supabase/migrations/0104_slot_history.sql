-- When a café or staff take a time off sale, staff could not see why, who did it
-- or whose dates were on it: the dates let go of the time as they move.

create table public.slot_withdrawals (
  slot_id uuid not null references public.venue_slots(id) on delete cascade,
  date_id uuid not null references public.dates(id) on delete cascade,
  -- How far the date had got with this time.
  was public.date_status not null,
  withdrawn_at timestamptz not null default now(),
  primary key (slot_id, date_id, withdrawn_at)
);
alter table public.slot_withdrawals enable row level security;  -- functions only

create function public.dates_note_withdrawn() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.venue_slots s
             where s.id = old.slot_id and s.cancelled_at is not null) then
    insert into public.slot_withdrawals (slot_id, date_id, was)
    values (old.slot_id, old.id, old.status)
    on conflict do nothing;
  end if;
  return null;
end $$;
create trigger dates_note_withdrawn
  after update of slot_id on public.dates
  for each row when (old.slot_id is not null and new.slot_id is distinct from old.slot_id)
  execute function public.dates_note_withdrawn();

create function public.admin_slot_history(slot_id uuid) returns jsonb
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
               'members', (
                 select jsonb_agg(jsonb_build_object('id', p.id, 'first_name', p.first_name)
                                  order by p.first_name, p.id)
                 from public.introductions i
                 join public.profiles p on p.id in (i.a_id, i.b_id)
                 where i.id = d.intro_id))
             order by w.withdrawn_at, d.id)
      from public.slot_withdrawals w join public.dates d on d.id = w.date_id
      where w.slot_id = v_slot), '[]'::jsonb));
end $$;
grant execute on function public.admin_slot_history(uuid) to authenticated;
