-- Switching a partner off closed its dashboard and called off its events, but
-- members were still offered its cafes, where nobody could see the bookings.
-- Its cafes are now closed with it, as closing one by hand does: no new first
-- dates. Dates already booked stay, for staff to see to.

create function public.partners_close_cafes() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.venues v set is_active = false
  where v.partner_id = new.id and v.is_active;
  return null;
end $$;
create trigger partners_close_cafes after update of is_active on public.partners
  for each row when (old.is_active and not new.is_active)
  execute function public.partners_close_cafes();

-- Those already switched off.
update public.venues v set is_active = false
where v.is_active
  and exists (select 1 from public.partners p where p.id = v.partner_id and not p.is_active);

-- As before (0025), with the partner's cafes and what is booked at each.
create or replace function public.admin_partner_json(p_partner_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', p.id, 'name', p.name, 'kind', p.kind, 'city_code', p.city_code,
    'contact_email', p.contact_email, 'share_bps', p.share_bps,
    'share_months', p.share_months, 'is_active', p.is_active, 'vetted_at', p.vetted_at,
    'vetting', p.vetting, 'live', public.partner_is_live(p.id),
    'held', public.partner_is_held(p.id), 'created_at', p.created_at,
    'users', (select count(*) from public.partner_users u where u.partner_id = p.id),
    'events', (select count(*) from public.events e where e.partner_id = p.id),
    'cafes', coalesce((
      select jsonb_agg(jsonb_build_object('id', v.id, 'name', v.name, 'is_active', v.is_active,
               'booked_dates', (
                 select count(*) from public.dates d
                 join public.venue_slots s on s.id = d.slot_id
                 where s.venue_id = v.id and d.status = 'booked' and s.starts_at > now()))
             order by v.name, v.id)
      from public.venues v where v.partner_id = p.id), '[]'::jsonb))
  from public.partners p where p.id = p_partner_id;
$$;
