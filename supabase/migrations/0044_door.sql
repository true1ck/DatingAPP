-- A ticket code someone can read out and type on a phone at the door: six
-- characters with no look-alikes, in either case. Older tickets keep their codes.
create function public.new_ticket_code() returns text
language plpgsql volatile set search_path = '' as $$
declare v_code text;
begin
  loop
    v_code := public.random_code(6);
    exit when not exists (select 1 from public.event_rsvps r where r.ticket_code = v_code);
  end loop;
  return v_code;
end $$;
alter table public.event_rsvps alter column ticket_code set default public.new_ticket_code();

-- As before (0025); a short code is taken in either case.
create or replace function public.partner_check_in(event_id uuid, ticket_code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_partner uuid := public.require_partner();
  v_code text := btrim(coalesce(partner_check_in.ticket_code, ''));
  v_event public.events;
  v_rsvp public.event_rsvps;
  v_already boolean;
begin
  select * into v_event from public.events e
  where e.id = partner_check_in.event_id and e.partner_id = v_partner for update;
  if v_event.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such event.';
  end if;
  if v_event.approved_at is null or v_event.cancelled_at is not null
     or now() < v_event.starts_at - interval '2 hours' or now() >= v_event.ends_at then
    raise exception using errcode = 'P0001', message = 'not_open',
      detail = 'Check-in opens two hours before the start and closes at the end.';
  end if;
  select * into v_rsvp from public.event_rsvps r where r.ticket_code = v_code for update;
  if v_rsvp.event_id is null then
    -- A short code typed by hand, in either case and with a space or a dash.
    select * into v_rsvp from public.event_rsvps r
    where r.ticket_code = upper(regexp_replace(v_code, '[\s-]', '', 'g')) for update;
  end if;
  if v_rsvp.event_id is distinct from v_event.id then
    -- Only another of this host's own events is named as such.
    if exists (select 1 from public.events e
               where e.id = v_rsvp.event_id and e.partner_id = v_partner) then
      raise exception using errcode = 'P0001', message = 'wrong_event',
        detail = 'That ticket is for another of your events.';
    end if;
    raise exception using errcode = 'P0001', message = 'ticket_invalid',
      detail = 'That ticket isn''t valid.';
  end if;
  -- Someone on hold or gone is turned away with the same words.
  if v_rsvp.status <> 'going' or not public.member_can_meet(v_rsvp.user_id) then
    raise exception using errcode = 'P0001', message = 'ticket_invalid',
      detail = 'That ticket isn''t valid.';
  end if;
  v_already := v_rsvp.checked_in_at is not null;
  if not v_already then
    update public.event_rsvps r set checked_in_at = now()
    where r.event_id = v_rsvp.event_id and r.user_id = v_rsvp.user_id
    returning r.checked_in_at into v_rsvp.checked_in_at;
  end if;
  return jsonb_build_object(
    'first_name', (select p.first_name from public.profiles p where p.id = v_rsvp.user_id),
    'initial', public.guest_initial(v_rsvp.user_id),
    'checked_in_at', v_rsvp.checked_in_at,
    'already', v_already);
end $$;
