-- The words that hold a yes-note for a reviewer were never looked for in the
-- answers on a profile. A prompt is refused with the word named, as one with a
-- phone number is: every answer is reviewed anyway, so the member can put it
-- right before anyone has to.

-- The first listed word in the text, or null.
create function public.listed_word(p_text text) returns text
language sql stable security definer set search_path = '' as $$
  select (regexp_match(lower(coalesce(p_text, '')), (
    select '\m(' || string_agg(regexp_replace(t, '[^a-z0-9 ]', '', 'g'), '|') || ')\M'
    from jsonb_array_elements_text(public.cfg('note_review_terms')) as t
    where t ~ '[a-z0-9]')))[1];
$$;
revoke execute on function public.listed_word(text) from public, anon, authenticated;

-- As before (0040), also refusing those words. An answer saved again unchanged
-- is left alone, so a change to the list takes nothing already there away.
create or replace function public.save_prompt("position" smallint, prompt_id text, answer text)
returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_uid uuid := public.require_state(array['interview_done', 'approved', 'rejected', 'active',
    'paused']::public.onboarding_state[]);
  v_position smallint := save_prompt."position";
  v_prompt text := save_prompt.prompt_id;
  v_answer text := regexp_replace(coalesce(save_prompt.answer, ''), '^\s+|\s+$', '', 'g');
  v_contact text;
  v_word text;
  v_id uuid;
begin
  if v_position is null or v_position not between 0 and 2
     or not exists (select 1 from public.prompts p where p.id = v_prompt and p.is_active) then
    raise exception using errcode = 'P0001', message = 'invalid_prompt',
      detail = 'Pick one of the prompts.';
  elsif char_length(v_answer) < 10 then
    raise exception using errcode = 'P0001', message = 'too_short',
      detail = 'Write at least 10 characters.';
  elsif char_length(v_answer) > 200 then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = 'Keep it under 200 characters.';
  end if;
  v_contact := public.contact_detail_in(v_answer);
  v_word := public.listed_word(v_answer);
  if v_contact is not null then
    raise exception using errcode = 'P0001', message = 'contains_contact_details',
      detail = format('Leave out phone numbers, handles and links. Take out "%s".', v_contact);
  elsif v_word is not null and not exists (
      select 1 from public.profile_prompts pp
      where pp.user_id = v_uid and pp.position = v_position and pp.answer = v_answer) then
    raise exception using errcode = 'P0001', message = 'contains_blocked_words',
      detail = format('Please put that another way. Take out "%s".', v_word);
  elsif exists (select 1 from public.profile_prompts pp
                where pp.user_id = v_uid and pp.prompt_id = v_prompt
                  and pp.position <> v_position) then
    raise exception using errcode = 'P0001', message = 'duplicate_prompt',
      detail = 'You''ve already answered that one.';
  end if;

  insert into public.profile_prompts as pp (user_id, prompt_id, answer, position)
  values (v_uid, v_prompt, v_answer, v_position)
  on conflict (user_id, position) do update set
    prompt_id = excluded.prompt_id,
    answer = excluded.answer,
    moderation = case when pp.answer = excluded.answer and pp.prompt_id = excluded.prompt_id
                      then pp.moderation else 'pending' end,
    rejection_reason = case when pp.answer = excluded.answer
                             and pp.prompt_id = excluded.prompt_id
                            then pp.rejection_reason end
  returning id into v_id;

  -- Before the first approval the whole profile is reviewed; after it, edits are.
  if exists (select 1 from public.profiles p where p.id = v_uid and p.is_reviewed
             and p.onboarding_state <> 'rejected')
     and exists (select 1 from public.profile_prompts pp
                 where pp.id = v_id and pp.moderation = 'pending') then
    perform public.queue_for_review('prompt', v_id, v_uid, 'edited');
  end if;
end $$;

-- The staff settings screen says what the list is for.
update public.app_config
set description = 'Words that hold a note for a reviewer, and are not allowed in a prompt answer.'
where key = 'note_review_terms';
