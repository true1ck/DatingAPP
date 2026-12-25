-- "Other times" could be asked for twice on a date by either person, so one
-- could use up both and leave the other only cancelling. Each may now ask twice.

alter table public.dates add column times_requested_by uuid[] not null default '{}';

create or replace function public.request_new_times(date_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_consented_member();
  v_date public.dates := public.lock_my_date(request_new_times.date_id, v_uid);
  v_other uuid := public.other_of_date(v_date.id, v_uid);
  v_new uuid[];
begin
  if v_date.status <> 'pending_slot' or v_date.book_by <= clock_timestamp() then
    raise exception using errcode = 'P0001', message = 'not_open',
      detail = 'This date isn''t choosing a time.';
  end if;
  if not public.member_can_meet(v_uid) then
    raise exception using errcode = 'P0001', message = 'suspended',
      detail = 'Your dates are on hold. Contact support.';
  end if;
  if not public.member_can_meet(v_other) or public.pair_is_blocked(v_uid, v_other) then
    raise exception using errcode = 'P0001', message = 'not_open',
      detail = 'This date can''t be booked.';
  end if;
  if v_date.slot_id is not null then
    if v_date.held_until > clock_timestamp() then
      raise exception using errcode = 'P0001', message = 'other_slot_held',
        detail = 'A time is being held. Release it first.';
    end if;
    perform public.reopen_booking(v_date.id);
    select * into v_date from public.dates d where d.id = v_date.id;
  end if;
  if cardinality(array_positions(v_date.times_requested_by, v_uid)) >= 2 then
    raise exception using errcode = 'P0001', message = 'no_more_offers',
      detail = 'You''ve seen all the times we can offer. Pick one of these.';
  end if;
  v_new := public.pick_slots(v_date.intro_id,
    v_date.seen_slot_ids || v_date.offered_slot_ids);
  if cardinality(v_new) = 0 then
    raise exception using errcode = 'P0001', message = 'no_more_offers',
      detail = 'There are no other times right now.';
  end if;
  update public.payments p set released_at = now()
  where p.date_id = v_date.id and p.status in ('created', 'authorized', 'failed')
    and p.released_at is null;
  update public.dates d set offered_slot_ids = v_new, offers_round = d.offers_round + 1,
    -- Drawing the first times a date ever had does not count against them.
    times_requested = d.times_requested
      + case when cardinality(d.offered_slot_ids) > 0 then 1 else 0 end,
    times_requested_by = case when cardinality(d.offered_slot_ids) > 0
      then array_append(d.times_requested_by, v_uid) else d.times_requested_by end,
    no_slots_since = null
  where d.id = v_date.id;
  return public.date_options(v_date.id, v_uid);
end $$;

CREATE OR REPLACE FUNCTION public.date_options(p_date_id uuid, p_viewer uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  v_date public.dates;
  v_live boolean;
  v_other uuid;
begin
  select * into v_date from public.dates d where d.id = p_date_id;
  v_live := coalesce(v_date.slot_id is not null and (v_date.status = 'pending_payment'
    or v_date.held_until > now()), false);
  v_other := public.other_of_date(p_date_id, p_viewer);
  if not public.member_can_meet(v_other) or public.pair_is_blocked(p_viewer, v_other) then
    v_other := null;
  end if;
  return jsonb_build_object(
    'date', public.date_card(p_date_id, p_viewer),
    -- Twice each, so that one person's asking does not use up the other's.
    'new_times_left',
      greatest(2 - cardinality(array_positions(v_date.times_requested_by, p_viewer)), 0),
    'options', coalesce((
      select jsonb_agg(public.slot_json(s.id, p_viewer, case
          when v_live then s.id = v_date.slot_id
          else v_date.book_by > now() and public.slot_bookable(s.id, v_date.intro_id) end,
          v_other)
          -- A time lost to the viewer's own other date is not the café's doing.
          -- Whether the other person has one is not said.
          || case when not v_live and public.has_date_near(p_viewer, s.starts_at, v_date.intro_id)
                  then jsonb_build_object('busy', true) else '{}'::jsonb end
        order by s.starts_at, s.id)
      from public.venue_slots s
      where s.id = any (v_date.offered_slot_ids)
        and public.date_can_be_arranged(p_date_id)), '[]'::jsonb));
end $$;
