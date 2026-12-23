-- Interview questions, answers and musts / nice-to-haves.

create table public.interview_questions (
  id text primary key,
  kind text not null check (kind in ('single', 'multi', 'scale', 'written')),
  question text not null,
  options jsonb,          -- [{"id": "morning_run", "label": "Morning run"}]
  feature text not null,  -- engine feature key, e.g. 'lifestyle.weekend'
  sort smallint not null,
  is_active boolean not null default true,
  check (kind not in ('single', 'multi') or jsonb_typeof(options) = 'array')
);
alter table public.interview_questions enable row level security;
create policy interview_questions_read on public.interview_questions for select to authenticated
  using (is_active);
grant select on public.interview_questions to authenticated;

create table public.interview_answers (
  user_id uuid not null references public.profiles(id) on delete cascade,
  question_id text not null references public.interview_questions(id),
  choice_ids text[],
  scale_value smallint check (scale_value between 1 and 5),
  written text check (char_length(written) between 40 and 400),
  embedding extensions.vector(1536),  -- written answers only
  embedded_at timestamptz,
  updated_at timestamptz not null default now(),
  primary key (user_id, question_id)
);
create index interview_answers_embedding_idx
  on public.interview_answers using hnsw (embedding extensions.vector_cosine_ops);
create index interview_answers_unembedded_idx
  on public.interview_answers (updated_at) where written is not null and embedded_at is null;
create trigger interview_answers_updated before update on public.interview_answers
  for each row execute function public.set_updated_at();
alter table public.interview_answers enable row level security;
create policy interview_answers_own_read on public.interview_answers for select to authenticated
  using (user_id = (select auth.uid()));
-- Writes go through save_interview_answer().
grant select (user_id, question_id, choice_ids, scale_value, written, updated_at)
  on public.interview_answers to authenticated;

create table public.preferences (
  user_id uuid not null references public.profiles(id) on delete cascade,
  attribute text not null check (attribute in (
    'age', 'travel_minutes', 'intent', 'religion', 'diet', 'smoking', 'drinking',
    'children', 'languages', 'height')),
  importance public.importance not null default 'nice',
  value jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (user_id, attribute)
);
create trigger preferences_updated before update on public.preferences
  for each row execute function public.set_updated_at();
alter table public.preferences enable row level security;
create policy preferences_own_read on public.preferences for select to authenticated
  using (user_id = (select auth.uid()));
grant select on public.preferences to authenticated;  -- writes go through save_preferences()
