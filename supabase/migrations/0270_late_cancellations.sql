-- Cancelling late, or often, costs something, and the member is told.
--
--   * A cancellation less than 6 hours ahead takes 0.15 off reliability.
--   * Two cancellations in 30 days, and no new introductions for a week.
--
-- Counted: a member cancelling a date that had a time agreed. Not counted: a
-- block or a report, a café, Mila, a closed account, or a time never confirmed.

create table public.date_cancellations (
  user_id uuid not null references public.profiles(id) on delete cascade,
  -- Not a reference: the count stays when the date goes with the other account.
  date_id uuid not null,
  cancelled_at timestamptz not null default now(),
  late boolean not null,
  -- The end of the pause this one started.
  paused_until timestamptz,
  primary key (user_id, date_id)
);
alter table public.date_cancellations enable row level security;  -- functions only

insert into public.notification_templates (kind, channel, title, body, route, category) values
  ('cancel_penalty', 'push', 'About your cancellation', '{text}', '/intros', 'general');

-- The same six hours as the refund (refund_due).
create function public.cancel_is_late(p_slot_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select s.starts_at - now() <= interval '6 hours'
                   from public.venue_slots s where s.id = p_slot_id), false);
$$;

create function public.note_member_cancellation() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_late boolean := public.cancel_is_late(old.slot_id);
  v_until timestamptz;
  v_day text;
  v_text text;
begin
  -- Locked first, so that two cancellations at once are counted as two.
  perform 1 from public.profiles p where p.id = new.cancelled_by for update;
  insert into public.date_cancellations (user_id, date_id, late)
  values (new.cancelled_by, new.id, v_late) on conflict do nothing;
  if not found then
    return null;
  end if;
  if (select count(*) from public.date_cancellations c
      where c.user_id = new.cancelled_by
        and c.cancelled_at > now() - interval '30 days') >= 2 then
    v_until := now() + interval '7 days';
  end if;

  if v_late or v_until is not null then
    update public.profiles p set
      reliability = case when v_late then greatest(0.5, p.reliability - 0.15)
                         else p.reliability end,
      -- A longer pause already running stays as it is.
      cooldown_until = case when v_until is null then p.cooldown_until
                            else greatest(p.cooldown_until, v_until) end
    where p.id = new.cancelled_by;
  end if;
  if v_until is not null then
    update public.date_cancellations c set paused_until = v_until
    where c.user_id = new.cancelled_by and c.date_id = new.id;
  end if;

  v_day := to_char(v_until at time zone 'Asia/Kolkata', 'FMDay FMDD FMMonth');
  v_text := case
    when v_late and v_until is not null then
      format('You cancelled less than 6 hours ahead, which counts against how often you are '
        || 'introduced. It is also your second cancellation in 30 days, so new introductions '
        || 'are paused until %s.', v_day)
    when v_until is not null then
      format('That is two cancellations in 30 days, so new introductions are paused until %s.',
        v_day)
    when v_late then
      'You cancelled less than 6 hours ahead, which counts against how often you are '
        || 'introduced. Two cancellations in 30 days also pause new introductions for a week.'
    end;
  if v_text is not null then
    perform public.enqueue_notification(new.cancelled_by, 'cancel_penalty',
      jsonb_build_object('text', v_text, 'dedupe', new.id), 'push');
  end if;
  return null;
end $$;

create trigger dates_member_cancellation after update of status on public.dates
  for each row when (new.status = 'cancelled' and old.status = 'booked'
    and new.cancel_kind = 'member' and new.cancelled_by is not null)
  execute function public.note_member_cancellation();

-- What cancelling this date would cost the caller, said before they confirm.
create function public.cancel_warning(date_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_member();
  v_date public.dates;
begin
  select d.* into v_date from public.dates d
  join public.introductions i on i.id = d.intro_id
  where d.id = cancel_warning.date_id and v_uid in (i.a_id, i.b_id);
  if v_date.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such date.';
  end if;
  if v_date.status <> 'booked' then
    return jsonb_build_object('counts', false, 'late', false, 'pauses', false);
  end if;
  return jsonb_build_object(
    'counts', true,
    'late', public.cancel_is_late(v_date.slot_id),
    'pauses', exists (select 1 from public.date_cancellations c
                      where c.user_id = v_uid and c.cancelled_at > now() - interval '30 days'));
end $$;
grant execute on function public.cancel_warning(uuid) to authenticated;
