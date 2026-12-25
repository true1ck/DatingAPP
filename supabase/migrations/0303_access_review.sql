-- Who can still open what is looked at every quarter (docs/staff-guide.md). An
-- owner records that it was done, with who held which role that day, and is
-- reminded when it is due.

-- The last review, and when the next is due: 90 days after it, or after the
-- first role was given if none has been recorded.
create function public.access_review_state() returns jsonb
language sql stable security definer set search_path = '' as $$
  with last as (
    select a.created_at, a.meta ->> 'note' as note, u.email
    from public.audit_log a left join auth.users u on u.id = a.actor_id
    where a.action = 'access_reviewed'
    order by a.created_at desc, a.id desc limit 1
  )
  select jsonb_build_object(
    'last', (select jsonb_build_object('at', l.created_at, 'by', l.email, 'note', l.note)
             from last l),
    'due_at', coalesce((select l.created_at from last l),
                       (select min(s.granted_at) from public.staff_roles s
                        where s.revoked_at is null)) + interval '90 days');
$$;

create function public.admin_access_review() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  return public.access_review_state();
end $$;
grant execute on function public.admin_access_review() to authenticated;

create function public.admin_access_reviewed(note text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_note text := nullif(btrim(coalesce(admin_access_reviewed.note, ''), E' \t\r\n'), '');
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  if char_length(v_note) > 500 then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = 'Keep the note under 500 characters.';
  end if;
  perform public.audit('staff', 'access_reviewed', 'staff', null, jsonb_build_object(
    'note', v_note,
    'staff', (select coalesce(jsonb_agg(jsonb_build_object('user_id', x.user_id, 'roles', x.roles)
                order by x.user_id), '[]'::jsonb)
              from (select s.user_id, jsonb_agg(s.role order by s.role) as roles
                    from public.staff_roles s where s.revoked_at is null
                    group by s.user_id) x)));
  perform public.resolve_alert('access_review_due');
  return public.access_review_state();
end $$;
grant execute on function public.admin_access_reviewed(text) to authenticated;

create function public.access_review_watch(p_now timestamptz default now()) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if (public.access_review_state() ->> 'due_at')::timestamptz <= p_now then
    perform public.raise_alert('access_review_due', 'warn', 'access_review_due',
      'The quarterly staff access review is due: open Staff, check who can get in, and record it.');
  else
    perform public.resolve_alert('access_review_due');
  end if;
end $$;
grant execute on function public.access_review_watch(timestamptz) to service_role;

select cron.schedule('access-review-watch', '17 3 * * *', 'select public.access_review_watch()');
