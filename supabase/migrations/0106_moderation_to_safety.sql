-- A reviewer could only approve or refuse a queued item: nothing told the
-- safety team about a held message that asked for money, or a worrying photo.
-- And an edited prompt answer was shown with neither its question nor what it
-- had said before.

create table public.moderation_escalations (
  queue_id uuid primary key references public.moderation_queue(id) on delete cascade,
  report_id uuid not null references public.reports(id) on delete cascade,
  staff_id uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
alter table public.moderation_escalations enable row level security;  -- functions only

-- A photo or an answer the safety team has been asked about waits for them.
create function public.moderation_wait_for_safety() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.moderation_escalations e
             join public.reports r on r.id = e.report_id
             where e.queue_id = new.id and r.status in ('open', 'in_review')) then
    raise exception using errcode = 'P0001', message = 'with_safety',
      detail = 'The safety team is looking at this. Approve after they have finished.';
  end if;
  return new;
end $$;
create trigger moderation_wait_for_safety
  before update of status on public.moderation_queue
  for each row when (old.status = 'pending' and new.status = 'approved')
  execute function public.moderation_wait_for_safety();

create function public.admin_moderate_to_safety(queue_id uuid, category text, note text)
returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  v_category text := admin_moderate_to_safety.category;
  v_note text := nullif(btrim(coalesce(admin_moderate_to_safety.note, '')), '');
  v_item public.moderation_queue;
  v_priority public.report_priority;
  v_context text := 'profile';
  v_context_id uuid;
  v_details text;
  v_report uuid;
begin
  if v_category is null or v_category not in ('fake', 'underage', 'harassment', 'scam',
       'safety', 'inappropriate', 'other') then
    raise exception using errcode = 'P0001', message = 'invalid_category',
      detail = 'Choose what worries you.';
  elsif v_note is null or char_length(v_note) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 500 characters.';
  end if;
  select * into v_item from public.moderation_queue m
  where m.id = admin_moderate_to_safety.queue_id for update;
  if v_item.id is null or v_item.status <> 'pending'
     or v_item.item_type not in ('message', 'note', 'photo', 'prompt', 'profile') then
    raise exception using errcode = 'P0001', message = 'not_pending',
      detail = 'Someone else has already decided this.';
  elsif v_item.user_id = v_staff then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Someone else has to report you.';
  elsif exists (select 1 from public.moderation_escalations e
                join public.reports r on r.id = e.report_id
                where e.queue_id = v_item.id and r.status in ('open', 'in_review')) then
    raise exception using errcode = 'P0001', message = 'already_sent',
      detail = 'The safety team already has this one.';
  end if;

  v_context_id := v_item.user_id;
  v_details := v_note;
  if v_item.item_type = 'message' then
    -- The chat, the held message included, is copied with the report.
    select 'chat', x.conversation_id into v_context, v_context_id
    from public.messages x where x.id = v_item.item_id;
  elsif v_item.item_type = 'note' then
    select 'intro', r.intro_id, v_note || E'\nThe note: ' || coalesce(r.note, '')
    into v_context, v_context_id, v_details
    from public.intro_responses r where r.id = v_item.item_id;
  end if;
  v_details := left(v_details, 1000);
  v_priority := case when v_category = 'underage' then 'p0'
                     when v_category in ('safety', 'harassment', 'scam', 'fake') then 'p1'
                     else 'p2' end::public.report_priority;

  -- One report per thing: a second look adds to the first, unless it is graver.
  select r.id into v_report from public.reports r
  where r.reported_id = v_item.user_id and r.reporter_id is null
    and r.context_type = v_context and r.context_id is not distinct from v_context_id
    and r.status in ('open', 'in_review') and r.priority <= v_priority
  order by r.priority, r.created_at limit 1;
  if v_report is null then
    v_report := public.file_report(null, v_item.user_id, v_context, v_context_id,
      v_category, v_details, v_priority);
  else
    insert into public.report_notes (report_id, staff_id, text)
    values (v_report, v_staff, v_details);
  end if;

  insert into public.moderation_escalations as e (queue_id, report_id, staff_id)
  values (v_item.id, v_report, v_staff)
  on conflict (queue_id) do update set report_id = excluded.report_id,
    staff_id = excluded.staff_id, created_at = now();
  -- Words between two people are stopped now. A photo or an answer is not shown
  -- while it waits, and refusing it would tell the member.
  if v_item.item_type in ('message', 'note') then
    perform public.admin_moderate(v_item.id, 'reject', v_note);
  end if;
  perform public.audit('staff', 'moderation_sent_to_safety', v_item.item_type,
    v_item.item_id::text,
    jsonb_build_object('queue_id', v_item.id, 'report_id', v_report, 'category', v_category));
  return jsonb_build_object('report_id', v_report);
end $$;
grant execute on function public.admin_moderate_to_safety(uuid, text, text) to authenticated;

-- What a prompt answer said when it was last approved.
create table public.prompt_previous (
  profile_prompt_id uuid primary key references public.profile_prompts(id) on delete cascade,
  prompt_id text not null references public.prompts(id),
  answer text not null
);
alter table public.prompt_previous enable row level security;  -- functions only

create function public.profile_prompts_keep_previous() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.moderation = 'approved' then
    delete from public.prompt_previous v where v.profile_prompt_id = new.id;
  elsif old.moderation = 'approved'
        and (old.prompt_id, old.answer) is distinct from (new.prompt_id, new.answer) then
    insert into public.prompt_previous (profile_prompt_id, prompt_id, answer)
    values (new.id, old.prompt_id, old.answer)
    on conflict (profile_prompt_id) do update
      set prompt_id = excluded.prompt_id, answer = excluded.answer;
  end if;
  return null;
end $$;
create trigger profile_prompts_keep_previous
  after update on public.profile_prompts
  for each row execute function public.profile_prompts_keep_previous();

-- By queue id, beside `admin_moderation_queue`: the question an answer is to,
-- what it said before, and whether safety has been asked.
create function public.admin_moderation_extras() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  return coalesce((
    select jsonb_object_agg(m.id, jsonb_build_object(
      'question', q.question,
      'previous', case when v.profile_prompt_id is not null then
        jsonb_build_object('question', was.question, 'answer', v.answer) end,
      'safety', case when e.queue_id is null then null
                     when r.status in ('open', 'in_review') then 'open' else 'closed' end))
    from public.moderation_queue m
    left join public.profile_prompts pp on m.item_type = 'prompt' and pp.id = m.item_id
    left join public.prompts q on q.id = pp.prompt_id
    left join public.prompt_previous v on v.profile_prompt_id = pp.id
    left join public.prompts was on was.id = v.prompt_id
    left join public.moderation_escalations e on e.queue_id = m.id
    left join public.reports r on r.id = e.report_id
    where m.status = 'pending'), '{}'::jsonb);
end $$;
grant execute on function public.admin_moderation_extras() to authenticated;
