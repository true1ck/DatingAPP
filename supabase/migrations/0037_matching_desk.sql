-- The matching desk: whether this week has been run, notes that stay cleared,
-- runs with pairs still waiting, and finding the people who have nobody.

-- The week the next weekly run would be for, and the run it already has.
-- The same day and hour as the engine's `next_drop_date`.
create function public.admin_week_run(city_code text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_local timestamp := now() at time zone 'Asia/Kolkata';
  v_days int;
  v_week date;
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  v_days := (4 - extract(isodow from v_local)::int + 7) % 7;
  if v_days = 0 and extract(hour from v_local) >= 20 then
    v_days := 7;
  end if;
  v_week := v_local::date + v_days;
  return jsonb_build_object('week_start', v_week, 'run_id', (
    select r.id from public.match_runs r
    where r.city_code = admin_week_run.city_code and r.kind = 'weekly'
      and r.week_start = v_week and r.status <> 'failed'));
end $$;
grant execute on function public.admin_week_run(text) to authenticated;

create or replace function public.admin_runs(city_code text default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(item order by started_at desc)
    from (
      select r.started_at, jsonb_build_object(
        'id', r.id, 'city_code', r.city_code, 'kind', r.kind, 'week_start', r.week_start,
        'status', r.status, 'pool_size', r.pool_size, 'pairs_proposed', r.pairs_proposed,
        'waiting', (select count(*) from public.introductions i where i.run_id = r.id
                    and i.status = 'proposed'),
        'approved', (select count(*) from public.introductions i where i.run_id = r.id
                     and i.status in ('approved', 'sent', 'mutual', 'closed', 'expired')),
        'held', (select count(*) from public.introductions i
                 where i.run_id = r.id and i.status = 'held'),
        'error', r.error, 'started_at', r.started_at) as item
      from public.match_runs r
      where admin_runs.city_code is null or r.city_code = admin_runs.city_code
      order by r.started_at desc
      limit 20
    ) recent), '[]'::jsonb);
end $$;

-- A note left out is not touched; a note sent empty is cleared.
create or replace function public.admin_pair_action(
  intro_id uuid, action text, swap_with uuid default null,
  note_for_a text default null, note_for_b text default null, keep_id uuid default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_staff uuid := public.require_match_reviewer();
  v_intro public.introductions;
  v_note_a text := btrim(admin_pair_action.note_for_a, E' \t\r\n');
  v_note_b text := btrim(admin_pair_action.note_for_b, E' \t\r\n');
  v_next_a text;
  v_next_b text;
  v_max int := (public.cfg('intro_note_max_chars') #>> '{}')::int;
  v_score public.pair_scores;
  v_new uuid;
  v_status public.intro_status;
begin
  select * into v_intro from public.introductions i
  where i.id = admin_pair_action.intro_id for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'No such introduction.';
  end if;
  if v_intro.sent_at is not null or v_intro.status not in ('proposed', 'approved', 'held') then
    raise exception using errcode = 'P0001', message = 'already_sent',
      detail = 'This introduction can no longer be changed.';
  end if;
  v_status := v_intro.status;
  v_next_a := case when v_note_a is null then v_intro.note_for_a else nullif(v_note_a, '') end;
  v_next_b := case when v_note_b is null then v_intro.note_for_b else nullif(v_note_b, '') end;

  if action in ('approve', 'edit_note') then
    if greatest(char_length(v_note_a), char_length(v_note_b)) > v_max then
      raise exception using errcode = 'P0001', message = 'too_long',
        detail = format('Keep a note under %s characters.', v_max);
    end if;
    if public.has_contact_details(concat_ws(' ', v_note_a, v_note_b)) then
      raise exception using errcode = 'P0001', message = 'contains_contact_details',
        detail = 'Notes can''t carry contact details or links.';
    end if;
  end if;

  if action = 'approve' then
    if v_next_a is null or v_next_b is null then
      raise exception using errcode = 'P0001', message = 'note_required',
        detail = 'Write both notes before approving.';
    end if;
    v_status := 'approved';
  elsif action = 'hold' then
    v_status := 'held';
  elsif action = 'edit_note' then
    if v_note_a is null and v_note_b is null then
      raise exception using errcode = 'P0001', message = 'note_required',
        detail = 'Nothing to change.';
    end if;
    if v_status = 'approved' and (v_next_a is null or v_next_b is null) then
      raise exception using errcode = 'P0001', message = 'note_required',
        detail = 'An approved pair needs both notes. Hold it first.';
    end if;
  elsif action = 'swap' then
    if keep_id is null or keep_id not in (v_intro.a_id, v_intro.b_id) or swap_with is null then
      raise exception using errcode = 'P0001', message = 'invalid_swap',
        detail = 'Say who stays and who to put in.';
    end if;
    select * into v_score from public.pair_scores s
    where s.run_id = v_intro.run_id
      and s.a_id = least(keep_id, swap_with) and s.b_id = greatest(keep_id, swap_with);
    if not found or not public.in_matching_pool(swap_with)
       or public.pair_is_excluded(keep_id, swap_with) then
      raise exception using errcode = 'P0001', message = 'invalid_swap',
        detail = 'That member can''t be introduced to them.';
    end if;
    if public.run_load(v_intro.run_id, swap_with) >= public.member_weekly_cap(swap_with) then
      raise exception using errcode = 'P0001', message = 'at_cap',
        detail = 'They already have as many introductions as allowed this week.';
    end if;
    v_status := 'cancelled';
  else
    raise exception using errcode = 'P0001', message = 'invalid_action',
      detail = 'Unknown action.';
  end if;

  update public.introductions i
  set status = v_status,
      note_for_a = case when action in ('approve', 'edit_note') then v_next_a
                        else i.note_for_a end,
      note_for_b = case when action in ('approve', 'edit_note') then v_next_b
                        else i.note_for_b end,
      -- Fixing a note is not a decision: a pair held later for lack of one
      -- must still count as unreviewed.
      reviewed_by = case when action = 'edit_note' then i.reviewed_by else v_staff end,
      reviewed_at = case when action = 'edit_note' then i.reviewed_at else now() end
  where i.id = v_intro.id;

  if action = 'swap' then
    insert into public.introductions
      (run_id, city_code, a_id, b_id, source, status, final_score)
    values (v_intro.run_id, v_intro.city_code, v_score.a_id, v_score.b_id, 'manual',
            'proposed', v_score.final)
    returning id into v_new;
  end if;

  perform public.audit('staff', 'pair_' || action, 'introduction', v_intro.id::text,
    case when action = 'swap' then jsonb_build_object('replaced_by', v_new) end);
  return jsonb_build_object('intro_id', coalesce(v_new, v_intro.id),
    'status', case when action = 'swap' then 'proposed' else v_status::text end);
end $$;

---------------------------------------------------------------------------
-- Finding people to introduce
---------------------------------------------------------------------------
-- Approved members of one city, not on hold, by the start of their first name.
create function public.admin_match_search(q text, city_code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_q text := btrim(coalesce(admin_match_search.q, ''));
  v_found jsonb;
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  if char_length(v_q) < 2 then
    raise exception using errcode = 'P0001', message = 'too_short',
      detail = 'Type at least 2 characters.';
  end if;
  select coalesce(jsonb_agg(public.review_mini_profile(x.id) order by x.first_name, x.id),
                  '[]'::jsonb)
  into v_found
  from (
    select p.id, p.first_name from public.profiles p
    where p.city_code = admin_match_search.city_code
      and p.onboarding_state in ('approved', 'active') and public.member_is_safe(p.id)
      and starts_with(lower(p.first_name), lower(v_q))
    order by p.first_name, p.id
    limit 25
  ) x;
  perform public.audit('staff', 'match_search', 'profile', null,
    jsonb_build_object('found', jsonb_array_length(v_found)));
  return v_found;
end $$;
grant execute on function public.admin_match_search(text, text) to authenticated;

-- One member as the matching desk sees them; null when they can't be introduced.
create function public.admin_match_member(user_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := admin_match_member.user_id;
  v_out jsonb;
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  select public.review_mini_profile(p.id) || jsonb_build_object('city_code', p.city_code)
  into v_out
  from public.profiles p
  where p.id = v_uid and p.onboarding_state in ('approved', 'active')
    and public.member_is_safe(p.id);
  if v_out is not null then
    perform public.audit('staff', 'match_member_viewed', 'profile', v_uid::text);
  end if;
  return v_out;
end $$;
grant execute on function public.admin_match_member(uuid) to authenticated;

-- Who has had no introduction in the last week, longest waiting first.
create function public.admin_unmatched(city_code text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  return coalesce((
    select jsonb_agg(x.item order by x.last_intro nulls first, x.joined, x.id)
    from (
      select p.id, p.created_at as joined, p.last_intro_at as last_intro,
        jsonb_build_object(
          'id', p.id, 'first_name', p.first_name, 'gender', p.gender,
          'age', date_part('year', age(p.birth_date))::int,
          'area', (select a.name from public.areas a where a.id = p.area_id),
          'last_intro_at', p.last_intro_at, 'joined_at', p.created_at) as item
      from public.profiles p
      where p.city_code = admin_unmatched.city_code
        and p.onboarding_state in ('approved', 'active') and public.member_is_safe(p.id)
        and p.paused_at is null and (p.cooldown_until is null or p.cooldown_until < now())
        and not exists (
          select 1 from public.introductions i
          where p.id in (i.a_id, i.b_id) and i.status <> 'cancelled'
            and i.created_at > now() - interval '7 days')
      order by p.last_intro_at nulls first, p.created_at, p.id
      limit 100
    ) x), '[]'::jsonb);
end $$;
grant execute on function public.admin_unmatched(text) to authenticated;
