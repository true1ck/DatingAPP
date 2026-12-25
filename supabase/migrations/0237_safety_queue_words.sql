-- The safety queue said a late check-in in the stored code, and failed on an
-- incident with no reason or priority.

-- As before (0028), with both put right.
create or replace function public.safety_checkin_item(p_row public.date_checkins)
returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'item', 'checkin', 'id', p_row.id,
    -- One raised without them is shown as the most urgent, not left to break the page.
    'priority', coalesce(p_row.priority, 'p0'),
    'category', coalesce(p_row.reason,
      case when p_row.answer = 'need_help' then 'need_help' else 'missed' end),
    'opened_at', p_row.escalated_at,
    'respond_by', coalesce(p_row.respond_by, p_row.escalated_at),
    'overdue', p_row.resolved_at is null and now() > p_row.respond_by,
    'status', case when p_row.resolved_at is null then 'open' else 'resolved' end,
    'assigned_to', coalesce(p_row.resolved_by, p_row.claimed_by),
    'reporter', (
      select jsonb_build_object('id', p.id, 'first_name', p.first_name,
                                'phone_e164', d.phone_e164)
      from public.profiles p left join public.private_details d on d.user_id = p.id
      where p.id = p_row.user_id),
    'reported', null,
    'date', public.venue_brief(p_row.date_id, p_row.user_id,
              public.other_of_date(p_row.date_id, p_row.user_id)),
    'details', case
      when p_row.answer in ('all_good', 'left') and p_row.answered_at >= p_row.escalated_at
      -- In the words of the button they pressed.
      then 'Answered "' || case p_row.answer when 'all_good' then 'I''m okay' else 'I''ve left' end
        || '" after this was opened.' end);
$$;

-- As before (0022), ordering such an incident as urgent.
create or replace function public.admin_safety_queue() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'safety']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(q.item order by q.done, q.priority, q.respond_by, q.id)
    from (
      select 0 as done, r.priority, r.respond_by, r.id, public.safety_report_item(r) as item
      from public.reports r where r.status in ('open', 'in_review')
      union all
      -- One answered late by the member stays listed for a day.
      select case when c.resolved_at is null then 0 else 1 end, coalesce(c.priority, 'p0'),
        coalesce(c.respond_by, c.escalated_at), c.id,
        public.safety_checkin_item(c)
      from public.date_checkins c
      where c.escalated_at is not null
        and (c.resolved_at is null
             or (c.outcome is null and c.resolved_at > now() - interval '24 hours'))
    ) as q), '[]'::jsonb);
end $$;
