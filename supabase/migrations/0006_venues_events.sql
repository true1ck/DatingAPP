-- Partner venues, bookable slots and events.

create table public.venues (
  id uuid primary key default gen_random_uuid(),
  partner_id uuid references public.partners(id),
  name text not null,
  city_code text not null references public.cities(code),
  area_id uuid not null references public.areas(id),
  address text not null,
  location extensions.geography(point, 4326),
  first_date_menu text,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
alter table public.venues enable row level security;
create policy venues_read on public.venues for select to authenticated using (is_active);
grant select on public.venues to authenticated;

create table public.venue_slots (
  id uuid primary key default gen_random_uuid(),
  venue_id uuid not null references public.venues(id) on delete cascade,
  starts_at timestamptz not null,
  duration_min smallint not null default 75 check (duration_min > 0),
  capacity smallint not null default 1 check (capacity > 0),
  booked smallint not null default 0 check (booked between 0 and capacity),
  unique (venue_id, starts_at)
);
create index venue_slots_time_idx on public.venue_slots (starts_at);
alter table public.venue_slots enable row level security;
create policy venue_slots_read on public.venue_slots for select to authenticated using (true);
grant select on public.venue_slots to authenticated;

create table public.events (
  id uuid primary key default gen_random_uuid(),
  partner_id uuid not null references public.partners(id),
  city_code text not null references public.cities(code),
  venue_id uuid references public.venues(id),
  title text not null,
  description text,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  capacity int not null check (capacity > 0),
  age_min smallint,
  age_max smallint,
  target_women_share numeric(4,3) default 0.500,
  price_paise int not null default 0 check (price_paise >= 0),
  approved_at timestamptz,
  picks_close_at timestamptz not null,  -- ends_at + 48 h, set by trigger
  created_at timestamptz not null default now(),
  check (ends_at > starts_at),
  check (age_min is null or age_max is null or age_min <= age_max)
);
create index events_city_time_idx on public.events (city_code, starts_at);

-- A generated column can't do this: timestamptz + interval is not immutable.
create function public.events_set_picks_close() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.picks_close_at := new.ends_at + interval '48 hours';
  return new;
end $$;
create trigger events_picks_close before insert or update on public.events
  for each row execute function public.events_set_picks_close();

alter table public.partner_codes
  add constraint partner_codes_event_fk foreign key (event_id) references public.events(id);

alter table public.events enable row level security;
create policy events_members_read on public.events for select to authenticated using (
  approved_at is not null
  and city_code = (select p.city_code from public.profiles p where p.id = (select auth.uid())));
create policy events_partner_read on public.events for select to authenticated
  using (partner_id = (select public.current_partner_id()));
create policy events_staff_read on public.events for select to authenticated
  using (public.is_staff(array['owner', 'reviewer']::public.staff_role[]));
-- No write grant: a partner with direct writes could set approved_at themselves.
grant select on public.events to authenticated;

create table public.event_rsvps (
  event_id uuid not null references public.events(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'going' check (status in ('going', 'waitlisted', 'cancelled')),
  ticket_code text not null unique default public.random_token(9),
  checked_in_at timestamptz,
  created_at timestamptz not null default now(),
  primary key (event_id, user_id)
);
alter table public.event_rsvps enable row level security;
create policy event_rsvps_own_read on public.event_rsvps for select to authenticated
  using (user_id = (select auth.uid()));
grant select on public.event_rsvps to authenticated;

create table public.event_picks (
  event_id uuid not null references public.events(id) on delete cascade,
  picker_id uuid not null references public.profiles(id) on delete cascade,
  picked_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (event_id, picker_id, picked_id),
  check (picker_id <> picked_id)
);
alter table public.event_picks enable row level security;
create policy event_picks_own_read on public.event_picks for select to authenticated
  using (picker_id = (select auth.uid()));
grant select on public.event_picks to authenticated;
