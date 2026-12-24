-- The waitlist lets everyone but men straight in. Someone let in that way who
-- then corrects their gender to man goes back into the line, and waits there as
-- any man does. Someone let in by an invite or a partner's code stays in.
--
-- The correction is mostly made after the identity check, so the line also
-- stands between them and sending their profile for review.

alter table public.waitlist add column sent_back_at timestamptz;
comment on column public.waitlist.sent_back_at is
  'When a corrected gender put someone who had been let in back into the line.';

-- Back in the line, and their turn not yet come.
create function public.is_sent_back(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select not public.is_admitted(p_user_id) and exists (
    select 1 from public.waitlist w
    join public.private_details d on d.phone_e164 = w.phone_e164
    where d.user_id = p_user_id and w.sent_back_at is not null);
$$;

-- As before (0142), and back into the line where the correction calls for it.
create or replace function public.profiles_gender_corrected() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_city text;
begin
  if auth.uid() is distinct from new.id then
    return null;
  end if;
  if new.gender = 'man'
     and not exists (select 1 from public.invites i where i.redeemed_by = new.id)
     and not exists (select 1 from public.partner_members m where m.user_id = new.id) then
    update public.waitlist w set admitted_at = null, sent_back_at = now()
    from public.private_details d
    where d.user_id = new.id and w.phone_e164 = d.phone_e164 and w.admitted_at is not null;
  end if;
  update public.waitlist w set gender = new.gender
  from public.private_details d
  where d.user_id = new.id and w.phone_e164 = d.phone_e164
  returning w.city_code into v_city;
  update public.moderation_queue m set status = 'approved', decided_at = now()
  where m.user_id = new.id and m.reason = 'gender_mismatch' and m.status = 'pending'
    and exists (
      select 1 from (
        select v.doc_gender from public.verifications v
        where v.user_id = new.id and v.status = 'passed'
        order by v.created_at desc limit 1) latest
      where latest.doc_gender = new.gender::text);
  perform public.audit('member', 'gender_corrected', 'profile', new.id::text,
    jsonb_build_object('from', old.gender, 'to', new.gender));
  -- Straight back in where the line has room, or for anyone who isn't a man.
  if public.is_sent_back(new.id) then
    perform public.admit_waitlist(v_city);
  end if;
  return null;
end $$;

-- As before (0092). Someone sent back is neither counted as in, nor taken for
-- in because they are past the identity check.
create or replace function public.admit_waitlist(p_city text) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_max numeric;
  v_test boolean;
  v_men int;
  v_others int;
  v_count int := 0;
  v_row record;
begin
  perform pg_advisory_xact_lock(hashtextextended('admit_waitlist:' || p_city, 0));
  select c.max_male_share into v_max from public.cities c where c.code = p_city and c.is_open;
  if not found then
    return 0;
  end if;

  -- Already in by another door: their place closes, without a message.
  update public.waitlist w set admitted_at = now()
  from public.private_details d join public.profiles p on p.id = d.user_id
  where w.city_code = p_city and w.admitted_at is null and d.phone_e164 = w.phone_e164
    and ((p.onboarding_state <> 'phone_verified' and w.sent_back_at is null)
         or public.is_admitted(p.id));

  for v_row in
    update public.waitlist w set admitted_at = now()
    where w.city_code = p_city and w.admitted_at is null and w.gender is distinct from 'man'
    returning w.id, w.phone_e164, w.created_at
  loop
    v_count := v_count + 1;
    perform public.notify_admitted(v_row.phone_e164, v_row.created_at);
  end loop;

  foreach v_test in array array[false, true] loop
    select count(*) filter (where p.gender = 'man'),
           count(*) filter (where p.gender is distinct from 'man')
      into v_men, v_others
    from public.profiles p
    where p.city_code = p_city and p.deleted_at is null and p.is_test = v_test
      and p.onboarding_state in ('id_verified', 'interview_done', 'profile_submitted',
                                 'approved', 'rejected', 'active', 'paused')
      and not public.is_sent_back(p.id);

    v_men := v_men + (
      select count(*) from public.waitlist w
      join public.private_details d on d.phone_e164 = w.phone_e164
      join public.profiles p on p.id = d.user_id
      where w.city_code = p_city and w.gender = 'man' and p.is_test = v_test
        and w.admitted_at > now() - interval '14 days'
        and p.onboarding_state = 'phone_verified');

    for v_row in
      select w.id, w.phone_e164, w.created_at from public.waitlist w
      where w.city_code = p_city and w.gender = 'man' and w.admitted_at is null
        and public.is_test_phone(w.phone_e164) = v_test
      order by w.created_at, w.id
    loop
      exit when (v_men + 1)::numeric / (v_others + v_men + 1) > v_max;
      update public.waitlist w set admitted_at = now() where w.id = v_row.id;
      v_men := v_men + 1;
      v_count := v_count + 1;
      perform public.notify_admitted(v_row.phone_e164, v_row.created_at);
    end loop;
  end loop;
  return v_count;
end $$;

-- Their profile waits for their turn too.
create function public.profiles_wait_their_turn() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if public.is_sent_back(new.id) then
    raise exception using errcode = 'P0001', message = 'waitlisted',
      detail = 'You''re on the waitlist. We''ll tell you when it''s your turn.';
  end if;
  return new;
end $$;
create trigger profiles_wait_their_turn before update of onboarding_state on public.profiles
  for each row when (new.onboarding_state = 'profile_submitted'
    and old.onboarding_state = 'interview_done')
  execute function public.profiles_wait_their_turn();

-- As before (0026), and the line for someone sent back to it, once the basics
-- are filled in.
create or replace function public.get_onboarding() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_state public.onboarding_state;
  v_erase timestamptz;
  v_route text;
  v_missing text[] := array[]::text[];
  v_step int;
begin
  if v_uid is null then
    raise exception using errcode = 'P0001', message = 'not_signed_in', detail = 'Sign in again.';
  end if;
  select p.onboarding_state, p.erase_after into v_state, v_erase
  from public.profiles p where p.id = v_uid;
  if v_state is null then
    return jsonb_build_object('state', 'new', 'next_route', '/auth/phone', 'missing', '[]'::jsonb);
  end if;

  update public.profiles p set last_active_at = now()
  where p.id = v_uid and p.last_active_at < now() - interval '1 hour';

  if v_state = 'banned' then
    v_route := '/blocked';
  elsif v_state = 'deleted' then
    v_route := '/restore';
  elsif not public.has_core_consent(v_uid) then
    v_route := '/consent';
    v_missing := array['consent'];
  elsif v_state in ('new', 'phone_verified') then
    if public.is_admitted(v_uid) then
      v_route := '/onboarding/verify';
      v_missing := array['verification'];
    else
      v_route := '/join';
      v_missing := array['invite_or_waitlist'];
    end if;
  elsif v_state = 'id_verified' and exists (
      select 1 from public.profiles p
      where p.id = v_uid and (p.first_name = '' or p.gender is null
        or cardinality(p.interested_in) = 0 or p.city_code is null or p.area_id is null
        or p.intent is null)) then
    v_route := '/onboarding/basics';
    v_missing := array['basics'];
  elsif v_state in ('id_verified', 'interview_done') and public.is_sent_back(v_uid) then
    v_route := '/join';
    v_missing := array['invite_or_waitlist'];
  elsif v_state = 'id_verified' then
    -- First unanswered quick-tap step, then written answers, then preferences.
    select s.step into v_step from (
      select q.id, row_number() over (order by q.sort, q.id) as step
      from public.interview_questions q where q.is_active and q.kind <> 'written') s
    where not exists (select 1 from public.interview_answers a
                      where a.user_id = v_uid and a.question_id = s.id)
    order by s.step limit 1;
    if v_step is not null then
      v_route := '/onboarding/interview/' || v_step;
      v_missing := array['interview'];
    else
      select s.step into v_step from (
        select q.id, row_number() over (order by q.sort, q.id) as step
        from public.interview_questions q where q.is_active and q.kind = 'written') s
      where not exists (select 1 from public.interview_answers a
                        where a.user_id = v_uid and a.question_id = s.id)
      order by s.step limit 1;
      if v_step is not null then
        v_route := '/onboarding/written/' || v_step;
        v_missing := array['written_answers'];
      else
        v_route := '/onboarding/preferences';
        v_missing := array['preferences'];
      end if;
    end if;
  elsif v_state = 'interview_done' then
    v_route := '/onboarding/profile';
    v_missing := array['profile'];
  elsif v_state in ('profile_submitted', 'rejected') then
    v_route := '/onboarding/review';
  else
    v_route := '/intros';
  end if;

  return jsonb_build_object('state', v_state, 'next_route', v_route,
    'missing', to_jsonb(v_missing))
    || case when v_state = 'deleted' and v_erase is not null
            then jsonb_build_object('hard_delete_on',
                   (v_erase at time zone 'Asia/Kolkata')::date)
            else '{}'::jsonb end;
end $$;
