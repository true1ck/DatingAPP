-- A message a suspended or refused member wrote stays with the safety team after
-- the suspension is lifted: it, and their own answer, vanished from their view.

alter table public.support_requests add column safety_matter boolean not null default false;

create function public.support_keep_safety_matters() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.support_requests q set safety_matter = true
  where q.user_id = new.id and not q.safety_matter
    and (q.created_at >= old.suspended_at
         or q.created_at >= old.rejected_final_at
         or exists (select 1 from public.support_followups f
                    where f.request_id = q.id
                      and (f.created_at >= old.suspended_at
                           or f.created_at >= old.rejected_final_at)));
  return null;
end $$;
create trigger support_keep_safety_matters
  after update of suspended_at, rejected_final_at on public.profiles
  for each row when ((old.suspended_at is not null and new.suspended_at is null)
    or (old.rejected_final_at is not null and new.rejected_final_at is null))
  execute function public.support_keep_safety_matters();

create or replace function public.support_is_safety_matter(p_request_id uuid)
returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.support_requests q
    left join public.profiles p on p.id = q.user_id and p.onboarding_state <> 'deleted'
    where q.id = p_request_id
      and (q.topic = 'safety'
           or q.safety_matter
           or q.created_at >= p.suspended_at
           or q.created_at >= p.rejected_final_at
           or exists (select 1 from public.support_followups f
                      where f.request_id = q.id
                        and (f.created_at >= p.suspended_at
                             or f.created_at >= p.rejected_final_at))));
$$;

-- Who has each open report and incident, by the address they sign in with, as
-- the identity queue already names them.
create function public.admin_safety_holders() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'safety']::public.staff_role[]);
  return coalesce((
    select jsonb_object_agg(held.id, u.email)
    from (
      select r.id, r.assigned_to from public.reports r
      where r.status in ('open', 'in_review')
      union all
      select c.id, c.claimed_by from public.date_checkins c
      where c.escalated_at is not null and c.resolved_at is null
    ) held
    join auth.users u on u.id = held.assigned_to), '{}'::jsonb);
end $$;
grant execute on function public.admin_safety_holders() to authenticated;
