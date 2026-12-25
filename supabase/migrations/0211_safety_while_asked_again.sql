-- Being asked to agree to a new notice never stands between a member and their
-- safety. The check-in, the shared date, reports, blocks and writing to Mila
-- ask for no agreement already. The one thing missing was who there is to
-- report: introductions and event guests are otherwise read only by screens
-- that do ask.

-- Everyone the member can report or block, newest first: those introduced (by
-- the date, where there is one) and event guests while the event shows them.
create function public.safety_people() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_uid uuid := public.require_member();
begin
  return coalesce((
    with met as (
      select case when i.a_id = v_uid then i.b_id else i.a_id end as other,
             case when d.id is null then 'intro' else 'date' end as context_type,
             coalesce(d.id, i.id) as context_id,
             coalesce(d.created_at, i.sent_at) as at
      from public.introductions i
      left join public.dates d on d.intro_id = i.id
      where v_uid in (i.a_id, i.b_id) and i.sent_at is not null
      union all
      select r.user_id, 'event', e.id, e.starts_at
      from public.event_rsvps mine
      join public.events e on e.id = mine.event_id
      join public.event_rsvps r on r.event_id = e.id
      where mine.user_id = v_uid and public.event_peers(v_uid, r.user_id, e.id)
    ), latest as (
      select distinct on (m.other) m.* from met m
      where not exists (select 1 from public.blocks k
                        where k.blocker_id = v_uid and k.blocked_id = m.other)
      order by m.other, m.at desc
    )
    select jsonb_agg(jsonb_build_object(
             'user_id', l.other,
             -- "A member" for someone who has left or ended contact.
             'first_name', public.member_card(l.other, false) ->> 'first_name',
             'context_type', l.context_type,
             'context_id', l.context_id,
             'at', l.at) order by l.at desc)
    from (select * from latest order by at desc limit 50) l), '[]'::jsonb);
end $$;
grant execute on function public.safety_people() to authenticated;
