-- What counts as a contact detail, and saying which words did.
--
-- The first version refused ordinary writing: "18.30 - 20.30" and "27.12.2026"
-- are eight digits, "the gate.In case of rain" reads as a web address, and
-- "no Instagram stories" names an app. It also never said what it had seen.

-- The first contact detail found in the text, as written, or null.
create function public.contact_detail_in(p_text text) returns text
language plpgsql immutable set search_path = '' as $$
declare
  v_text text := coalesce(p_text, '');
  v_numbers text;
  v_found text;
  v_match text[];
  -- An app's name alone is fine. It counts when it is offered as a way to
  -- reach someone, or comes with a handle.
  v_app constant text := '(?:instagram|insta|snapchat|telegram|whats ?app|linkedin)';
begin
  -- E-mail addresses and UPI ids, then links that say they are links.
  v_found := coalesce(
    (regexp_match(v_text, '[a-z0-9._%+-]+@[a-z0-9.-]+', 'i'))[1],
    (regexp_match(v_text, '(?:https?://|www\.)\S*', 'i'))[1]);
  if v_found is not null then
    return left(v_found, 60);
  end if;

  -- Web addresses without either. A full stop with no space after it is not one:
  -- "gate.In case" and "time.Me and my team" start a new sentence, so an ending
  -- other than .com counts only when it is written all in one case. "B.Com" is a
  -- degree; t.me, x.com and g.co are the one-letter names that are addresses.
  for v_match in
    select regexp_matches(v_text,
      '(\m(?:[a-z0-9-]+\.)*(?:[a-z0-9-]{2,}|t(?=\.me)|x(?=\.com)|g(?=\.co))'
      '\.(com|in|me|io|net|org|co|app|gg|ly)\M(?:/\S*)?)', 'gi')
  loop
    if (lower(v_match[2]) = 'com' or v_match[2] in (lower(v_match[2]), upper(v_match[2])))
       and regexp_replace(v_match[1], '\.[A-Za-z]+(/.*)?$', '') ~* '[a-z]' then
      return left(v_match[1], 60);
    end if;
  end loop;

  -- Handles. "@7pm" is a time.
  for v_match in
    select regexp_matches(v_text, '(?:^|[\s(\[])(@[a-z0-9_.]{3,})', 'gi')
  loop
    if v_match[1] ~* '[a-z_]'
       and v_match[1] !~* '^@\d{1,2}([.:]\d\d)?[ap]\.?m\.?$' then
      return left(v_match[1], 60);
    end if;
  end loop;

  v_found := coalesce(
    -- "find me on insta", "I'm on Telegram"
    (regexp_match(v_text,
      '\m(?:me|us|i''?m|am|there|handle|id)\s+(?:on|via|at)\s+(?:the\s+)?(?:'
      || v_app || '|snap)\M', 'i'))[1],
    -- "my insta", "our WhatsApp"
    (regexp_match(v_text, '\m(?:my|our)\s+(?:' || v_app || '|snap)\M', 'i'))[1],
    -- "add me on snap", "DM on Instagram"
    (regexp_match(v_text,
      '\m(?:add|dm|pm|ping|msg|message|text|follow|find|reach|contact|check out)\s+'
      '(?:(?:me|us)\s+)?(?:(?:on|via|at)\s+)?(?:' || v_app || '|snap)\M', 'i'))[1],
    -- "WhatsApp me", "Telegram id"
    (regexp_match(v_text,
      '\m' || v_app || '\s+(?:me|us|id|handle|username)\M', 'i'))[1],
    -- "insta: asharao", "IG = asha"
    (regexp_match(v_text, '\m(?:' || v_app || '|ig)\s*[:=]\s*\S+', 'i'))[1],
    -- "insta asha_runs", "ig - asha.rao"
    (regexp_match(v_text,
      '\m(?:' || v_app || '|ig)\s*(?:[-–]\s*)?(?=[a-z0-9_.]*[a-z])'
      '(?:[a-z0-9]*_[a-z0-9_.]*|[a-z0-9]{2,}\.[a-z0-9_.]*)[a-z0-9]', 'i'))[1]);
  if v_found is not null then
    return left(v_found, 60);
  end if;

  -- Phone numbers: eight or more digits, allowing spaces, dots, dashes and
  -- brackets between them. Dates, time ranges, year ranges and short price
  -- ranges are taken out first.
  v_numbers := regexp_replace(v_text,
    '\m(0?[1-9]|[12]\d|3[01])[./-](0?[1-9]|1[0-2])[./-](19|20)\d\d\M', 'x', 'g');
  v_numbers := regexp_replace(v_numbers,
    '\m(19|20)\d\d[./-](0?[1-9]|1[0-2])[./-](0?[1-9]|[12]\d|3[01])\M', 'x', 'g');
  v_numbers := regexp_replace(v_numbers,
    '\m([01]?\d|2[0-3])[.:][0-5]\d(\s*[ap]\.?m\.?)?\s*(-|–|—|to)\s*([01]?\d|2[0-3])[.:][0-5]\d(?!\d)',
    'x', 'gi');
  v_numbers := regexp_replace(v_numbers, '\m(19|20)\d\d\s*[-–—]\s*(19|20)\d\d\M', 'x', 'g');
  v_numbers := regexp_replace(v_numbers,
    '(₹|\mrs\.?|\minr)\s*\d{2,4}\s*(-|–|—|to)\s*(₹|rs\.?)?\s*\d{2,4}\M', 'x', 'gi');
  v_found := (regexp_match(v_numbers, '(?:\d[\s().-]*){8,}'))[1];
  return left(btrim(v_found, E' \t\r\n().-'), 60);
end $$;

create or replace function public.has_contact_details(p_text text) returns boolean
language sql immutable set search_path = '' as $$
  select public.contact_detail_in(p_text) is not null;
$$;

-- As before; the answer names the words.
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
  if v_contact is not null then
    raise exception using errcode = 'P0001', message = 'contains_contact_details',
      detail = format('Leave out phone numbers, handles and links. Take out "%s".', v_contact);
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

-- As before (0016); the answer names the words.
create or replace function public.profiles_content_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_contact text;
begin
  if auth.uid() is distinct from new.id then
    return new;
  end if;
  v_contact := coalesce(
    case when new.first_name is distinct from old.first_name
      then public.contact_detail_in(new.first_name) end,
    case when new.job_title is distinct from old.job_title
      then public.contact_detail_in(public.scrub_profile_text(new.job_title)) end,
    -- Working at one of these is not handing out a handle.
    case when new.company is distinct from old.company
              and coalesce(new.company, '')
                    !~* '^\s*(linkedin|instagram|snapchat|whatsapp|telegram)(\s+india)?\s*$'
      then public.contact_detail_in(public.scrub_profile_text(new.company)) end,
    case when new.education is distinct from old.education
      then public.contact_detail_in(public.scrub_profile_text(new.education)) end,
    case when new.religion is distinct from old.religion
      then public.contact_detail_in(new.religion) end,
    case when new.languages is distinct from old.languages
      then public.contact_detail_in(array_to_string(new.languages, ' ')) end);
  if v_contact is not null then
    raise exception using errcode = 'P0001', message = 'contains_contact_details',
      detail = format('Leave out phone numbers, handles and links. Take out "%s".', v_contact);
  end if;
  return new;
end $$;
