-- Cafés hear of their first dates. Each has a contact that staff set (and it can
-- be linked to a partner); a booking or a cancellation is mailed to it, the
-- partner portal lists the times, and a café can say it can't host one.

-- Apart from venues, which members can read.
create table public.venue_contacts (
  venue_id uuid primary key references public.venues(id) on delete cascade,
  contact_name text,
  contact_email text,
  contact_phone text
);
alter table public.venue_contacts enable row level security;

-- Where mail for a café goes: its own contact, else the partner it belongs to.
create function public.cafe_addresses(p_venue_id uuid) returns setof text
language sql stable security definer set search_path = '' as $$
  select c.contact_email from public.venue_contacts c
  where c.venue_id = p_venue_id and c.contact_email is not null
  union
  select x.email
  from public.venues v
  cross join lateral (
    select lower(p.contact_email::text) as email from public.partners p
    where p.id = v.partner_id and p.is_active
    union
    select lower(u.email::text) from public.partner_users pu
    join auth.users u on u.id = pu.user_id
    where pu.partner_id = v.partner_id) x
  where v.id = p_venue_id and x.email is not null
    and not exists (select 1 from public.venue_contacts c
                    where c.venue_id = v.id and c.contact_email is not null);
$$;

insert into public.notification_templates (kind, channel, title, body, route, category, critical)
values
  ('cafe_date_booked', 'email', 'First date booked: {time}',
   '{who} have a first date at {venue} on {time}. Please hold a table for two. The order: {menu}. {url}',
   null, 'general', false),
  ('cafe_date_cancelled', 'email', 'Cancelled: first date on {time}',
   'The first date of {who} at {venue} on {time} is cancelled. You needn''t hold the table. {url}',
   null, 'general', false);

-- "Sat 14 Mar, 7:00 PM": a café needs the date, not only the weekday.
create function public.cafe_when(p_at timestamptz) returns text
language sql stable set search_path = '' as $$
  select to_char(p_at at time zone 'Asia/Kolkata', 'Dy FMDD Mon, FMHH12:MI AM');
$$;

-- Only first names, the time and the fixed menu. No ids that tie the mail to a
-- member: ending a date must not take back a café's cancellation.
create function public.tell_cafe(p_kind text, p_slot_id uuid, p_who text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v record;
  v_template public.notification_templates;
  v_payload jsonb;
  v_site text := rtrim(coalesce(public.cfg('site_url') #>> '{}', ''), '/');
  v_count int;
begin
  select s.starts_at, c.id as venue_id, c.name, c.first_date_menu as menu, c.partner_id,
    c.is_test into v
  from public.venue_slots s join public.venues c on c.id = s.venue_id
  where s.id = p_slot_id;
  -- Nothing to do about a time that has passed.
  if v.venue_id is null or v.starts_at <= now() then
    return;
  end if;
  select * into v_template from public.notification_templates t
  where t.kind = p_kind and t.channel = 'email';
  v_payload := jsonb_build_object('venue', v.name, 'time', public.cafe_when(v.starts_at),
    'who', p_who,
    'menu', rtrim(coalesce(v.menu, 'your usual first-date order'), '. '),
    'url', case when v.partner_id is not null and v_site <> ''
                then 'Your dates: ' || v_site || '/partner/dates' else '' end);
  insert into public.notifications (user_id, kind, channel, payload, scheduled_for, title,
    body, dedupe_key)
  select null, p_kind, 'email', v_payload || jsonb_build_object('to_email', x.email), now(),
    public.render_text(v_template.title, v_payload),
    btrim(public.render_text(v_template.body, v_payload)),
    'cafe:' || gen_random_uuid()::text
  from public.cafe_addresses(v.venue_id) as x(email);
  get diagnostics v_count = row_count;
  if v_count = 0 and p_kind = 'cafe_date_booked' and not v.is_test then
    perform public.raise_alert('cafe_not_told', 'warn', 'cafe_contact:' || v.venue_id::text,
      format('A first date is booked at %s, which has no address for mail. Ring them, then add one on the café''s page.',
        v.name), jsonb_build_object('venue_id', v.venue_id));
  end if;
end $$;

create function public.dates_tell_cafe() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_was uuid;
  v_now uuid;
  v_who text;
begin
  -- A date that took place was not cancelled.
  if tg_op = 'UPDATE' and new.status in ('completed', 'no_show') then
    return null;
  end if;
  if tg_op <> 'INSERT' then
    v_was := case when old.status = 'booked' then old.slot_id end;
  end if;
  if tg_op <> 'DELETE' then
    v_now := case when new.status = 'booked' then new.slot_id end;
  end if;
  if v_was is not distinct from v_now then
    return null;
  end if;
  -- A date deleted with an account goes without names.
  if tg_op <> 'DELETE' then
    select string_agg(p.first_name, ' and ' order by p.id) into v_who
    from public.introductions i
    join public.profiles p on p.id in (i.a_id, i.b_id)
    where i.id = new.intro_id;
  end if;
  if v_was is not null then
    perform public.tell_cafe('cafe_date_cancelled', v_was, coalesce(v_who, 'two members'));
  end if;
  if v_now is not null then
    perform public.tell_cafe('cafe_date_booked', v_now, coalesce(v_who, 'Two members'));
  end if;
  return null;
end $$;
create trigger dates_tell_cafe after insert or update of status, slot_id or delete
  on public.dates for each row execute function public.dates_tell_cafe();

---------------------------------------------------------------------------
-- A time that can't be hosted
---------------------------------------------------------------------------
-- Takes a time off the list; anyone booked, holding it or paying for it is
-- refunded and offered others. As admin_slot_cancel did it (0019).
create function public.withdraw_slot(p_slot_id uuid) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_slot public.venue_slots;
  v_row record;
  v_date public.dates;
  v_offers uuid[];
  v_member uuid;
  v_moved int := 0;
begin
  select * into v_slot from public.venue_slots s where s.id = p_slot_id;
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

  return v_moved;
end $$;

-- As before (0019), sharing the work with the café's own refusal.
create or replace function public.admin_slot_cancel(slot_id uuid, reason text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_slot public.venue_slots;
  v_reason text := btrim(coalesce(admin_slot_cancel.reason, ''));
  v_moved int;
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

  v_moved := public.withdraw_slot(v_slot.id);
  perform public.audit('staff', 'slot_cancelled', 'venue_slot', v_slot.id::text,
    jsonb_build_object('reason', v_reason, 'dates_moved', v_moved));
  return jsonb_build_object('dates_moved', v_moved);
end $$;

create function public.partner_slot_cancel(slot_id uuid, reason text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_partner uuid := public.require_partner();
  v_reason text := btrim(coalesce(partner_slot_cancel.reason, ''));
  v_slot public.venue_slots;
  v_venue text;
  v_moved int;
begin
  if char_length(v_reason) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 500 characters.';
  end if;
  select s.* into v_slot from public.venue_slots s
  join public.venues c on c.id = s.venue_id and c.partner_id = v_partner
  where s.id = partner_slot_cancel.slot_id;
  if v_slot.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such time.';
  elsif v_slot.starts_at <= now() then
    raise exception using errcode = 'P0001', message = 'too_late',
      detail = 'That time has already started. Ring us.';
  elsif v_slot.cancelled_at is not null then
    return jsonb_build_object('dates_moved', 0);
  end if;
  v_moved := public.withdraw_slot(v_slot.id);
  perform public.audit('partner', 'slot_cancelled', 'venue_slot', v_slot.id::text,
    jsonb_build_object('reason', v_reason, 'dates_moved', v_moved));
  select c.name into v_venue from public.venues c where c.id = v_slot.venue_id;
  -- Staff hear of it: it may mean the café needs a call. The reason stays here.
  perform public.raise_alert('cafe_cannot_host', 'warn', 'cafe_slot:' || v_slot.id::text,
    format('%s said it can''t host %s. Dates moved: %s.', v_venue,
      public.cafe_when(v_slot.starts_at), v_moved),
    jsonb_build_object('venue_id', v_slot.venue_id, 'slot_id', v_slot.id));
  return jsonb_build_object('dates_moved', v_moved);
end $$;
grant execute on function public.partner_slot_cancel(uuid, text) to authenticated;

-- What a café needs to see: its times for three weeks, who is coming by first
-- name, and the menu. Nothing else about anyone.
create function public.partner_dates() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_partner uuid := public.require_partner();
begin
  return jsonb_build_object(
    'venues', coalesce((
      select jsonb_agg(jsonb_build_object('name', c.name, 'menu', c.first_date_menu)
        order by c.name, c.id)
      from public.venues c where c.partner_id = v_partner), '[]'::jsonb),
    'times', coalesce((
      select jsonb_agg(jsonb_build_object(
        'slot_id', s.id,
        'venue', c.name,
        'starts_at', s.starts_at,
        'booked', (
          select coalesce(jsonb_agg(
            (select jsonb_agg(p.first_name order by p.id) from public.introductions i
             join public.profiles p on p.id in (i.a_id, i.b_id) where i.id = d.intro_id)
            order by d.id), '[]'::jsonb)
          from public.dates d where d.slot_id = s.id and d.status = 'booked'),
        'being_booked', (
          select count(*)::int from public.dates d
          where d.slot_id = s.id and d.status in ('pending_slot', 'pending_payment')))
        order by s.starts_at, c.name, s.id)
      from public.venue_slots s
      join public.venues c on c.id = s.venue_id and c.partner_id = v_partner
      where s.cancelled_at is null and s.starts_at + interval '2 hours' > now()
        and s.starts_at < now() + interval '21 days'), '[]'::jsonb));
end $$;
grant execute on function public.partner_dates() to authenticated;

---------------------------------------------------------------------------
-- The café's record
---------------------------------------------------------------------------
-- As before (0019), with the contact and whether anyone can be mailed.
create or replace function public.admin_venue_json(p_venue_id uuid) returns jsonb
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
        and s.starts_at > now() and s.starts_at <= now() + interval '7 days'),
    'contact_name', c.contact_name,
    'contact_email', c.contact_email,
    'contact_phone', c.contact_phone,
    'can_be_told', exists (select 1 from public.cafe_addresses(v.id)))
  from public.venues v left join public.venue_contacts c on c.venue_id = v.id
  where v.id = p_venue_id;
$$;

create or replace function public.admin_venue_save(venue jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_in jsonb := admin_venue_save.venue;
  v_uuid constant text := '^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$';
  v_row public.venues;
  v_contact public.venue_contacts;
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

  select * into v_contact from public.venue_contacts c where c.venue_id = v_row.id;
  v_contact.venue_id := v_row.id;
  if v_in ? 'contact_name' then
    v_contact.contact_name := nullif(btrim(coalesce(v_in ->> 'contact_name', '')), '');
  end if;
  if v_in ? 'contact_email' then
    v_contact.contact_email := nullif(lower(btrim(coalesce(v_in ->> 'contact_email', ''))), '');
  end if;
  if v_in ? 'contact_phone' then
    v_contact.contact_phone := nullif(btrim(coalesce(v_in ->> 'contact_phone', '')), '');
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
  if char_length(v_contact.contact_name) > 80 then
    v_bad := v_bad || 'contact_name'::text;
  end if;
  if v_contact.contact_email !~ '^[^\s@<>"'',;]+@[^\s@<>"'',;]+\.[^\s@<>"'',;]+$'
     or char_length(v_contact.contact_email) > 254 then
    v_bad := v_bad || 'contact_email'::text;
  end if;
  if v_contact.contact_phone !~ '^\+?[0-9 ()-]{6,20}$' then
    v_bad := v_bad || 'contact_phone'::text;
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
  insert into public.venue_contacts as c
    (venue_id, contact_name, contact_email, contact_phone)
  values (v_row.id, v_contact.contact_name, v_contact.contact_email, v_contact.contact_phone)
  on conflict (venue_id) do update set contact_name = excluded.contact_name,
    contact_email = excluded.contact_email, contact_phone = excluded.contact_phone;
  if exists (select 1 from public.cafe_addresses(v_row.id)) then
    perform public.resolve_alert('cafe_contact:' || v_row.id::text);
  end if;
  perform public.audit('staff', case when v_new then 'venue_created' else 'venue_changed' end,
    'venue', v_row.id::text);
  return public.admin_venue_json(v_row.id);
end $$;
