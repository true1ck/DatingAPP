-- Dates, payments, refunds, partner ledger and chat.
--
-- Deleting an account must keep payment records (tax) without profile content,
-- so member references on money and safety rows become null instead of
-- blocking the delete.

create table public.dates (
  id uuid primary key default gen_random_uuid(),
  intro_id uuid not null unique references public.introductions(id) on delete cascade,
  slot_id uuid references public.venue_slots(id),
  offered_slot_ids uuid[] not null,
  held_by uuid references public.profiles(id) on delete set null,
  held_until timestamptz,
  status public.date_status not null default 'pending_slot',
  payer_id uuid references public.profiles(id) on delete set null,
  cancelled_by uuid references public.profiles(id) on delete set null,
  cancel_reason text check (char_length(cancel_reason) <= 300),
  cancelled_at timestamptz,
  a_showed boolean,
  b_showed boolean,
  meet_again_both boolean,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create trigger dates_updated before update on public.dates
  for each row execute function public.set_updated_at();

create function public.is_date_participant(p_date_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.dates d
    join public.introductions i on i.id = d.intro_id
    where d.id = p_date_id and auth.uid() in (i.a_id, i.b_id));
$$;
grant execute on function public.is_date_participant(uuid) to authenticated;

alter table public.dates enable row level security;
create policy dates_participant_read on public.dates for select to authenticated
  using (public.is_date_participant(id));
create policy dates_safety_read on public.dates for select to authenticated
  using (public.is_staff(array['owner', 'safety', 'support']::public.staff_role[]));
-- The other person's cancel reason and no-show flags are not exposed.
grant select (id, intro_id, slot_id, offered_slot_ids, held_by, held_until, status, payer_id,
  cancelled_by, cancelled_at, created_at, updated_at) on public.dates to authenticated;

create table public.payments (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references public.profiles(id) on delete set null,
  -- Deferred: deleting an account nulls user_id and (through the date) date_id
  -- on the same row, and the order of those two actions is not guaranteed.
  date_id uuid references public.dates(id) on delete set null deferrable initially deferred,
  event_id uuid references public.events(id),
  purpose text not null check (purpose in ('date_pass', 'event_ticket')),
  amount_paise int not null check (amount_paise >= 0),
  razorpay_order_id text unique,
  razorpay_payment_id text unique,
  status public.payment_status not null default 'created',
  idempotency_key text not null unique,
  invoice_number text unique,
  raw jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index payments_user_idx on public.payments (user_id);
create trigger payments_updated before update on public.payments
  for each row execute function public.set_updated_at();
alter table public.payments enable row level security;
create policy payments_own_read on public.payments for select to authenticated
  using (user_id = (select auth.uid()));
create policy payments_staff_read on public.payments for select to authenticated
  using (public.is_staff(array['owner', 'support']::public.staff_role[]));
grant select (id, user_id, date_id, event_id, purpose, amount_paise, status, invoice_number,
  created_at, updated_at) on public.payments to authenticated;

create table public.refunds (
  id uuid primary key default gen_random_uuid(),
  payment_id uuid not null references public.payments(id),
  amount_paise int not null check (amount_paise > 0),
  reason text not null
    check (reason in ('no_show', 'cancelled_in_time', 'venue_cancelled', 'support')),
  razorpay_refund_id text unique,
  status text not null default 'pending' check (status in ('pending', 'processed', 'failed')),
  created_at timestamptz not null default now()
);
alter table public.refunds enable row level security;
create policy refunds_own_read on public.refunds for select to authenticated
  using (exists (select 1 from public.payments p
                 where p.id = payment_id and p.user_id = (select auth.uid())));
create policy refunds_staff_read on public.refunds for select to authenticated
  using (public.is_staff(array['owner', 'support']::public.staff_role[]));
grant select (id, payment_id, amount_paise, reason, status, created_at)
  on public.refunds to authenticated;

create table public.partner_ledger (
  id uuid primary key default gen_random_uuid(),
  partner_id uuid not null references public.partners(id),
  payment_id uuid references public.payments(id),
  refund_id uuid references public.refunds(id),
  amount_paise int not null,  -- negative lines reverse a share
  created_at timestamptz not null default now()
);
create index partner_ledger_partner_idx on public.partner_ledger (partner_id, created_at);
alter table public.partner_ledger enable row level security;
create policy partner_ledger_own_read on public.partner_ledger for select to authenticated
  using (partner_id = (select public.current_partner_id()));
create policy partner_ledger_owner_read on public.partner_ledger for select to authenticated
  using (public.is_staff(array['owner']::public.staff_role[]));
grant select (id, partner_id, amount_paise, created_at) on public.partner_ledger to authenticated;

create table public.conversations (
  id uuid primary key default gen_random_uuid(),
  date_id uuid not null unique references public.dates(id) on delete cascade,
  a_id uuid not null references public.profiles(id) on delete cascade,
  b_id uuid not null references public.profiles(id) on delete cascade,
  opened_at timestamptz not null default now(),
  closes_at timestamptz,
  closed_at timestamptz
);
alter table public.conversations enable row level security;
create policy conversations_participant_read on public.conversations for select to authenticated
  using ((select auth.uid()) in (a_id, b_id));
create policy conversations_safety_read on public.conversations for select to authenticated
  using (public.is_staff(array['owner', 'safety']::public.staff_role[]));
grant select on public.conversations to authenticated;

create table public.messages (
  id uuid primary key,  -- client-generated, so resends are idempotent
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  sender_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 1000),
  flagged boolean not null default false,
  flag_reasons text[],
  held boolean not null default false,
  created_at timestamptz not null default now(),
  delivered_at timestamptz,
  deleted_at timestamptz
);
create index messages_conv_idx on public.messages (conversation_id, created_at desc);
alter table public.messages enable row level security;
-- The sender still sees a held message as sent; the recipient does not.
create policy messages_participant_read on public.messages for select to authenticated using (
  deleted_at is null
  and (not held or sender_id = (select auth.uid()))
  and exists (select 1 from public.conversations c
              where c.id = conversation_id and (select auth.uid()) in (c.a_id, c.b_id)));
create policy messages_safety_read on public.messages for select to authenticated
  using (public.is_staff(array['owner', 'safety']::public.staff_role[]));
-- Inserts go through send_message() so moderation and closing rules apply.
grant select (id, conversation_id, sender_id, body, created_at, delivered_at)
  on public.messages to authenticated;

alter publication supabase_realtime add table public.messages, public.introductions;
