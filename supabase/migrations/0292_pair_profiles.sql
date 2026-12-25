-- The match desk compares one photo and the prompts; a reviewer can now open the
-- two whole profiles side by side (plan section 4, weekly match review).

-- Everything a reviewer may weigh: what the other member would see, what they
-- said in the interview, and what they ask of the other person. No phone, email,
-- surname or birth date.
create function public.review_full_profile(p_user_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', p.id, 'first_name', p.first_name, 'gender', p.gender,
    'interested_in', p.interested_in,
    'age', date_part('year', age(p.birth_date))::int,
    'area_id', p.area_id, 'area', a.name, 'intent', p.intent,
    'job_title', p.job_title, 'company', p.company, 'education', p.education,
    'height_cm', p.height_cm, 'languages', p.languages, 'religion', p.religion,
    'diet', p.diet, 'smoking', p.smoking, 'drinking', p.drinking,
    'has_children', p.has_children, 'wants_children', p.wants_children,
    'photos', coalesce((
      select jsonb_agg(ph.storage_path order by ph.position)
      from public.photos ph where ph.user_id = p.id and ph.moderation = 'approved'), '[]'::jsonb),
    'prompts', coalesce((
      select jsonb_agg(jsonb_build_object('question', q.question, 'answer', pp.answer)
                       order by pp.position)
      from public.profile_prompts pp join public.prompts q on q.id = pp.prompt_id
      where pp.user_id = p.id and pp.moderation = 'approved'), '[]'::jsonb),
    'interview', coalesce((
      select jsonb_agg(jsonb_build_object('question', iq.question, 'answer', coalesce(
          ia.written,
          (select string_agg(o ->> 'label', ', ' order by o ->> 'label')
           from jsonb_array_elements(iq.options) o
           where o ->> 'id' = any (ia.choice_ids)),
          ia.scale_value || ' of 5')) order by iq.sort, iq.id)
      from public.interview_answers ia
      join public.interview_questions iq on iq.id = ia.question_id
      where ia.user_id = p.id), '[]'::jsonb),
    'preferences', coalesce((
      select jsonb_agg(jsonb_build_object('attribute', pr.attribute,
          'importance', pr.importance, 'value', pr.value)
        order by pr.importance, pr.attribute)
      from public.preferences pr where pr.user_id = p.id), '[]'::jsonb))
  from public.profiles p left join public.areas a on a.id = p.area_id
  where p.id = p_user_id;
$$;

create function public.admin_pair_profiles(intro_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_intro public.introductions;
  v_score public.pair_scores;
begin
  perform public.require_match_reviewer();
  select * into v_intro from public.introductions i where i.id = admin_pair_profiles.intro_id;
  if v_intro.id is null then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'No such introduction.';
  end if;
  select * into v_score from public.pair_scores s
  where s.run_id = v_intro.run_id and s.a_id = v_intro.a_id and s.b_id = v_intro.b_id;

  perform public.audit('staff', 'match_member_viewed', 'profile', v_intro.a_id::text);
  perform public.audit('staff', 'match_member_viewed', 'profile', v_intro.b_id::text);
  return jsonb_build_object(
    'intro_id', v_intro.id, 'run_id', v_intro.run_id, 'city_code', v_intro.city_code,
    'status', v_intro.status, 'final', v_intro.final_score,
    'note_for_a', v_intro.note_for_a, 'note_for_b', v_intro.note_for_b,
    'score_ab', v_score.score_ab, 'score_ba', v_score.score_ba, 'parts', v_score.parts,
    'travel_minutes', (select t.minutes from public.area_travel_minutes t
                       join public.profiles x on x.id = v_intro.a_id and x.area_id = t.from_area
                       join public.profiles y on y.id = v_intro.b_id and y.area_id = t.to_area),
    'a', public.review_full_profile(v_intro.a_id),
    'b', public.review_full_profile(v_intro.b_id));
end $$;
grant execute on function public.admin_pair_profiles(uuid) to authenticated;
