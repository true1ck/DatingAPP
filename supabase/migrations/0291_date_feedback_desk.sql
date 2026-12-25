-- Staff read what members say after a date (plan section 11, learning plan 1:
-- read it weekly and adjust the weights by hand). Two views, because members
-- agreed to two different things:
--   matching  answers of members who said yes to research on improving matching
--   concerns  anyone's "I didn't feel safe" or "they weren't as their profile",
--             which is about keeping members safe
-- The counts above them are of everyone, as the launch numbers already are.

create index feedback_created_idx on public.feedback (created_at desc);

create function public.admin_date_feedback(
  show text default 'matching', city_code text default null, before timestamptz default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_show text := coalesce(admin_date_feedback.show, 'matching');
  v_city text := admin_date_feedback.city_code;
  v_before timestamptz := coalesce(admin_date_feedback.before, 'infinity');
  v_since timestamptz := now() - interval '28 days';
  v_totals jsonb;
  v_rows jsonb;
  v_found int;
begin
  perform public.require_staff(array['owner', 'safety']::public.staff_role[]);
  if v_show not in ('matching', 'concerns') then
    raise exception using errcode = 'P0001', message = 'invalid_value', detail = 'No such view.';
  end if;

  with answers as (
    -- One row a member and date; an answer only to a no-show claim is not one.
    select f.date_id, f.user_id, f.meet_again, f.matched_profile, f.felt_safe, f.showed_up,
      f.comment, f.created_at, i.city_code, i.run_id, i.a_id, i.b_id, d.slot_id,
      coalesce((select c.granted from public.consents c
                where c.user_id = f.user_id and c.purpose = 'research'
                order by c.created_at desc, c.id desc limit 1), false) as research
    from public.feedback f
    join public.profiles p on p.id = f.user_id and not p.is_test
    join public.dates d on d.id = f.date_id
    join public.introductions i on i.id = d.intro_id
    where f.showed_up is not null and (v_city is null or i.city_code = v_city)
  ),
  totals as (
    select jsonb_build_object(
      'since', v_since,
      'answers', count(*),
      'meet_again_yes', count(*) filter (where meet_again = 'yes'),
      'meet_again_not_sure', count(*) filter (where meet_again = 'not_sure'),
      'meet_again_no', count(*) filter (where meet_again = 'no'),
      'felt_unsafe', count(*) filter (where felt_safe is false),
      'not_as_profile', count(*) filter (where matched_profile = 'no'),
      'research', count(*) filter (where research)) as t
    from answers where created_at >= v_since
  ),
  page as (
    select a.* from answers a
    where a.created_at < v_before
      and case v_show
        when 'matching' then a.research
        else a.felt_safe is false or a.matched_profile = 'no' end
    order by a.created_at desc, a.date_id, a.user_id
    limit 51
  )
  select (select t from totals),
    coalesce((
      select jsonb_agg(jsonb_build_object(
          'date_id', x.date_id, 'created_at', x.created_at, 'city_code', x.city_code,
          'date_at', (select s.starts_at from public.venue_slots s where s.id = x.slot_id),
          'member_id', x.user_id, 'member', me.first_name,
          'other_id', other.id, 'other', other.first_name,
          'meet_again', x.meet_again, 'matched_profile', x.matched_profile,
          'felt_safe', x.felt_safe, 'showed_up', x.showed_up, 'comment', x.comment,
          -- The score of this pair from the writer's side, to judge the weights by.
          'parts', (select s.parts -> case when x.user_id = x.a_id then 'ab' else 'ba' end
                    from public.pair_scores s
                    where s.run_id = x.run_id and s.a_id = x.a_id and s.b_id = x.b_id))
        order by x.created_at desc, x.date_id, x.user_id)
      from (select * from page order by created_at desc, date_id, user_id limit 50) x
      join public.profiles me on me.id = x.user_id
      join public.profiles other
        on other.id = case when x.user_id = x.a_id then x.b_id else x.a_id end), '[]'::jsonb),
    (select count(*) from page)
  into v_totals, v_rows, v_found;

  perform public.audit('staff', 'feedback_read', 'feedback', null,
    jsonb_build_object('show', v_show, 'city_code', v_city, 'rows', jsonb_array_length(v_rows)));
  return jsonb_build_object('totals', v_totals, 'rows', v_rows, 'more', v_found > 50);
end $$;
grant execute on function public.admin_date_feedback(text, text, timestamptz) to authenticated;
