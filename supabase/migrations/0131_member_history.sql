-- The member page's history held only what was written about the profile itself:
-- a cancelled date, and who asked for, made or fetched a copy of someone's data,
-- were in the log and on no screen.

create index audit_log_target_idx on public.audit_log (target_id, id desc);

-- As before (0038), with that history, who cancelled each date, no empty names
-- and how long a deletion waits.
create or replace function public.admin_member(user_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := admin_member.user_id;
  v_p public.profiles;
  v_safety boolean;
  v_all_support boolean;
begin
  perform public.require_staff(array['owner', 'support', 'safety']::public.staff_role[]);
  select * into v_p from public.profiles p where p.id = v_uid;
  if v_p.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  end if;
  v_safety := public.is_staff(array['owner', 'safety']::public.staff_role[]);
  v_all_support := public.is_staff(array['owner', 'support']::public.staff_role[]);
  perform public.audit('staff', 'member_viewed', 'profile', v_uid::text);
  return jsonb_build_object(
    'profile', jsonb_build_object(
      'id', v_p.id, 'first_name', nullif(btrim(v_p.first_name), ''),
      'age', date_part('year', age(v_p.birth_date))::int, 'gender', v_p.gender,
      'city_code', v_p.city_code,
      'area', (select a.name from public.areas a where a.id = v_p.area_id),
      'intent', v_p.intent, 'job_title', v_p.job_title, 'company', v_p.company,
      'education', v_p.education,
      'photos', coalesce((select jsonb_agg(jsonb_build_object('path', ph.storage_path,
                    'moderation', ph.moderation) order by ph.position)
                  from public.photos ph where ph.user_id = v_uid), '[]'::jsonb),
      'prompts', coalesce((select jsonb_agg(jsonb_build_object('question', q.question,
                     'answer', pp.answer) order by pp.position)
                   from public.profile_prompts pp join public.prompts q on q.id = pp.prompt_id
                   where pp.user_id = v_uid), '[]'::jsonb)),
    'account', (
      select jsonb_build_object('phone_e164', d.phone_e164, 'email', d.email,
        'created_at', v_p.created_at, 'last_active_at', v_p.last_active_at,
        'state', v_p.onboarding_state, 'suspended_at', v_p.suspended_at,
        'suspend_reason', v_p.suspend_reason, 'reliability', v_p.reliability,
        'cooldown_until', v_p.cooldown_until, 'is_test', v_p.is_test,
        'rejected_final_at', v_p.rejected_final_at, 'review_note', v_p.review_note,
        'erase_after', v_p.erase_after,
        'deletion_days', (public.cfg('hard_delete_after_days') #>> '{}')::int)
      from (select 1) one left join public.private_details d on d.user_id = v_uid),
    'verification', (
      select jsonb_build_object('status', v.status, 'provider', v.provider,
        'completed_at', v.completed_at,
        'doc_last4', (select d.doc_last4 from public.private_details d where d.user_id = v_uid))
      from public.verifications v where v.user_id = v_uid
      order by v.created_at desc limit 1),
    'intros', coalesce((
      select jsonb_agg(x.item order by x.at desc) from (
        select coalesce(i.sent_at, i.created_at) as at, jsonb_build_object(
          'intro_id', i.id, 'status', i.status, 'sent_at', i.sent_at,
          'with', jsonb_build_object('id', o.id,
            'first_name', nullif(btrim(o.first_name), ''))) as item
        from public.introductions i
        join public.profiles o on o.id = case when i.a_id = v_uid then i.b_id else i.a_id end
        where v_uid in (i.a_id, i.b_id)
        order by 1 desc limit 50) x), '[]'::jsonb),
    'dates', coalesce((
      select jsonb_agg(x.item order by x.at desc) from (
        select d.created_at as at, jsonb_build_object(
          'date_id', d.id, 'status', d.status, 'starts_at', s.starts_at, 'venue_name', v.name,
          'cancel_kind', d.cancel_kind, 'cancelled_at', d.cancelled_at,
          -- The member who cancelled it, or what staff wrote when they did.
          'cancelled_by', (select jsonb_build_object('id', c.id,
                             'first_name', nullif(btrim(c.first_name), ''))
                           from public.profiles c where c.id = d.cancelled_by),
          'cancel_note', (select l.meta ->> 'note' from public.audit_log l
                          where l.target_id = d.id::text and l.action = 'date_cancelled'
                          order by l.id desc limit 1),
          'with', jsonb_build_object('id', o.id,
            'first_name', nullif(btrim(o.first_name), ''))) as item
        from public.introductions i
        join public.dates d on d.intro_id = i.id
        join public.profiles o on o.id = case when i.a_id = v_uid then i.b_id else i.a_id end
        left join public.venue_slots s on s.id = d.slot_id
        left join public.venues v on v.id = s.venue_id
        where v_uid in (i.a_id, i.b_id)
        order by d.created_at desc limit 50) x), '[]'::jsonb),
    'payments', coalesce((
      select jsonb_agg(jsonb_build_object('payment_id', y.id, 'date_id', y.date_id,
               'purpose', y.purpose, 'amount_paise', y.amount_paise, 'status', y.status,
               'created_at', y.created_at) order by y.created_at desc)
      from public.payments y where y.user_id = v_uid), '[]'::jsonb),
    'reports_by', coalesce((
      select jsonb_agg(jsonb_build_object('id', r.id, 'reported_id', r.reported_id,
               'category', r.category, 'priority', r.priority, 'status', r.status,
               'created_at', r.created_at) order by r.created_at desc)
      from public.reports r where r.reporter_id = v_uid), '[]'::jsonb),
    'reports_about', coalesce((
      select jsonb_agg(jsonb_build_object('id', r.id, 'reporter_id', r.reporter_id,
               'category', r.category, 'priority', r.priority, 'status', r.status,
               'created_at', r.created_at, 'resolution', r.resolution)
               order by r.created_at desc)
      from public.reports r where r.reported_id = v_uid), '[]'::jsonb),
    -- Missed check-ins and calls for help on their dates, theirs or the other's.
    'incidents', coalesce((
      select jsonb_agg(
               case when v_safety then public.incident_record(c.id)
                    else public.incident_record(c.id) - 'note' end
               order by c.escalated_at desc)
      from public.date_checkins c
      join public.dates d on d.id = c.date_id
      join public.introductions i on i.id = d.intro_id
      where v_uid in (i.a_id, i.b_id) and c.escalated_at is not null), '[]'::jsonb),
    -- What the other person on a date said about them not turning up.
    'no_shows', coalesce((
      select jsonb_agg(jsonb_build_object('date_id', f.date_id,
               'outcome', f.no_show_outcome, 'at', f.created_at,
               'by', jsonb_build_object('id', o.id,
                 'first_name', nullif(btrim(o.first_name), '')))
               order by f.created_at desc)
      from public.feedback f
      join public.dates d on d.id = f.date_id
      join public.introductions i on i.id = d.intro_id
      join public.profiles o on o.id = f.user_id
      where v_uid in (i.a_id, i.b_id) and f.user_id <> v_uid
        and f.no_show_outcome is not null), '[]'::jsonb),
    'support', coalesce((
      select jsonb_agg(public.support_item(q.id) order by q.created_at desc)
      from public.support_requests q
      where q.user_id = v_uid
        and (v_all_support or public.support_is_safety_matter(q.id))), '[]'::jsonb),
    'audit', coalesce((
      select jsonb_agg(x.item order by x.at desc, x.id desc) from (
        select e.at, e.id, jsonb_strip_nulls(jsonb_build_object('at', e.at, 'action', e.action,
          'actor_kind', e.actor_kind, 'actor_id', e.actor_id, 'meta', e.meta,
          -- Who did the things someone may have to answer for, by name.
          'by', case when e.actor_kind = 'staff' and e.action in ('export_requested',
                    'export_downloaded', 'member_deletion_ordered', 'member_erasure_ordered',
                    'date_cancelled', 'closed_as_underage')
                  then (select u.email from auth.users u where u.id = e.actor_id) end,
          'date', e.date)) as item
        from (
          -- About them. Of the views of this page, this one alone.
          select l.created_at as at, l.id, l.action, l.actor_kind, l.actor_id, l.meta,
            null::jsonb as date
          from public.audit_log l
          where l.target_id = v_uid::text
            and (l.action <> 'member_viewed' or l.id = (
              select max(v.id) from public.audit_log v
              where v.target_id = v_uid::text and v.action = 'member_viewed'))
          union all
          -- A date of theirs that staff cancelled.
          select l.created_at, l.id, l.action, l.actor_kind, l.actor_id, l.meta,
            jsonb_build_object('starts_at', s.starts_at, 'venue_name', c.name,
              'with', jsonb_build_object('id', o.id,
                'first_name', nullif(btrim(o.first_name), '')))
          from public.introductions i
          join public.dates d on d.intro_id = i.id
          join public.profiles o on o.id = case when i.a_id = v_uid then i.b_id else i.a_id end
          join public.audit_log l on l.target_id = d.id::text and l.action = 'date_cancelled'
          left join public.venue_slots s on s.id = d.slot_id
          left join public.venues c on c.id = s.venue_id
          where v_uid in (i.a_id, i.b_id)
          union all
          -- A copy of their data: asked for and fetched.
          select l.created_at, l.id, l.action, l.actor_kind, l.actor_id, l.meta, null
          from public.data_requests q
          join public.audit_log l on l.target_id = q.id::text
          where q.user_id = v_uid and q.kind = 'export'
          union all
          -- And made, which the server does without a line in the log.
          select q.completed_at, 0,
            case q.status when 'done' then 'export_made' else 'export_failed' end,
            'system', null, null, null
          from public.data_requests q
          where q.user_id = v_uid and q.kind = 'export' and q.completed_at is not null
            and q.status in ('done', 'failed')
        ) e
        order by e.at desc, e.id desc limit 100) x), '[]'::jsonb));
end $$;
