-- A café says whether each of the two came to a first date. Safety staff see
-- it beside a no-show; it decides nothing by itself.

create table public.cafe_attendance (
  date_id uuid not null references public.dates(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  came boolean not null,
  marked_by uuid references auth.users(id) on delete set null,
  marked_at timestamptz not null default now(),
  primary key (date_id, user_id)
);
create index cafe_attendance_user_idx on public.cafe_attendance (user_id);
alter table public.cafe_attendance enable row level security;  -- functions only

-- The dates a café can still speak about: started, in the last two weeks (as
-- long as someone can say the other never came), and not called off before
-- they started.
create function public.attendance_dates()
returns table (date_id uuid, intro_id uuid, venue text, partner_id uuid, starts_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select d.id, d.intro_id, v.name, v.partner_id, s.starts_at
  from public.dates d
  join public.venue_slots s on s.id = d.slot_id
  join public.venues v on v.id = s.venue_id
  where s.starts_at <= now() and s.starts_at > now() - interval '14 days'
    and (d.status in ('booked', 'completed', 'no_show')
         or (d.status = 'cancelled' and d.cancelled_at >= s.starts_at));
$$;

-- By first name and seat only: a café is told nothing else about anyone.
create function public.partner_attendance() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_partner uuid := public.require_partner();
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'date_id', a.date_id, 'venue', a.venue, 'starts_at', a.starts_at,
      'people', (
        select jsonb_agg(jsonb_build_object('first_name', p.first_name, 'came', c.came)
                         order by p.id)
        from public.introductions i
        join public.profiles p on p.id in (i.a_id, i.b_id)
        left join public.cafe_attendance c on c.date_id = a.date_id and c.user_id = p.id
        where i.id = a.intro_id))
      order by a.starts_at desc, a.date_id)
    from public.attendance_dates() a
    where a.partner_id = v_partner), '[]'::jsonb);
end $$;
grant execute on function public.partner_attendance() to authenticated;

-- In the order partner_attendance names them. Null is "we don't know".
create function public.partner_attendance_set(
  date_id uuid, first_came boolean default null, second_came boolean default null
) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_partner uuid := public.require_partner();
  v_date uuid := partner_attendance_set.date_id;
  v_intro uuid;
  v_person record;
  v_came boolean;
begin
  select a.intro_id into v_intro from public.attendance_dates() a
  where a.date_id = v_date and a.partner_id = v_partner;
  if v_intro is null then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'You can record this from the time it starts, for two weeks.';
  end if;
  for v_person in
    select p.id, row_number() over (order by p.id) as seat
    from public.introductions i join public.profiles p on p.id in (i.a_id, i.b_id)
    where i.id = v_intro
  loop
    v_came := case v_person.seat
      when 1 then partner_attendance_set.first_came
      else partner_attendance_set.second_came end;
    if v_came is null then
      delete from public.cafe_attendance c
      where c.date_id = v_date and c.user_id = v_person.id;
    else
      insert into public.cafe_attendance as c (date_id, user_id, came, marked_by)
      values (v_date, v_person.id, v_came, auth.uid())
      on conflict (date_id, user_id) do update
        set came = excluded.came, marked_by = excluded.marked_by, marked_at = now();
    end if;
  end loop;
  perform public.audit('partner', 'attendance_recorded', 'date', v_date::text,
    jsonb_build_object('first', partner_attendance_set.first_came,
                       'second', partner_attendance_set.second_came));
end $$;
grant execute on function public.partner_attendance_set(uuid, boolean, boolean) to authenticated;

-- What cafés said about these dates, for a report or a member's page.
create function public.admin_cafe_attendance(date_ids uuid[]) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'safety', 'support']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(jsonb_build_object('date_id', c.date_id, 'user_id', c.user_id,
             'came', c.came, 'at', c.marked_at))
    from public.cafe_attendance c
    where c.date_id = any (admin_cafe_attendance.date_ids[1:200])), '[]'::jsonb);
end $$;
grant execute on function public.admin_cafe_attendance(uuid[]) to authenticated;

-- Dates of the last two weeks where a café says someone didn't come, with what
-- the two have said, so that a no-show nobody claimed is still seen.
create function public.admin_cafe_no_shows() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'safety']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'date_id', d.id, 'venue', v.name, 'starts_at', s.starts_at,
      'people', (
        select jsonb_agg(jsonb_build_object('id', p.id,
                 'first_name', nullif(btrim(p.first_name), ''), 'came', c.came) order by p.id)
        from public.introductions i
        join public.profiles p on p.id in (i.a_id, i.b_id)
        left join public.cafe_attendance c on c.date_id = d.id and c.user_id = p.id
        where i.id = d.intro_id),
      -- What was made of it: a claim's outcome, or that nobody has claimed.
      'claim', (select f.no_show_outcome from public.feedback f
                where f.date_id = d.id and not f.showed_up
                order by f.no_show_outcome nulls last limit 1),
      'claimed', exists (select 1 from public.feedback f
                         where f.date_id = d.id and not f.showed_up))
      order by s.starts_at desc, d.id)
    from public.dates d
    join public.venue_slots s on s.id = d.slot_id
    join public.venues v on v.id = s.venue_id
    where s.starts_at > now() - interval '14 days'
      and exists (select 1 from public.cafe_attendance c
                  where c.date_id = d.id and not c.came)), '[]'::jsonb);
end $$;
grant execute on function public.admin_cafe_no_shows() to authenticated;

-- The café's record of a member is part of their copy of their data. The copy
-- is made as before, with this added.
alter function public.export_data(uuid) rename to export_data_before_cafes;
revoke execute on function public.export_data_before_cafes(uuid) from service_role;

create function public.export_data(p_user_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select public.export_data_before_cafes(p_user_id) || jsonb_build_object(
    'cafe_record', coalesce((
      select jsonb_agg(jsonb_build_object('at', s.starts_at, 'venue', v.name, 'you_came', c.came)
                       order by s.starts_at)
      from public.cafe_attendance c
      join public.dates d on d.id = c.date_id
      left join public.venue_slots s on s.id = d.slot_id
      left join public.venues v on v.id = s.venue_id
      where c.user_id = p_user_id), '[]'::jsonb));
$$;
revoke execute on function public.export_data(uuid) from public, anon, authenticated;
grant execute on function public.export_data(uuid) to service_role;
