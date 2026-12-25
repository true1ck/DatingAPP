-- Two things plan sections 4 and 17 ask staff tools for: how long profiles wait
-- for a decision, and what a pair was before and after someone changed it.

---------------------------------------------------------------------------
-- Median review time
---------------------------------------------------------------------------
-- No member named: only when each profile was sent in and when it was decided.
create table public.review_times (
  id bigint generated always as identity primary key,
  submitted_at timestamptz not null,
  decided_at timestamptz not null default now()
);
create index review_times_decided on public.review_times (decided_at);
alter table public.review_times enable row level security;  -- functions only

create function public.note_review_time() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  -- A decision is someone else's; withdrawing or leaving is not one.
  if (select auth.uid()) is not null and (select auth.uid()) <> new.id
     and old.profile_submitted_at is not null and not new.is_test then
    insert into public.review_times (submitted_at) values (old.profile_submitted_at);
  end if;
  return null;
end $$;
create trigger profiles_review_time after update of onboarding_state on public.profiles
  for each row when (old.onboarding_state = 'profile_submitted'
    and new.onboarding_state in ('approved', 'active', 'paused', 'rejected'))
  execute function public.note_review_time();

create function public.admin_review_stats() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  return (
    select jsonb_build_object('days', 30, 'decided', count(*),
      'median_seconds', round(percentile_cont(0.5) within group (
        order by extract(epoch from t.decided_at - t.submitted_at))))
    from public.review_times t where t.decided_at > now() - interval '30 days');
end $$;
grant execute on function public.admin_review_stats() to authenticated;

---------------------------------------------------------------------------
-- Pair review, before and after
---------------------------------------------------------------------------
create function public.audit_pair_change() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if public.is_staff_account((select auth.uid())) then
    perform public.audit('staff', 'pair_changed', 'introduction', new.id::text,
      jsonb_build_object(
        'before', jsonb_build_object('status', old.status,
          'note_for_a', old.note_for_a, 'note_for_b', old.note_for_b),
        'after', jsonb_build_object('status', new.status,
          'note_for_a', new.note_for_a, 'note_for_b', new.note_for_b)));
  end if;
  return null;
end $$;
-- Only while the pair is under review: sending is not an edit.
create trigger introductions_audit_change
  after update of status, note_for_a, note_for_b on public.introductions
  for each row when (old.sent_at is null and new.sent_at is null
    and (old.status, old.note_for_a, old.note_for_b)
        is distinct from (new.status, new.note_for_a, new.note_for_b))
  execute function public.audit_pair_change();

-- The notes speak of two members, so they go when the introduction does, as at
-- an erasure. That a change was made, and by whom, stays.
create index audit_log_pair_changes on public.audit_log (target_id)
  where action = 'pair_changed';

create function public.scrub_pair_audit() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.audit_log l set meta = jsonb_build_object(
    'before', jsonb_build_object('status', l.meta -> 'before' -> 'status'),
    'after', jsonb_build_object('status', l.meta -> 'after' -> 'status'))
  where l.action = 'pair_changed' and l.target_id = old.id::text;
  return null;
end $$;
create trigger introductions_scrub_audit after delete on public.introductions
  for each row execute function public.scrub_pair_audit();
