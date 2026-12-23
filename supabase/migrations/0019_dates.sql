-- WP3, dates: cafés and their times, offering, holding, confirming, cancelling,
-- and the clock that lapses what nobody finished.
--
-- Rules every function here keeps:
--   * rows are locked in one order: introduction, date, slot, payment,
--     conversation;
--   * venue_slots.booked changes only in slot_take and slot_return;
--   * dates.slot_id is set while the date takes a place (and stays on a booked
--     date that was cancelled or is over, for the history).

---------------------------------------------------------------------------
-- Schema
---------------------------------------------------------------------------
alter table public.dates
  add column mutual_at timestamptz,
  add column book_by timestamptz,
  add column confirmed_at timestamptz,
  add column pay_by timestamptz,
  add column picked_by uuid references public.profiles(id) on delete set null,
  add column cancel_kind text
    check (cancel_kind in ('member', 'venue', 'safety', 'account', 'lapsed')),
  -- Counts each new set of times, so each is told about once.
  add column offers_round int not null default 0,
  -- How often a member asked for other times.
  add column times_requested smallint not null default 0,
  add column no_slots_since timestamptz;

alter table public.venue_slots add column cancelled_at timestamptz;
alter table public.venues add column photo_path text;

-- A café's times are visible exactly when the café is (world and active).
drop policy venue_slots_read on public.venue_slots;
create policy venue_slots_read on public.venue_slots for select to authenticated
  using (exists (select 1 from public.venues v where v.id = venue_id));

update public.dates d set
  mutual_at = coalesce(i.mutual_at, d.created_at),
  book_by = greatest(coalesce(i.mutual_at, d.created_at), now())
    + make_interval(hours => (public.cfg('booking_window_hours') #>> '{}')::int),
  no_slots_since = now()
from public.introductions i
where i.id = d.intro_id and d.status = 'pending_slot';
update public.dates d set mutual_at = d.created_at, book_by = d.created_at,
  confirmed_at = d.created_at
where d.mutual_at is null;

-- Refunds also happen when the other person cancels, or for safety.
alter table public.refunds drop constraint refunds_reason_check;
alter table public.refunds add constraint refunds_reason_check check (reason in
  ('no_show', 'cancelled_in_time', 'venue_cancelled', 'support', 'cancelled_by_other', 'safety'));

-- Apps refetch a date when its row changes (only granted columns travel).
alter publication supabase_realtime add table public.dates;

---------------------------------------------------------------------------
-- Café pictures: public to read, written by the owner only
---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('venue-assets', 'venue-assets', true, 8388608, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

create policy venue_assets_owner_read on storage.objects for select to authenticated
  using (bucket_id = 'venue-assets' and public.is_staff(array['owner']::public.staff_role[]));
create policy venue_assets_owner_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'venue-assets'
              and public.is_staff(array['owner']::public.staff_role[]));
create policy venue_assets_owner_update on storage.objects for update to authenticated
  using (bucket_id = 'venue-assets' and public.is_staff(array['owner']::public.staff_role[]))
  with check (bucket_id = 'venue-assets'
              and public.is_staff(array['owner']::public.staff_role[]));
create policy venue_assets_owner_delete on storage.objects for delete to authenticated
  using (bucket_id = 'venue-assets' and public.is_staff(array['owner']::public.staff_role[]));

-- The API's public address, for links to public files. Null means: the address
-- the request came in on.
insert into public.app_config (key, value) values ('api_url', 'null')
on conflict (key) do nothing;

create function public.public_file_url(p_bucket text, p_path text) returns text
language plpgsql stable security definer set search_path = '' as $$
declare
  v_base text := nullif(rtrim(public.cfg('api_url') #>> '{}', '/'), '');
  v_headers jsonb;
  v_host text;
  v_proto text;
  v_port text;
begin
  if p_path is null then
    return null;
  end if;
  if v_base is null then
    v_headers := nullif(current_setting('request.headers', true), '')::jsonb;
    v_host := coalesce(v_headers ->> 'x-forwarded-host', v_headers ->> 'host');
    if v_host is null or v_host !~ '^[A-Za-z0-9.-]+(:[0-9]{1,5})?$' then
      return null;
    end if;
    -- A development address keeps its scheme and port; anything public is https.
    if split_part(v_host, ':', 1) ~
       '^(localhost|127\.[0-9.]+|10\.[0-9.]+|192\.168\.[0-9.]+|172\.(1[6-9]|2[0-9]|3[01])\.[0-9.]+)$'
    then
      v_proto := case when v_headers ->> 'x-forwarded-proto' = 'https' then 'https'
                      else 'http' end;
      v_port := v_headers ->> 'x-forwarded-port';
      if v_host !~ ':' and v_port ~ '^[0-9]{1,5}$' and v_port not in ('80', '443') then
        v_host := v_host || ':' || v_port;
      end if;
      v_base := v_proto || '://' || v_host;
    else
      v_base := 'https://' || split_part(v_host, ':', 1);
    end if;
  end if;
  return v_base || '/storage/v1/object/public/' || p_bucket || '/' || p_path;
end $$;

---------------------------------------------------------------------------
-- Messages about dates
---------------------------------------------------------------------------
update public.notification_templates
set title = 'You''re meeting {name}', body = '{time}. Open Mila for the place.'
where kind = 'date_booked' and channel = 'push';
update public.notification_templates
set title = 'Your date with {name} is coming up',
    body = '{time}. Check the place before you go.'
where kind = 'date_reminder' and channel = 'push';
insert into public.notification_templates (kind, title, body, route, category, critical) values
  ('booking_expired', 'The time to book ran out', 'Open Mila to see what happens next.',
   '/dates/{date_id}', 'general', false);

---------------------------------------------------------------------------
-- Places
---------------------------------------------------------------------------
-- False when the time is full, cancelled or past.
create function public.slot_take(p_slot_id uuid) returns boolean
language sql security definer set search_path = '' as $$
  with taken as (
    update public.venue_slots s set booked = s.booked + 1
    where s.id = p_slot_id and s.booked < s.capacity and s.cancelled_at is null
      and s.starts_at > now()
    returning 1)
  select exists (select 1 from taken);
$$;

create function public.slot_return(p_slot_id uuid) returns void
language sql security definer set search_path = '' as $$
  update public.venue_slots set booked = booked - 1 where id = p_slot_id and booked > 0;
$$;

-- Deleting an account deletes its dates; the places they took come back.
create function public.dates_release_on_delete() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if old.slot_id is not null and old.status <> 'cancelled' then
    perform public.slot_return(old.slot_id);
  end if;
  return old;
end $$;
create trigger dates_release_on_delete before delete on public.dates
  for each row execute function public.dates_release_on_delete();

---------------------------------------------------------------------------
-- Which times to offer
---------------------------------------------------------------------------
create function public.travel_minutes(p_from uuid, p_to uuid) returns int
language sql stable security definer set search_path = '' as $$
  select case when p_from = p_to then 10 else
    (select t.minutes::int from public.area_travel_minutes t
     where t.from_area = p_from and t.to_area = p_to) end;
$$;

-- Whether this member already has a time within three hours of p_at, not
-- counting the date that belongs to p_except_intro.
create function public.has_date_near(p_user_id uuid, p_at timestamptz, p_except_intro uuid)
returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1
    from public.introductions i
    join public.dates d on d.intro_id = i.id
    join public.venue_slots s on s.id = d.slot_id
    where p_user_id in (i.a_id, i.b_id) and i.id is distinct from p_except_intro
      and d.status in ('pending_slot', 'pending_payment', 'booked')
      and s.starts_at > p_at - interval '3 hours' and s.starts_at < p_at + interval '3 hours');
$$;

-- Every time this pair could be offered now: active cafés of their city and
-- world, 24 hours to 7 days ahead, with a place free.
create function public.open_slots(p_intro_id uuid)
returns table (slot_id uuid, venue_id uuid, starts_at timestamptz, travel int, part text)
language sql stable security definer set search_path = '' as $$
  select s.id, s.venue_id, s.starts_at,
    greatest(coalesce(public.travel_minutes(a.area_id, v.area_id), 999),
             coalesce(public.travel_minutes(b.area_id, v.area_id), 999)),
    case
      when extract(isodow from s.starts_at at time zone c.timezone) in (6, 7)
        and (s.starts_at at time zone c.timezone)::time between time '10:00' and time '17:00'
        then 'weekend'
      when extract(isodow from s.starts_at at time zone c.timezone) <= 5
        and (s.starts_at at time zone c.timezone)::time between time '18:00' and time '21:00'
        then 'weekday'
    end
  from public.introductions i
  join public.profiles a on a.id = i.a_id
  join public.profiles b on b.id = i.b_id
  join public.cities c on c.code = i.city_code
  join public.venues v on v.city_code = i.city_code and v.is_active and v.is_test = a.is_test
  join public.venue_slots s on s.venue_id = v.id
  where i.id = p_intro_id and s.cancelled_at is null and s.booked < s.capacity
    and s.starts_at >= now() + interval '24 hours' and s.starts_at <= now() + interval '7 days'
    and not public.has_date_near(i.a_id, s.starts_at, i.id)
    and not public.has_date_near(i.b_id, s.starts_at, i.id);
$$;

-- Up to two: one weekend daytime and one weekday evening where there are such,
-- the shortest longer journey first, at different cafés if possible.
create function public.pick_slots(p_intro_id uuid, p_exclude uuid[] default '{}')
returns uuid[]
language plpgsql stable security definer set search_path = '' as $$
declare
  v_ids uuid[] := array[]::uuid[];
  v_venues uuid[] := array[]::uuid[];
  v_part text;
  v_row record;
begin
  foreach v_part in array array['weekend', 'weekday'] loop
    select o.* into v_row from public.open_slots(p_intro_id) o
    where o.part = v_part and o.slot_id <> all (coalesce(p_exclude, '{}') || v_ids)
    order by (o.venue_id = any (v_venues)), o.travel, o.starts_at, o.slot_id
    limit 1;
    if found then
      v_ids := v_ids || v_row.slot_id;
      v_venues := v_venues || v_row.venue_id;
    end if;
  end loop;
  while cardinality(v_ids) < 2 loop
    select o.* into v_row from public.open_slots(p_intro_id) o
    where o.slot_id <> all (coalesce(p_exclude, '{}') || v_ids)
    order by (o.venue_id = any (v_venues)), o.travel, o.starts_at, o.slot_id
    limit 1;
    exit when not found;
    v_ids := v_ids || v_row.slot_id;
    v_venues := v_venues || v_row.venue_id;
  end loop;
  return v_ids;
end $$;

-- Whether one of the pair could take this time now. Offers are drawn a day or
-- more ahead; one already offered stays bookable until 13 hours before it.
create function public.slot_bookable(p_slot_id uuid, p_intro_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1
    from public.venue_slots s
    join public.venues v on v.id = s.venue_id
    join public.introductions i on i.id = p_intro_id
    where s.id = p_slot_id and s.cancelled_at is null and s.booked < s.capacity and v.is_active
      and s.starts_at > now() + interval '13 hours'
      and not public.has_date_near(i.a_id, s.starts_at, i.id)
      and not public.has_date_near(i.b_id, s.starts_at, i.id));
$$;

-- A mutual yes: a date with times to choose from (replaces 0017's).
create or replace function public.create_date(p_intro_id uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid;
  v_offers uuid[] := public.pick_slots(p_intro_id);
begin
  insert into public.dates (intro_id, offered_slot_ids, mutual_at, book_by, no_slots_since)
  values (p_intro_id, v_offers, now(),
    now() + make_interval(hours => (public.cfg('booking_window_hours') #>> '{}')::int),
    case when cardinality(v_offers) = 0 then now() end)
  on conflict (intro_id) do nothing
  returning id into v_id;
  if v_id is null then
    select d.id into v_id from public.dates d where d.intro_id = p_intro_id;
  end if;
  return v_id;
end $$;

---------------------------------------------------------------------------
-- Who pays
---------------------------------------------------------------------------
create function public.payments_on() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((public.cfg('payments_enabled') #>> '{}')::boolean, false);
$$;

create function public.owes_date_pass(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select not (public.cfg('date_pass_free_genders') ? p.gender::text)
    from public.profiles p where p.id = p_user_id), false);
$$;

-- One person pays: the one who picked if both would, else whoever does. Null
-- when nobody does.
create function public.date_payer(p_picker uuid, p_other uuid) returns uuid
language sql stable security definer set search_path = '' as $$
  select case
    when not public.payments_on() then null
    when public.owes_date_pass(p_picker) then p_picker
    when public.owes_date_pass(p_other) then p_other
  end;
$$;

---------------------------------------------------------------------------
-- What a member sees
---------------------------------------------------------------------------
-- By id: a function over the row type would show up as a column of the table.
create function public.venue_json(p_venue_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', v.id,
    'name', v.name,
    'address', v.address,
    'area', (select a.name from public.areas a where a.id = v.area_id),
    'lat', extensions.st_y(v.location::extensions.geometry),
    'lng', extensions.st_x(v.location::extensions.geometry),
    'first_date_menu', v.first_date_menu,
    'photo_url', public.public_file_url('venue-assets', v.photo_path))
  from public.venues v where v.id = p_venue_id;
$$;

create function public.slot_json(p_slot_id uuid, p_viewer uuid, p_available boolean)
returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'slot_id', s.id,
    'venue', public.venue_json(v.id),
    'starts_at', s.starts_at,
    'duration_min', s.duration_min,
    'my_travel_minutes',
      (select public.travel_minutes(p.area_id, v.area_id) from public.profiles p
       where p.id = p_viewer),
    'available', p_available)
  from public.venue_slots s join public.venues v on v.id = s.venue_id
  where s.id = p_slot_id;
$$;

-- The chat of a date, for the card. 0021 fills this in.
create function public.date_chat_state(
  p_date_id uuid, p_user_id uuid,
  out conversation_id uuid, out chat_open boolean, out unread int
)
language sql stable security definer set search_path = '' as $$
  select null::uuid, false, 0;
$$;

-- What the canceller's own payment for this date would get back now.
create function public.refund_due(p_date_id uuid, p_canceller uuid) returns text
language sql stable security definer set search_path = '' as $$
  select case
    when not exists (select 1 from public.payments p
                     where p.date_id = p_date_id and p.user_id = p_canceller
                       and p.purpose = 'date_pass' and p.status = 'captured')
      then 'not_applicable'
    when coalesce((select s.starts_at - now() > interval '6 hours'
                   from public.dates d join public.venue_slots s on s.id = d.slot_id
                   where d.id = p_date_id), true)
      then 'full'
    else 'none'
  end;
$$;

-- The refund of a payment, or null.
create function public.refund_json(p_payment_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('amount_paise', r.amount_paise, 'status', r.status)
  from public.refunds r where r.payment_id = p_payment_id
  order by r.created_at desc, r.id desc limit 1;
$$;

-- The "DateCard" shape for one of the two. Callers have checked that the viewer
-- is one of them.
create function public.date_card(p_date_id uuid, p_viewer uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_date public.dates;
  v_intro public.introductions;
  v_other uuid;
  v_slot public.venue_slots;
  v_tz text;
  v_payment public.payments;
  v_live boolean;
  v_other_ok boolean;
  v_step text;
  v_payer text;
  v_chat record;
  v_paid boolean;
  v_can_cancel boolean;
  v_given boolean;
begin
  select * into v_date from public.dates d where d.id = p_date_id;
  select * into v_intro from public.introductions i where i.id = v_date.intro_id;
  v_other := case when v_intro.a_id = p_viewer then v_intro.b_id else v_intro.a_id end;
  select c.timezone into v_tz from public.cities c where c.code = v_intro.city_code;
  if v_date.slot_id is not null then
    select * into v_slot from public.venue_slots s where s.id = v_date.slot_id;
  end if;
  v_live := v_date.slot_id is not null and (v_date.status = 'pending_payment'
    or (v_date.status = 'pending_slot' and v_date.held_until > now()));
  v_live := coalesce(v_live, false);
  v_other_ok := public.member_can_meet(v_other)
    and not public.pair_is_blocked(p_viewer, v_other);
  v_given := exists (select 1 from public.feedback f
                     where f.date_id = v_date.id and f.user_id = p_viewer);

  v_step := case v_date.status
    when 'pending_payment' then
      case when v_date.payer_id = p_viewer then 'pay' else 'wait_for_payment' end
    when 'booked' then case
      when v_slot.starts_at + interval '3 hours' <= now() then
        case when v_given then 'completed' else 'feedback_due' end
      when (v_slot.starts_at at time zone v_tz)::date = (now() at time zone v_tz)::date
        or v_slot.starts_at - interval '3 hours' <= now() then 'today'
      else 'booked' end
    when 'pending_slot' then case
      when v_live then
        case when v_date.held_by = p_viewer then 'wait_for_other' else 'confirm_slot' end
      when v_other_ok and v_date.book_by > now() and exists (
          select 1 from unnest(v_date.offered_slot_ids) as o(id)
          where public.slot_bookable(o.id, v_intro.id)) then 'choose_slot'
      else 'no_slots_yet' end
    else v_date.status::text
  end;

  v_payer := case
    when v_date.payer_id is not null then
      case when v_date.payer_id = p_viewer then 'me' else 'other' end
    when v_date.status not in ('pending_slot', 'pending_payment') or not public.payments_on()
      then 'nobody'
    when public.owes_date_pass(p_viewer) and public.owes_date_pass(v_other) then
      case when not v_live then 'first_to_pick'
           when v_date.picked_by = p_viewer then 'me' else 'other' end
    when public.owes_date_pass(p_viewer) then 'me'
    when public.owes_date_pass(v_other) then 'other'
    else 'nobody'
  end;

  -- Only ever the viewer's own payment.
  select * into v_payment from public.payments p
  where p.date_id = v_date.id and p.user_id = p_viewer and p.purpose = 'date_pass'
  order by (p.status = 'captured') desc, p.created_at desc, p.id desc limit 1;

  v_paid := exists (select 1 from public.payments p
                    where p.date_id = v_date.id and p.user_id = p_viewer
                      and p.purpose = 'date_pass' and p.status = 'captured');
  v_can_cancel := v_date.status in ('pending_slot', 'pending_payment', 'booked')
    and (v_slot.id is null or v_slot.starts_at > now());

  select * into v_chat from public.date_chat_state(v_date.id, p_viewer);

  return jsonb_build_object(
    'date_id', v_date.id,
    'intro_id', v_date.intro_id,
    'other', public.member_card(v_other,
      not public.pair_is_blocked(p_viewer, v_other) and exists (
        select 1 from public.profiles p where p.id = v_other and p.deleted_at is null
          and p.onboarding_state not in ('banned', 'deleted'))),
    'status', v_date.status,
    'step', v_step,
    'slot', case when v_slot.id is not null
      and (v_live or v_date.status not in ('pending_slot', 'pending_payment')) then
      public.slot_json(v_slot.id, p_viewer, v_slot.cancelled_at is null) end,
    'held_by_me', case when v_live then coalesce(v_date.held_by = p_viewer, false) end,
    'held_until', case when v_live then
      case when v_date.status = 'pending_payment' then v_date.pay_by else v_date.held_until end end,
    'book_by', case when v_date.status = 'pending_slot' then v_date.book_by end,
    'payer', v_payer,
    'payment', case
      when v_payment.id is not null then jsonb_build_object(
        'payment_id', v_payment.id, 'amount_paise', v_payment.amount_paise, 'currency', 'INR',
        'status', v_payment.status, 'receipt_number', v_payment.invoice_number,
        'refund', public.refund_json(v_payment.id))
      when v_date.status = 'pending_payment' and v_date.payer_id = p_viewer then
        jsonb_build_object('payment_id', null,
          'amount_paise', (public.cfg('date_pass_price_paise') #>> '{}')::int,
          'currency', 'INR', 'status', null, 'receipt_number', null, 'refund', null)
    end,
    'conversation_id', v_chat.conversation_id,
    'chat_open', v_chat.chat_open,
    'unread', v_chat.unread,
    'cancelled_by', case when v_date.status = 'cancelled' then case
      when v_date.cancel_kind = 'venue' then 'venue'
      when v_date.cancel_kind = 'lapsed' then 'lapsed'
      when v_date.cancelled_by = p_viewer then 'me'
      when v_date.cancel_kind = 'member' then 'other'
      else 'mila' end end,
    'cancel_policy', jsonb_build_object(
      'can_cancel', v_can_cancel,
      'refund_if_i_cancel_now',
        case when v_can_cancel then public.refund_due(v_date.id, p_viewer)
             else 'not_applicable' end,
      'free_until', case when v_can_cancel and v_paid and v_slot.id is not null
                         then v_slot.starts_at - interval '6 hours' end),
    'checkin', (
      select jsonb_build_object('due_at', c.due_at, 'answered_at', c.answered_at,
                                'answer', c.answer)
      from public.date_checkins c where c.date_id = v_date.id and c.user_id = p_viewer),
    'feedback_given', v_given,
    'created_at', v_date.created_at);
end $$;

---------------------------------------------------------------------------
-- Telling people
---------------------------------------------------------------------------
-- A notification about a date, naming the other person.
create function public.tell_date(
  p_date_id uuid, p_user_id uuid, p_kind text, p_dedupe text,
  p_urgent boolean default false, p_channel public.notif_channel default 'push'
) returns void
language plpgsql security definer set search_path = '' as $$
declare v_row record;
begin
  select d.intro_id, o.first_name, s.starts_at into v_row
  from public.dates d
  join public.introductions i on i.id = d.intro_id
  join public.profiles o
    on o.id = case when i.a_id = p_user_id then i.b_id else i.a_id end
  join public.profiles me on me.id = p_user_id
    and me.onboarding_state not in ('banned', 'deleted')
  left join public.venue_slots s on s.id = d.slot_id
  where d.id = p_date_id;
  if not found then
    return;
  end if;
  perform public.enqueue_notification(p_user_id, p_kind,
    jsonb_build_object('date_id', p_date_id, 'intro_id', v_row.intro_id,
      'name', v_row.first_name, 'time', public.format_when(v_row.starts_at),
      'dedupe', p_dedupe),
    p_channel, now(), p_urgent);
end $$;

create function public.date_members(p_date_id uuid) returns setof uuid
language sql stable security definer set search_path = '' as $$
  select m from public.dates d
  join public.introductions i on i.id = d.intro_id,
  lateral (values (i.a_id), (i.b_id)) as x(m)
  where d.id = p_date_id;
$$;

---------------------------------------------------------------------------
-- The machine
---------------------------------------------------------------------------
-- Money back by the rules: all of it, except to someone who cancels their own
-- date within six hours of it. WP4 sends these to the payment provider.
create function public.start_refunds(p_date_id uuid, p_canceller uuid, p_reason text)
returns void
language sql security definer set search_path = '' as $$
  insert into public.refunds (payment_id, amount_paise, reason)
  select p.id, p.amount_paise,
    case when p.user_id = p_canceller then 'cancelled_in_time' else p_reason end
  from public.payments p
  where p.date_id = p_date_id and p.purpose = 'date_pass' and p.status = 'captured'
    and p.amount_paise > 0
    and (p_canceller is null or p.user_id is distinct from p_canceller
         or public.refund_due(p_date_id, p_canceller) = 'full')
    and not exists (select 1 from public.refunds r
                    where r.payment_id = p.id and r.status <> 'failed');
$$;

-- Ends a date: the place goes back, money is returned by the rules, and the
-- other person is told. Callers have locked the introduction and the date.
create function public.cancel_booking(
  p_date_id uuid, p_kind text, p_canceller uuid default null, p_reason text default null
) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_date public.dates;
  v_urgent boolean;
  v_member uuid;
begin
  select * into v_date from public.dates d where d.id = p_date_id for update;
  if v_date.status is null
     or v_date.status not in ('pending_slot', 'pending_payment', 'booked') then
    return;
  end if;
  v_urgent := coalesce((select s.starts_at < now() + interval '24 hours'
                        from public.venue_slots s where s.id = v_date.slot_id), false);
  perform public.start_refunds(p_date_id, p_canceller, case p_kind
    when 'venue' then 'venue_cancelled'
    when 'safety' then 'safety'
    when 'member' then 'cancelled_by_other'
    when 'account' then 'cancelled_by_other'
    else 'support' end);
  if v_date.slot_id is not null then
    perform public.slot_return(v_date.slot_id);
  end if;
  update public.dates d set
    status = 'cancelled', cancel_kind = p_kind, cancelled_by = p_canceller,
    cancel_reason = p_reason, cancelled_at = now(),
    -- Only a confirmed time is worth remembering.
    slot_id = case when d.status = 'booked' then d.slot_id end,
    held_by = null, held_until = null, pay_by = null, no_slots_since = null
  where d.id = p_date_id;

  for v_member in select public.date_members(p_date_id) loop
    if v_member is distinct from p_canceller then
      perform public.tell_date(p_date_id, v_member,
        case when p_kind = 'lapsed' then 'booking_expired' else 'date_cancelled' end,
        p_date_id::text, v_urgent);
    end if;
  end loop;
end $$;

-- The held time is gone: hand it back and offer others, or give up when the
-- booking window has passed. p_keep is an offered time somebody is taking right
-- now, which stays. Callers have locked the introduction and the date.
create function public.reopen_booking(
  p_date_id uuid, p_now timestamptz default now(), p_keep uuid default null
) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_date public.dates;
  v_offers uuid[];
  v_released uuid;
begin
  select * into v_date from public.dates d where d.id = p_date_id for update;
  if v_date.book_by <= p_now then
    perform public.cancel_booking(p_date_id, 'lapsed');
    return 'expired';
  end if;
  v_released := v_date.slot_id;
  if v_released is not null then
    perform public.slot_return(v_released);
  end if;
  update public.dates d set status = 'pending_slot', slot_id = null, held_by = null,
    held_until = null, pay_by = null, payer_id = null, picked_by = null
  where d.id = p_date_id;

  v_offers := public.pick_slots(v_date.intro_id,
    v_date.offered_slot_ids || coalesce(v_released, '00000000-0000-0000-0000-000000000000'));
  if p_keep = any (v_date.offered_slot_ids) and p_keep is distinct from v_released
     and public.slot_bookable(p_keep, v_date.intro_id) then
    v_offers := (p_keep || v_offers)[1:2];
  end if;
  -- Too few new ones: what was offered before and still works fills the gap.
  if cardinality(v_offers) < 2 then
    v_offers := v_offers || array(
      select o.id from unnest(v_date.offered_slot_ids) as o(id)
      where o.id is distinct from v_released and o.id <> all (v_offers)
        and public.slot_bookable(o.id, v_date.intro_id)
      limit 2 - cardinality(v_offers));
  end if;
  update public.dates d set offered_slot_ids = v_offers, offers_round = d.offers_round + 1,
    no_slots_since = case when cardinality(v_offers) = 0 then p_now end
  where d.id = p_date_id;
  return 'reopened';
end $$;

-- The date is on. Payments call this when the money arrives.
create function public.confirm_booking(p_date_id uuid, p_actor uuid default null)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_date public.dates;
  v_member uuid;
begin
  update public.dates d set status = 'booked', confirmed_at = now(), pay_by = null,
    held_until = null, no_slots_since = null
  where d.id = p_date_id and d.status in ('pending_slot', 'pending_payment')
    and d.slot_id is not null
  returning * into v_date;
  if v_date.id is null then
    return;
  end if;
  for v_member in select public.date_members(p_date_id) loop
    perform public.tell_date(p_date_id, v_member, 'date_booked',
      p_date_id::text || ':' || v_date.slot_id::text || ':' || v_date.offers_round, false,
      case when v_member = p_actor then 'in_app' else 'push' end::public.notif_channel);
  end loop;
end $$;

-- Locks the introduction, then the date, of a date the member belongs to.
create function public.lock_my_date(p_date_id uuid, p_user_id uuid) returns public.dates
language plpgsql security definer set search_path = '' as $$
declare
  v_intro uuid;
  v_date public.dates;
begin
  select i.id into v_intro
  from public.dates d join public.introductions i on i.id = d.intro_id
  where d.id = p_date_id and p_user_id in (i.a_id, i.b_id);
  if v_intro is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such date.';
  end if;
  perform 1 from public.introductions i where i.id = v_intro for update;
  select * into v_date from public.dates d where d.id = p_date_id for update;
  return v_date;
end $$;

create function public.other_of_date(p_date_id uuid, p_user_id uuid) returns uuid
language sql stable security definer set search_path = '' as $$
  select m from public.date_members(p_date_id) as x(m) where m <> p_user_id;
$$;

---------------------------------------------------------------------------
-- Member RPCs
---------------------------------------------------------------------------
create function public.get_dates() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_uid uuid := public.require_member();
begin
  return (
    with mine as (
      select d.id, d.status, d.created_at, d.cancelled_at, s.starts_at,
        d.status in ('completed', 'no_show', 'cancelled')
          or (d.status = 'booked' and s.starts_at + interval '3 hours' <= now()
              and exists (select 1 from public.feedback f
                          where f.date_id = d.id and f.user_id = v_uid)) as done,
        case when i.a_id = v_uid then i.b_id else i.a_id end as other
      from public.dates d
      join public.introductions i on i.id = d.intro_id and v_uid in (i.a_id, i.b_id)
      left join public.venue_slots s on s.id = d.slot_id
    ),
    past as (
      select m.id, coalesce(m.starts_at, m.cancelled_at, m.created_at) as at from mine m
      where m.done
        -- A blocked person's old dates disappear, unless money was involved.
        and (not public.pair_is_blocked(v_uid, m.other) or exists (
          select 1 from public.payments p where p.date_id = m.id and p.user_id = v_uid))
      order by 2 desc limit 50
    )
    select jsonb_build_object(
      'upcoming', coalesce((
        select jsonb_agg(public.date_card(m.id, v_uid)
                         order by coalesce(m.starts_at, m.created_at), m.id)
        from mine m where not m.done), '[]'::jsonb),
      'past', coalesce((
        select jsonb_agg(public.date_card(p.id, v_uid) order by p.at desc, p.id)
        from past p), '[]'::jsonb)));
end $$;
grant execute on function public.get_dates() to authenticated;

create function public.get_date(date_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_uid uuid := public.require_member();
begin
  if not exists (select 1 from public.date_members(get_date.date_id) as x(m) where m = v_uid)
  then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such date.';
  end if;
  return public.date_card(get_date.date_id, v_uid);
end $$;
grant execute on function public.get_date(uuid) to authenticated;

-- The times on offer. While one is held, only that one can be taken.
create function public.date_options(p_date_id uuid, p_viewer uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_date public.dates;
  v_live boolean;
begin
  select * into v_date from public.dates d where d.id = p_date_id;
  v_live := coalesce(v_date.slot_id is not null and (v_date.status = 'pending_payment'
    or v_date.held_until > now()), false);
  return jsonb_build_object(
    'date', public.date_card(p_date_id, p_viewer),
    'options', coalesce((
      select jsonb_agg(public.slot_json(s.id, p_viewer, case
          when v_live then s.id = v_date.slot_id
          else v_date.book_by > now() and public.slot_bookable(s.id, v_date.intro_id) end)
        order by s.starts_at, s.id)
      from public.venue_slots s
      where s.id = any (v_date.offered_slot_ids)), '[]'::jsonb));
end $$;

create function public.get_date_options(date_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_member();
  v_status public.date_status;
begin
  select d.status into v_status from public.dates d
  where d.id = get_date_options.date_id
    and exists (select 1 from public.date_members(d.id) as x(m) where m = v_uid);
  if v_status is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such date.';
  elsif v_status not in ('pending_slot', 'pending_payment') then
    raise exception using errcode = 'P0001', message = 'not_open',
      detail = 'This date isn''t choosing a time.';
  end if;
  return public.date_options(get_date_options.date_id, v_uid);
end $$;
grant execute on function public.get_date_options(uuid) to authenticated;

-- The first call holds a time; the other person's call with the same time
-- confirms it (and, when a date pass is due, waits for the payment).
create function public.book_date(date_id uuid, slot_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_consented_member();
  v_date_id uuid := book_date.date_id;
  v_slot_id uuid := book_date.slot_id;
  v_date public.dates;
  v_intro public.introductions;
  v_other uuid;
  v_slot public.venue_slots;
  v_payer uuid;
  v_member uuid;
begin
  -- One booking per member at a time, so two at once can't both pass the
  -- clash check. Taken in one order, before any row lock.
  for v_member in select m from public.date_members(v_date_id) as x(m) order by m loop
    perform pg_advisory_xact_lock(hashtextextended('mila-date:' || v_member::text, 0));
  end loop;
  v_date := public.lock_my_date(v_date_id, v_uid);
  select * into v_intro from public.introductions i where i.id = v_date.intro_id;
  v_other := case when v_intro.a_id = v_uid then v_intro.b_id else v_intro.a_id end;

  -- A repeat of what already happened gets the same answer.
  if v_date.slot_id = v_slot_id and v_date.status in ('booked', 'pending_payment') then
    return jsonb_build_object('date', public.date_card(v_date.id, v_uid),
      'needs_payment', v_date.status = 'pending_payment' and v_date.payer_id = v_uid);
  end if;
  if v_date.status <> 'pending_slot' then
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

  -- A hold that ran out, before the clock got to it.
  if v_date.slot_id is not null and v_date.held_until <= clock_timestamp() then
    if v_date.slot_id = v_slot_id then
      raise exception using errcode = 'P0001', message = 'hold_expired',
        detail = 'That hold ran out. Pick a time again.';
    end if;
    perform public.reopen_booking(v_date.id, now(), v_slot_id);
    select * into v_date from public.dates d where d.id = v_date.id;
    if v_date.status <> 'pending_slot' then
      raise exception using errcode = 'P0001', message = 'not_open',
        detail = 'The time to book this date has passed.';
    end if;
  end if;

  if v_date.slot_id is not null then
    if v_date.slot_id <> v_slot_id then
      raise exception using errcode = 'P0001', message = 'other_slot_held',
        detail = 'Another time is being held. Release it first.';
    end if;
    if v_date.held_by = v_uid then
      return jsonb_build_object('date', public.date_card(v_date.id, v_uid),
        'needs_payment', false);
    end if;
    -- The second person confirms.
    select * into v_slot from public.venue_slots s where s.id = v_slot_id;
    if v_slot.cancelled_at is not null or v_slot.starts_at <= now()
       or not exists (select 1 from public.venues v
                      where v.id = v_slot.venue_id and v.is_active) then
      raise exception using errcode = 'P0001', message = 'slot_taken',
        detail = 'That time is no longer possible.';
    end if;
    v_payer := public.date_payer(v_date.held_by, v_uid);
    if v_payer is not null then
      update public.dates d set status = 'pending_payment', payer_id = v_payer,
        pay_by = least(now() + make_interval(mins =>
          (public.cfg('payment_hold_minutes') #>> '{}')::int), v_slot.starts_at),
        held_until = least(now() + make_interval(mins =>
          (public.cfg('payment_hold_minutes') #>> '{}')::int), v_slot.starts_at)
      where d.id = v_date.id;
      return jsonb_build_object('date', public.date_card(v_date.id, v_uid),
        'needs_payment', v_payer = v_uid);
    end if;
    perform public.confirm_booking(v_date.id, v_uid);
    return jsonb_build_object('date', public.date_card(v_date.id, v_uid),
      'needs_payment', false);
  end if;

  -- The first pick.
  if v_date.book_by <= clock_timestamp() then
    raise exception using errcode = 'P0001', message = 'not_open',
      detail = 'The time to book this date has passed.';
  end if;
  if v_slot_id is null or not (v_slot_id = any (v_date.offered_slot_ids)) then
    raise exception using errcode = 'P0001', message = 'not_offered',
      detail = 'Pick one of the times offered.';
  end if;
  select * into v_slot from public.venue_slots s where s.id = v_slot_id;
  if public.has_date_near(v_uid, v_slot.starts_at, v_intro.id)
     or public.has_date_near(v_other, v_slot.starts_at, v_intro.id) then
    raise exception using errcode = 'P0001', message = 'slot_taken',
      detail = 'One of you has another date around then. Pick another time.';
  end if;
  if not public.slot_bookable(v_slot_id, v_intro.id) or not public.slot_take(v_slot_id) then
    raise exception using errcode = 'P0001', message = 'slot_taken',
      detail = 'That time has just gone. Pick another.';
  end if;
  update public.dates d set slot_id = v_slot_id, held_by = v_uid, picked_by = v_uid,
    -- Long enough to answer, and over well before the date itself.
    held_until = least(now() + make_interval(hours =>
      (public.cfg('slot_hold_hours') #>> '{}')::int), v_slot.starts_at - interval '12 hours'),
    no_slots_since = null
  where d.id = v_date.id
  returning * into v_date;
  perform public.tell_date(v_date.id, v_other, 'slot_held',
    v_date.id::text || ':' || v_date.offers_round || ':' || v_slot_id::text,
    v_date.held_until < now() + interval '11 hours');
  return jsonb_build_object('date', public.date_card(v_date.id, v_uid), 'needs_payment', false);
end $$;
grant execute on function public.book_date(uuid, uuid) to authenticated;

-- Either person lets a held time go.
create function public.release_slot(date_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_consented_member();
  v_date public.dates := public.lock_my_date(release_slot.date_id, v_uid);
  v_other uuid := public.other_of_date(v_date.id, v_uid);
begin
  if v_date.status in ('pending_slot', 'pending_payment') and v_date.slot_id is not null then
    if public.reopen_booking(v_date.id) = 'reopened' then
      perform public.tell_date(v_date.id, v_other, 'slot_released',
        v_date.id::text || ':' || (v_date.offers_round + 1));
    end if;
  elsif v_date.status <> 'pending_slot' then
    raise exception using errcode = 'P0001', message = 'not_open',
      detail = 'There is no held time to release.';
  end if;
  return public.date_card(v_date.id, v_uid);
end $$;
grant execute on function public.release_slot(uuid) to authenticated;

-- Other times, twice per date, while nobody holds one.
create function public.request_new_times(date_id uuid) returns jsonb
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
  if v_date.times_requested >= 2 then
    raise exception using errcode = 'P0001', message = 'no_more_offers',
      detail = 'You''ve seen all the times we can offer. Pick one of these.';
  end if;
  v_new := public.pick_slots(v_date.intro_id, v_date.offered_slot_ids);
  if cardinality(v_new) = 0 then
    raise exception using errcode = 'P0001', message = 'no_more_offers',
      detail = 'There are no other times right now.';
  end if;
  update public.dates d set offered_slot_ids = v_new, offers_round = d.offers_round + 1,
    -- Drawing the first times a date ever had does not count against them.
    times_requested = d.times_requested
      + case when cardinality(d.offered_slot_ids) > 0 then 1 else 0 end,
    no_slots_since = null
  where d.id = v_date.id;
  return public.date_options(v_date.id, v_uid);
end $$;
grant execute on function public.request_new_times(uuid) to authenticated;

-- expected_refund is what the member was shown; if the rules now give another
-- answer, nothing is cancelled and they are asked again.
create function public.cancel_date(
  date_id uuid, reason text default null, expected_refund text default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_member();
  v_reason text := nullif(btrim(coalesce(cancel_date.reason, '')), '');
  v_date public.dates;
  v_refund text;
begin
  if char_length(v_reason) > 300 then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = 'Keep it under 300 characters.';
  end if;
  v_date := public.lock_my_date(cancel_date.date_id, v_uid);
  if v_date.status = 'cancelled' and v_date.cancel_kind = 'member'
     and v_date.cancelled_by = v_uid then
    -- A repeat: what they were given the first time.
    v_refund := case
      when exists (select 1 from public.payments p join public.refunds r on r.payment_id = p.id
                   where p.date_id = v_date.id and p.user_id = v_uid) then 'full'
      when exists (select 1 from public.payments p
                   where p.date_id = v_date.id and p.user_id = v_uid
                     and p.status = 'captured') then 'none'
      else 'not_applicable' end;
  else
    if v_date.status not in ('pending_slot', 'pending_payment', 'booked') then
      raise exception using errcode = 'P0001', message = 'not_open',
        detail = 'This date has already ended.';
    end if;
    if exists (select 1 from public.venue_slots s
               where s.id = v_date.slot_id and s.starts_at <= now()) then
      raise exception using errcode = 'P0001', message = 'too_late',
        detail = 'This date has already started.';
    end if;
    v_refund := public.refund_due(v_date.id, v_uid);
    if v_refund is distinct from cancel_date.expected_refund then
      raise exception using errcode = 'P0001', message = 'refund_changed',
        detail = 'The refund for cancelling has changed. Check it and try again.';
    end if;
    perform public.cancel_booking(v_date.id, 'member', v_uid, v_reason);
  end if;
  return jsonb_build_object('date', public.date_card(v_date.id, v_uid), 'refund', v_refund);
end $$;
grant execute on function public.cancel_date(uuid, text, text) to authenticated;

---------------------------------------------------------------------------
-- The clock
---------------------------------------------------------------------------
-- Free times at a city's real cafés in the next seven days; fewer than six
-- raises an alert.
create function public.check_slot_supply(p_city text, p_now timestamptz default now())
returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_free int;
  v_name text;
  v_wanted boolean;
begin
  select c.name, c.weekly_matching_open or exists (
      select 1 from public.venues v
      where v.city_code = c.code and v.is_active and not v.is_test)
    into v_name, v_wanted
  from public.cities c where c.code = p_city;
  select coalesce(sum(s.capacity - s.booked), 0)::int into v_free
  from public.venue_slots s join public.venues v on v.id = s.venue_id
  where v.city_code = p_city and v.is_active and not v.is_test and s.cancelled_at is null
    and s.starts_at > p_now and s.starts_at <= p_now + interval '7 days';
  if v_wanted and v_free < 6 then
    perform public.raise_alert('slots_low', 'warn', 'slots_low:' || p_city,
      format('Fewer than 6 free café times in the next 7 days in %s. Add times under Venues.',
             v_name));
  else
    perform public.resolve_alert('slots_low:' || p_city);
  end if;
  return v_free;
end $$;

-- Runs every minute. Each date is handled on its own, so one that fails does
-- not stop the rest; anything being booked right now is left for next time.
create function public.date_clock(p_now timestamptz default now()) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_row record;
  v_date public.dates;
  v_member uuid;
  v_city record;
  v_keep uuid[];
  v_new uuid[];
  v_lapsed int := 0;
  v_expired int := 0;
  v_refreshed int := 0;
  v_completed int := 0;
  v_day_at timestamptz;
begin
  if not pg_try_advisory_xact_lock(hashtext('mila-date-clock')) then
    return '{}'::jsonb;
  end if;

  -- Holds and payment waits that ran out.
  for v_row in
    select d.id, d.intro_id from public.dates d
    where d.slot_id is not null
      and ((d.status = 'pending_slot' and d.held_until <= p_now)
        or (d.status = 'pending_payment' and d.pay_by <= p_now))
  loop
    begin
      perform 1 from public.introductions i where i.id = v_row.intro_id for update skip locked;
      continue when not found;
      select * into v_date from public.dates d where d.id = v_row.id for update;
      continue when v_date.slot_id is null or not coalesce(
        (v_date.status = 'pending_slot' and v_date.held_until <= p_now)
        or (v_date.status = 'pending_payment' and v_date.pay_by <= p_now), false);
      if public.reopen_booking(v_row.id, p_now) = 'reopened' then
        for v_member in select public.date_members(v_row.id) loop
          perform public.tell_date(v_row.id, v_member, 'booking_lapsed',
            v_row.id::text || ':' || (v_date.offers_round + 1));
        end loop;
        v_lapsed := v_lapsed + 1;
      else
        v_expired := v_expired + 1;
      end if;
    exception when others then
      raise warning 'date_clock: lapsing % failed: %', v_row.id, sqlerrm;
    end;
  end loop;

  -- Nobody holds a time and the booking window has passed.
  for v_row in
    select d.id, d.intro_id from public.dates d
    where d.status = 'pending_slot' and d.slot_id is null and d.book_by <= p_now
  loop
    begin
      perform 1 from public.introductions i where i.id = v_row.intro_id for update skip locked;
      continue when not found;
      select * into v_date from public.dates d where d.id = v_row.id for update;
      continue when v_date.status <> 'pending_slot' or v_date.slot_id is not null;
      perform public.cancel_booking(v_row.id, 'lapsed');
      v_expired := v_expired + 1;
    exception when others then
      raise warning 'date_clock: expiring % failed: %', v_row.id, sqlerrm;
    end;
  end loop;

  -- Dates with fewer than two usable times get more, as cafés add them.
  for v_row in
    select d.id, d.intro_id from public.dates d
    join public.introductions i on i.id = d.intro_id
    where d.status = 'pending_slot' and d.slot_id is null and d.book_by > p_now
      and public.member_can_meet(i.a_id) and public.member_can_meet(i.b_id)
      and not public.pair_is_blocked(i.a_id, i.b_id)
      and (select count(*) from unnest(d.offered_slot_ids) as o(id)
           where public.slot_bookable(o.id, d.intro_id)) < 2
  loop
    begin
      perform 1 from public.introductions i where i.id = v_row.intro_id for update skip locked;
      continue when not found;
      select * into v_date from public.dates d where d.id = v_row.id for update;
      continue when v_date.status <> 'pending_slot' or v_date.slot_id is not null;
      v_keep := array(select o.id from unnest(v_date.offered_slot_ids) as o(id)
                      where public.slot_bookable(o.id, v_date.intro_id));
      v_new := (v_keep || public.pick_slots(v_date.intro_id,
                  v_date.offered_slot_ids))[1:2];
      if cardinality(v_new) = 0 then
        update public.dates d set offered_slot_ids = v_new,
          no_slots_since = coalesce(d.no_slots_since, p_now)
        where d.id = v_row.id
          and (d.offered_slot_ids <> v_new or d.no_slots_since is null);
      elsif v_new <> v_date.offered_slot_ids then
        update public.dates d set offered_slot_ids = v_new, no_slots_since = null,
          offers_round = d.offers_round + 1
        where d.id = v_row.id;
        v_refreshed := v_refreshed + 1;
        -- They were told there was nothing; now there is.
        if v_date.no_slots_since is not null then
          for v_member in select public.date_members(v_row.id) loop
            perform public.tell_date(v_row.id, v_member, 'slots_ready',
              v_row.id::text || ':' || (v_date.offers_round + 1));
          end loop;
        end if;
      end if;
    exception when others then
      raise warning 'date_clock: offering for % failed: %', v_row.id, sqlerrm;
    end;
  end loop;

  -- Booked dates: a reminder the evening before and two hours before, and the
  -- end two days after.
  for v_row in
    select d.id, d.slot_id, d.confirmed_at, s.starts_at, c.timezone
    from public.dates d
    join public.introductions i on i.id = d.intro_id
    join public.cities c on c.code = i.city_code
    join public.venue_slots s on s.id = d.slot_id
    where d.status = 'booked' and s.starts_at > p_now
      and s.starts_at <= p_now + interval '48 hours'
  loop
    begin
      v_day_at := ((v_row.starts_at at time zone v_row.timezone)::date - 1 + time '18:00')
                  at time zone v_row.timezone;
      for v_member in select public.date_members(v_row.id) loop
        if p_now >= v_row.starts_at - interval '2 hours' then
          perform public.tell_date(v_row.id, v_member, 'date_reminder',
            v_row.id::text || ':' || v_row.slot_id::text || ':soon', true);
        -- Booked after that evening: the booking message said it all.
        elsif p_now >= v_day_at and coalesce(v_row.confirmed_at, '-infinity') < v_day_at then
          perform public.tell_date(v_row.id, v_member, 'date_reminder',
            v_row.id::text || ':' || v_row.slot_id::text || ':day');
        end if;
      end loop;
    exception when others then
      raise warning 'date_clock: reminding % failed: %', v_row.id, sqlerrm;
    end;
  end loop;

  -- WP6 replaces this with the no-show rules.
  update public.dates d set status = 'completed'
  from public.venue_slots s
  where s.id = d.slot_id and d.status = 'booked'
    and s.starts_at + interval '48 hours' <= p_now;
  get diagnostics v_completed = row_count;

  for v_city in select c.code, c.name from public.cities c loop
    if exists (
        select 1 from public.dates d
        join public.introductions i on i.id = d.intro_id
        join public.profiles p on p.id = i.a_id and not p.is_test
        where i.city_code = v_city.code and d.status = 'pending_slot'
          and d.no_slots_since <= p_now - interval '1 hour') then
      perform public.raise_alert('slots_none', 'warn', 'slots_none:' || v_city.code,
        format('A matched pair in %s has had no café time to pick for over an hour. '
               || 'Add times under Venues.', v_city.name));
    else
      perform public.resolve_alert('slots_none:' || v_city.code);
    end if;
    perform public.check_slot_supply(v_city.code, p_now);
  end loop;

  return jsonb_build_object('lapsed', v_lapsed, 'expired', v_expired,
    'refreshed', v_refreshed, 'completed', v_completed);
end $$;

select cron.schedule('date-clock', '* * * * *', 'select public.date_clock()');

---------------------------------------------------------------------------
-- Staff: cafés and their times
---------------------------------------------------------------------------
create function public.admin_venue_json(p_venue_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select public.venue_json(v.id) || jsonb_build_object(
    'city_code', v.city_code,
    'area_id', v.area_id,
    'photo_path', v.photo_path,
    'partner_id', v.partner_id,
    'partner_name', (select pt.name from public.partners pt where pt.id = v.partner_id),
    'is_active', v.is_active,
    'is_test', v.is_test,
    'created_at', v.created_at,
    'free_slots_7d', (
      select coalesce(sum(s.capacity - s.booked), 0)::int from public.venue_slots s
      where s.venue_id = v.id and s.cancelled_at is null
        and s.starts_at > now() and s.starts_at <= now() + interval '7 days'))
  from public.venues v where v.id = p_venue_id;
$$;

create function public.admin_venues() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(public.admin_venue_json(v.id) order by v.city_code, v.name, v.id)
    from public.venues v), '[]'::jsonb);
end $$;
grant execute on function public.admin_venues() to authenticated;

-- Creates a café (no id) or changes the fields given. The hint of an
-- invalid_venue error lists the fields that are wrong.
create function public.admin_venue_save(venue jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_in jsonb := admin_venue_save.venue;
  v_uuid constant text := '^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$';
  v_row public.venues;
  v_new boolean;
  v_bad text[] := array[]::text[];
  v_lat double precision;
  v_lng double precision;
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  if v_in is null or jsonb_typeof(v_in) <> 'object' then
    raise exception using errcode = 'P0001', message = 'invalid_venue',
      detail = 'Send the café''s details.';
  end if;
  v_new := coalesce(v_in ->> 'id', '') = '';
  if v_new then
    v_row.id := gen_random_uuid();
    v_row.is_active := true;
    v_row.is_test := false;
    v_row.created_at := now();
  else
    select * into v_row from public.venues v
    where v.id::text = lower(v_in ->> 'id') for update;
    if v_row.id is null then
      raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such café.';
    end if;
  end if;

  if v_in ? 'name' then v_row.name := btrim(v_in ->> 'name'); end if;
  if v_in ? 'address' then v_row.address := btrim(v_in ->> 'address'); end if;
  if v_in ? 'city_code' then v_row.city_code := v_in ->> 'city_code'; end if;
  if v_in ? 'first_date_menu' then
    v_row.first_date_menu := nullif(btrim(coalesce(v_in ->> 'first_date_menu', '')), '');
  end if;
  if v_in ? 'area_id' then
    v_row.area_id := case when v_in ->> 'area_id' ~ v_uuid then (v_in ->> 'area_id')::uuid end;
  end if;
  if v_in ? 'partner_id' then
    if v_in ->> 'partner_id' is null then
      v_row.partner_id := null;
    elsif v_in ->> 'partner_id' ~ v_uuid and exists (
        select 1 from public.partners pt where pt.id = (v_in ->> 'partner_id')::uuid) then
      v_row.partner_id := (v_in ->> 'partner_id')::uuid;
    else
      v_bad := v_bad || 'partner_id'::text;
    end if;
  end if;
  if v_in ? 'is_active' then
    if jsonb_typeof(v_in -> 'is_active') = 'boolean' then
      v_row.is_active := (v_in ->> 'is_active')::boolean;
    else
      v_bad := v_bad || 'is_active'::text;
    end if;
  end if;
  -- A café belongs to one world from the start.
  if v_in ? 'is_test' then
    if jsonb_typeof(v_in -> 'is_test') = 'boolean'
       and (v_new or (v_in ->> 'is_test')::boolean = v_row.is_test) then
      v_row.is_test := (v_in ->> 'is_test')::boolean;
    else
      v_bad := v_bad || 'is_test'::text;
    end if;
  end if;
  if v_in ? 'lat' or v_in ? 'lng' then
    if v_in ->> 'lat' is null and v_in ->> 'lng' is null then
      v_row.location := null;
    elsif jsonb_typeof(v_in -> 'lat') = 'number' and jsonb_typeof(v_in -> 'lng') = 'number' then
      v_lat := (v_in ->> 'lat')::double precision;
      v_lng := (v_in ->> 'lng')::double precision;
      if abs(v_lat) <= 90 and abs(v_lng) <= 180 then
        v_row.location := extensions.st_setsrid(extensions.st_makepoint(v_lng, v_lat), 4326)
                          ::extensions.geography;
      else
        v_bad := v_bad || 'lat'::text || 'lng'::text;
      end if;
    else
      v_bad := v_bad || 'lat'::text || 'lng'::text;
    end if;
  end if;
  if v_in ? 'photo_path' then
    v_row.photo_path := v_in ->> 'photo_path';
    if v_row.photo_path is not null
       and v_row.photo_path !~ ('^' || v_row.id::text || '/[A-Za-z0-9._-]{1,100}$') then
      v_bad := v_bad || 'photo_path'::text;
    end if;
  end if;

  if coalesce(char_length(v_row.name), 0) not between 1 and 80 then
    v_bad := v_bad || 'name'::text;
  end if;
  if coalesce(char_length(v_row.address), 0) not between 1 and 300 then
    v_bad := v_bad || 'address'::text;
  end if;
  if char_length(v_row.first_date_menu) > 500 then
    v_bad := v_bad || 'first_date_menu'::text;
  end if;
  if not exists (select 1 from public.cities c where c.code = v_row.city_code) then
    v_bad := v_bad || 'city_code'::text;
  end if;
  if not exists (select 1 from public.areas a
                 where a.id = v_row.area_id and a.city_code = v_row.city_code) then
    v_bad := v_bad || 'area_id'::text;
  end if;
  if cardinality(v_bad) > 0 then
    raise exception using errcode = 'P0001', message = 'invalid_venue',
      detail = 'Check ' || array_to_string(v_bad, ', ') || '.', hint = to_jsonb(v_bad)::text;
  end if;

  if v_new then
    insert into public.venues (id, partner_id, name, city_code, area_id, address, location,
      first_date_menu, is_active, is_test, photo_path, created_at)
    values (v_row.id, v_row.partner_id, v_row.name, v_row.city_code, v_row.area_id,
      v_row.address, v_row.location, v_row.first_date_menu, v_row.is_active, v_row.is_test,
      v_row.photo_path, v_row.created_at);
  else
    update public.venues v set partner_id = v_row.partner_id, name = v_row.name,
      city_code = v_row.city_code, area_id = v_row.area_id, address = v_row.address,
      location = v_row.location, first_date_menu = v_row.first_date_menu,
      is_active = v_row.is_active, photo_path = v_row.photo_path
    where v.id = v_row.id;
  end if;
  perform public.audit('staff', case when v_new then 'venue_created' else 'venue_changed' end,
    'venue', v_row.id::text);
  return public.admin_venue_json(v_row.id);
end $$;
grant execute on function public.admin_venue_save(jsonb) to authenticated;

create function public.venue_slot_list(p_venue_id uuid, p_from date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_tz text;
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  select c.timezone into v_tz from public.venues v join public.cities c on c.code = v.city_code
  where v.id = p_venue_id;
  if v_tz is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such café.';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', s.id, 'starts_at', s.starts_at,
      'duration_min', s.duration_min, 'capacity', s.capacity, 'booked', s.booked,
      'cancelled_at', s.cancelled_at) order by s.starts_at)
    from (
      select * from public.venue_slots s
      where s.venue_id = p_venue_id
        and s.starts_at >= coalesce(p_from::timestamp at time zone v_tz,
                                    now() - interval '1 day')
      order by s.starts_at limit 500) s), '[]'::jsonb);
end $$;

-- "from" is a reserved word, so the function with that parameter only passes on.
create function public.admin_venue_slots(venue_id uuid, "from" date default null)
returns jsonb
language sql stable security definer set search_path = '' as $$
  select public.venue_slot_list($1, $2);
$$;
grant execute on function public.admin_venue_slots(uuid, date) to authenticated;

-- Adds the same times on chosen weekdays for some weeks. Past times and ones
-- already there are skipped; a cancelled one comes back.
create function public.admin_venue_slots_bulk(
  venue_id uuid, weekdays int[], times text[], from_date date, weeks int, capacity int,
  duration_min int default 75
) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_venue public.venues;
  v_tz text;
  v_created int := 0;
  v_skipped int := 0;
  v_row record;
  v_free int;
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  select * into v_venue from public.venues v where v.id = admin_venue_slots_bulk.venue_id;
  if v_venue.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such café.';
  end if;
  if coalesce(cardinality(admin_venue_slots_bulk.weekdays), 0) not between 1 and 7
     or exists (select 1 from unnest(admin_venue_slots_bulk.weekdays) as d(n)
                where d.n is null or d.n not between 1 and 7)
     or coalesce(cardinality(admin_venue_slots_bulk.times), 0) not between 1 and 12
     or exists (select 1 from unnest(admin_venue_slots_bulk.times) as t(v)
                where t.v is null or t.v !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$')
     or admin_venue_slots_bulk.from_date is null
     or coalesce(admin_venue_slots_bulk.weeks, 0) not between 1 and 8
     or coalesce(admin_venue_slots_bulk.capacity, 0) not between 1 and 20
     or coalesce(admin_venue_slots_bulk.duration_min, 0) not between 15 and 240 then
    raise exception using errcode = 'P0001', message = 'invalid_venue',
      detail = 'Check the days, times (HH:MM), start date, weeks, places and length.';
  end if;
  select c.timezone into v_tz from public.cities c where c.code = v_venue.city_code;

  for v_row in
    select distinct (day.d::date + t.v::time) at time zone v_tz as starts_at
    from generate_series(admin_venue_slots_bulk.from_date::timestamp,
           admin_venue_slots_bulk.from_date::timestamp
             + make_interval(days => admin_venue_slots_bulk.weeks * 7 - 1),
           interval '1 day') as day(d),
         unnest(admin_venue_slots_bulk.times) as t(v)
    where extract(isodow from day.d)::int = any (admin_venue_slots_bulk.weekdays)
    order by 1
  loop
    if v_row.starts_at <= now() then
      v_skipped := v_skipped + 1;
      continue;
    end if;
    insert into public.venue_slots as s (venue_id, starts_at, duration_min, capacity)
    values (v_venue.id, v_row.starts_at, admin_venue_slots_bulk.duration_min,
            admin_venue_slots_bulk.capacity)
    on conflict (venue_id, starts_at) do update
      set cancelled_at = null, capacity = excluded.capacity,
          duration_min = excluded.duration_min
      where s.cancelled_at is not null and s.booked = 0;
    if found then
      v_created := v_created + 1;
    else
      v_skipped := v_skipped + 1;
    end if;
  end loop;

  if not v_venue.is_test then
    v_free := public.check_slot_supply(v_venue.city_code);
  end if;
  perform public.audit('staff', 'slots_added', 'venue', v_venue.id::text,
    jsonb_build_object('created', v_created, 'skipped', v_skipped));
  return jsonb_build_object('created', v_created, 'skipped', v_skipped,
    'free_next_7_days', v_free);
end $$;
grant execute on function public.admin_venue_slots_bulk(uuid, int[], text[], date, int, int, int)
  to authenticated;

-- The café can't take a time after all. Everyone on it is refunded in full and
-- offered other times.
create function public.admin_slot_cancel(slot_id uuid, reason text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_slot public.venue_slots;
  v_reason text := btrim(coalesce(admin_slot_cancel.reason, ''));
  v_row record;
  v_date public.dates;
  v_offers uuid[];
  v_member uuid;
  v_moved int := 0;
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  if char_length(v_reason) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 500 characters.';
  end if;
  select * into v_slot from public.venue_slots s where s.id = admin_slot_cancel.slot_id;
  if v_slot.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such time.';
  elsif v_slot.starts_at <= now() then
    raise exception using errcode = 'P0001', message = 'too_late',
      detail = 'That time has already started.';
  end if;

  -- Introductions and dates before the slot, the order everything else uses.
  perform 1 from public.introductions i
  where i.id in (select d.intro_id from public.dates d where d.slot_id = v_slot.id)
  order by i.id for update;
  perform 1 from public.dates d where d.slot_id = v_slot.id order by d.id for update;
  update public.venue_slots s set cancelled_at = coalesce(s.cancelled_at, now())
  where s.id = v_slot.id;

  for v_row in
    select d.id from public.dates d
    where d.slot_id = v_slot.id and d.status in ('pending_slot', 'pending_payment', 'booked')
    order by d.id
  loop
    select * into v_date from public.dates d where d.id = v_row.id for update;
    perform public.start_refunds(v_date.id, null, 'venue_cancelled');
    perform public.slot_return(v_slot.id);
    update public.dates d set status = 'pending_slot', slot_id = null, held_by = null,
      held_until = null, pay_by = null, payer_id = null, picked_by = null, confirmed_at = null,
      book_by = now() + make_interval(hours =>
        (public.cfg('booking_window_hours') #>> '{}')::int)
    where d.id = v_date.id;
    v_offers := public.pick_slots(v_date.intro_id, array[v_slot.id]);
    update public.dates d set offered_slot_ids = v_offers, offers_round = d.offers_round + 1,
      no_slots_since = case when cardinality(v_offers) = 0 then now() end
    where d.id = v_date.id;
    for v_member in select public.date_members(v_date.id) loop
      perform public.tell_date(v_date.id, v_member, 'date_changed',
        v_date.id::text || ':' || v_slot.id::text,
        v_slot.starts_at < now() + interval '24 hours');
    end loop;
    v_moved := v_moved + 1;
  end loop;

  perform public.audit('staff', 'slot_cancelled', 'venue_slot', v_slot.id::text,
    jsonb_build_object('reason', v_reason, 'dates_moved', v_moved));
  return jsonb_build_object('dates_moved', v_moved);
end $$;
grant execute on function public.admin_slot_cancel(uuid, text) to authenticated;
