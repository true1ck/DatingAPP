-- Invites, waitlist and partners.

create table public.invites (
  code text primary key default public.random_code(8),
  inviter_id uuid references public.profiles(id) on delete set null,
  redeemed_by uuid references public.profiles(id) on delete set null,
  redeemed_at timestamptz,
  expires_at timestamptz not null default now() + interval '30 days',
  created_at timestamptz not null default now(),
  check (code = upper(code))
);
create index invites_redeemed_by_idx on public.invites (redeemed_by);
alter table public.invites enable row level security;
create policy invites_inviter_read on public.invites for select to authenticated
  using (inviter_id = (select auth.uid()));
grant select (code, inviter_id, redeemed_at, expires_at, created_at)
  on public.invites to authenticated;

create table public.waitlist (
  id uuid primary key default gen_random_uuid(),
  phone_e164 text not null unique,
  city_code text not null references public.cities(code),
  gender public.gender,
  source text,
  admitted_at timestamptz,
  created_at timestamptz not null default now()
);
create index waitlist_queue_idx on public.waitlist (city_code, gender, created_at)
  where admitted_at is null;
alter table public.waitlist enable row level security;  -- functions only

create table public.partners (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  kind public.partner_kind not null,
  city_code text not null references public.cities(code),
  contact_email extensions.citext not null,
  share_bps int not null default 2500 check (share_bps between 0 and 5000),
  share_months smallint not null default 6,
  vetted_at timestamptz,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
alter table public.partners enable row level security;

create table public.partner_users (
  user_id uuid primary key references auth.users(id) on delete cascade,
  partner_id uuid not null references public.partners(id) on delete cascade,
  created_at timestamptz not null default now()
);
alter table public.partner_users enable row level security;
create policy partner_users_self_read on public.partner_users for select to authenticated
  using (user_id = (select auth.uid()));
grant select on public.partner_users to authenticated;

create function public.current_partner_id() returns uuid
language sql stable security definer set search_path = '' as $$
  select pu.partner_id from public.partner_users pu
  join public.partners p on p.id = pu.partner_id
  where pu.user_id = auth.uid() and p.is_active;
$$;
grant execute on function public.current_partner_id() to authenticated;

create policy partners_own_read on public.partners for select to authenticated
  using (id = (select public.current_partner_id()));
grant select on public.partners to authenticated;

create table public.partner_codes (
  code text primary key check (code = upper(code) and code ~ '^[A-Z0-9]{4,20}$'),
  partner_id uuid not null references public.partners(id) on delete cascade,
  event_id uuid,  -- foreign key added with the events table
  uses int not null default 0,
  max_uses int,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
alter table public.partner_codes enable row level security;
create policy partner_codes_own_read on public.partner_codes for select to authenticated
  using (partner_id = (select public.current_partner_id()));
grant select on public.partner_codes to authenticated;

create table public.partner_members (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  partner_id uuid not null references public.partners(id),
  code text references public.partner_codes(code),
  attributed_at timestamptz not null default now(),
  share_until timestamptz not null
);
create index partner_members_partner_idx on public.partner_members (partner_id);
alter table public.partner_members enable row level security;
create policy partner_members_own_read on public.partner_members for select to authenticated
  using (partner_id = (select public.current_partner_id()));
-- Partners count the members they brought; they don't get member ids.
grant select (partner_id, code, attributed_at, share_until)
  on public.partner_members to authenticated;
