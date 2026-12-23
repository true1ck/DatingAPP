-- Match runs, scores, introductions and responses.

create table public.match_runs (
  id uuid primary key default gen_random_uuid(),
  city_code text not null references public.cities(code),
  kind text not null check (kind in ('weekly', 'event', 'manual')),
  week_start date,  -- the Thursday of the drop
  params jsonb not null,
  pool_size int,
  pairs_considered int,
  pairs_proposed int,
  status text not null default 'running'
    check (status in ('running', 'proposed', 'approved', 'sent', 'failed')),
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  settled_at timestamptz,  -- when response / ignore bookkeeping was applied
  error text
);
alter table public.match_runs enable row level security;
create policy match_runs_staff_read on public.match_runs for select to authenticated
  using (public.is_staff(array['owner', 'reviewer', 'analyst']::public.staff_role[]));
grant select on public.match_runs to authenticated;

-- Who was in the pool, so "no strong match this week" and the fairness report
-- can tell "not eligible" apart from "eligible but unmatched".
create table public.match_run_pool (
  run_id uuid not null references public.match_runs(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  primary key (run_id, user_id)
);
create index match_run_pool_user_idx on public.match_run_pool (user_id);
alter table public.match_run_pool enable row level security;
create policy match_run_pool_staff_read on public.match_run_pool for select to authenticated
  using (public.is_staff(array['owner', 'reviewer', 'analyst']::public.staff_role[]));
grant select on public.match_run_pool to authenticated;

create table public.pair_scores (
  run_id uuid not null references public.match_runs(id) on delete cascade,
  a_id uuid not null references public.profiles(id) on delete cascade,
  b_id uuid not null references public.profiles(id) on delete cascade,
  score_ab numeric(5,4) not null,  -- how well b fits a
  score_ba numeric(5,4) not null,
  mutual numeric(5,4) not null,
  final numeric(5,4) not null,     -- after reliability and wait boost
  parts jsonb not null,
  primary key (run_id, a_id, b_id),
  check (a_id < b_id)
);
alter table public.pair_scores enable row level security;
create policy pair_scores_staff_read on public.pair_scores for select to authenticated
  using (public.is_staff(array['owner', 'reviewer', 'analyst']::public.staff_role[]));
grant select on public.pair_scores to authenticated;

create table public.introductions (
  id uuid primary key default gen_random_uuid(),
  run_id uuid references public.match_runs(id),
  city_code text not null references public.cities(code),
  a_id uuid not null references public.profiles(id) on delete cascade,
  b_id uuid not null references public.profiles(id) on delete cascade,
  source text not null default 'weekly' check (source in ('weekly', 'event', 'manual')),
  status public.intro_status not null default 'proposed',
  is_explore boolean not null default false,
  note_for_a text,
  note_for_b text,
  final_score numeric(5,4),
  reviewed_by uuid references auth.users(id) on delete set null,
  reviewed_at timestamptz,
  sent_at timestamptz,
  expires_at timestamptz,
  mutual_at timestamptz,
  created_at timestamptz not null default now(),
  check (a_id < b_id)
);
create unique index introductions_pair_once on public.introductions (a_id, b_id)
  where status <> 'cancelled';
create index introductions_member_idx on public.introductions (a_id, status);
create index introductions_member_b_idx on public.introductions (b_id, status);
create index introductions_run_idx on public.introductions (run_id);

alter table public.introductions enable row level security;
create policy intros_participant_read on public.introductions for select to authenticated
  using (status in ('sent', 'mutual', 'closed', 'expired')
         and (select auth.uid()) in (a_id, b_id));
create policy intros_staff_read on public.introductions for select to authenticated
  using (public.is_staff(array['owner', 'reviewer']::public.staff_role[]));
-- Scores, the explore flag and the other person's note stay server-side; the
-- app gets its own note from get_week_intros(). Staff write through admin RPCs
-- so every change is audited.
grant select (id, city_code, a_id, b_id, source, status, sent_at, expires_at, mutual_at, created_at)
  on public.introductions to authenticated;

create table public.intro_responses (
  intro_id uuid not null references public.introductions(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  kind public.response_kind not null,
  target_type public.yes_target,
  target_id uuid,
  note text check (char_length(note) <= 140),
  note_moderation public.moderation_status,
  pass_reason public.pass_reason,
  responded_at timestamptz not null default now(),
  primary key (intro_id, user_id),
  check ((kind = 'yes' and pass_reason is null)
         or (kind = 'pass' and target_type is null and target_id is null and note is null))
);
alter table public.intro_responses enable row level security;
create policy responses_own_read on public.intro_responses for select to authenticated
  using (user_id = (select auth.uid()));
grant select on public.intro_responses to authenticated;
