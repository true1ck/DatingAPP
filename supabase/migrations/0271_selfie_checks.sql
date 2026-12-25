-- A new selfie, asked of a verified member (plan section 12): every 12 months,
-- once more than half their photos are new, after "didn't match their profile",
-- and whenever staff ask. Staff compare it with the photos.
--
-- Until then everything already under way goes on: chats, booked dates, answers
-- to introductions already sent. New introductions stop once the time given is
-- up, or at once when staff ask.

create table public.selfie_checks (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  reason text not null check (reason in ('yearly', 'photos', 'did_not_match', 'staff')),
  asked_at timestamptz not null default now(),
  due_by timestamptz not null,
  asked_by uuid references auth.users(id) on delete set null,
  staff_note text,
  -- Sent, and waiting for a person. Cleared when another is asked for.
  selfie_at timestamptz,
  -- When the file in the bucket was last written, for its 30 days.
  uploaded_at timestamptz,
  selfie_deleted_at timestamptz,
  -- Why the last one could not be used; the member reads it.
  refused_note text,
  refusals int not null default 0,
  done_at timestamptz,
  passed boolean,
  decided_by uuid references auth.users(id) on delete set null
);
create unique index selfie_checks_open on public.selfie_checks (user_id) where done_at is null;
create index selfie_checks_member on public.selfie_checks (user_id);
alter table public.selfie_checks enable row level security;  -- functions only

-- The photos a person has compared with the member: at approval, and at each
-- selfie check since. No row means there is nothing to measure a change against.
create table public.checked_photos (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  photo_ids uuid[] not null,
  checked_at timestamptz not null default now()
);
alter table public.checked_photos enable row level security;  -- functions only

insert into public.checked_photos (user_id, photo_ids)
select p.id, coalesce((select array_agg(ph.id) from public.photos ph
                       where ph.user_id = p.id and ph.moderation <> 'rejected'), '{}')
from public.profiles p
where p.is_reviewed and p.onboarding_state in ('approved', 'active', 'paused');

insert into public.notification_templates (kind, channel, title, body, route, category) values
  ('new_selfie', 'push', 'Please take a new selfie', '{text}', '/you/selfie', 'general'),
  ('new_selfie_ok', 'push', 'Your selfie is checked', 'Thanks. There is nothing else to do.',
   '/intros', 'general');

---------------------------------------------------------------------------
-- Asking
---------------------------------------------------------------------------
-- Held out of new introductions, whichever way they are made.
create function public.selfie_check_holds(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.selfie_checks c
    where c.user_id = p_user_id and c.done_at is null
      and (c.reason = 'staff' or (c.selfie_at is null and c.due_by <= now())));
$$;
grant execute on function public.selfie_check_holds(uuid) to service_role;

-- Opens a check, or sharpens the one already open. Null for anyone who is not a
-- verified member. The member is not told who said what about them.
create function public.ask_new_selfie(
  p_user_id uuid, p_reason text, p_by uuid default null, p_note text default null
) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_state public.onboarding_state;
  v_due timestamptz := now() + make_interval(days => case p_reason
    when 'staff' then 0 when 'did_not_match' then 3 else 7 end);
  v_day text;
  v_open public.selfie_checks;
  v_id uuid;
  v_tell boolean := false;
begin
  select p.onboarding_state into v_state from public.profiles p
  where p.id = p_user_id and p.deleted_at is null for update;
  if v_state is null or v_state not in ('approved', 'active', 'paused') then
    return null;
  end if;
  select * into v_open from public.selfie_checks c
  where c.user_id = p_user_id and c.done_at is null for update;
  if v_open.id is null then
    insert into public.selfie_checks (user_id, reason, due_by, asked_by, staff_note)
    values (p_user_id, p_reason, v_due, p_by, p_note)
    returning id into v_id;
    v_tell := true;
  else
    v_id := v_open.id;
    v_tell := (p_reason = 'staff' and v_open.reason <> 'staff')
      or (p_reason = 'did_not_match' and v_open.reason in ('yearly', 'photos'));
    update public.selfie_checks c set
      reason = case when v_tell then p_reason else c.reason end,
      due_by = case when v_tell then least(c.due_by, v_due) else c.due_by end,
      asked_by = coalesce(p_by, c.asked_by),
      staff_note = coalesce(p_note, c.staff_note)
    where c.id = v_id;
    v_due := least(v_open.due_by, v_due);
    -- Nothing to ask of someone whose selfie is already waiting.
    v_tell := v_tell and v_open.selfie_at is null;
  end if;

  if v_tell then
    v_day := to_char(v_due at time zone 'Asia/Kolkata', 'FMDay FMDD FMMonth');
    perform public.enqueue_notification(p_user_id, 'new_selfie', jsonb_build_object(
      'text', case p_reason
        when 'yearly' then format('It has been a year since we checked your photos are you. '
          || 'Take a new selfie by %s to keep getting introductions.', v_day)
        when 'photos' then format('Most of your photos are new. Take a new selfie by %s so we '
          || 'can check they are you.', v_day)
        when 'staff' then 'Please take a new selfie so we can check your photos are you. '
          || 'New introductions wait until we have.'
        else format('Please take a new selfie by %s so we can check your photos are you.',
          v_day)
      end,
      'dedupe', v_id::text || ':' || p_reason), 'push');
  end if;
  return v_id;
end $$;

-- After "didn't match their profile", from anyone who says they met them.
create function public.selfie_after_no_match() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_other uuid := public.other_of_date(new.date_id, new.user_id);
  v_start timestamptz;
begin
  select s.starts_at into v_start from public.dates d
  join public.venue_slots s on s.id = d.slot_id where d.id = new.date_id;
  -- An answer about a date from before the last check says nothing new.
  if v_other is not null and not exists (
      select 1 from public.selfie_checks c
      where c.user_id = v_other and c.passed and c.done_at > coalesce(v_start, now())) then
    perform public.ask_new_selfie(v_other, 'did_not_match');
  end if;
  return null;
end $$;
create trigger feedback_no_match after insert or update of matched_profile on public.feedback
  for each row when (new.matched_profile = 'no')
  execute function public.selfie_after_no_match();

-- Once more than half of the photos shown are ones nobody has compared.
create function public.check_photo_change(p_user_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_seen uuid[];
  v_total int;
  v_new int;
begin
  select c.photo_ids into v_seen from public.checked_photos c where c.user_id = p_user_id;
  if v_seen is null then
    return;
  end if;
  select count(*), count(*) filter (where ph.id <> all (v_seen)) into v_total, v_new
  from public.photos ph where ph.user_id = p_user_id and ph.moderation <> 'rejected';
  if v_new * 2 > v_total then
    perform public.ask_new_selfie(p_user_id, 'photos');
  end if;
end $$;

create function public.photos_watch_change() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform public.check_photo_change(case when tg_op = 'DELETE' then old.user_id
                                         else new.user_id end);
  return null;
end $$;
create trigger photos_change_watch after insert or delete on public.photos
  for each row execute function public.photos_watch_change();

create function public.mark_photos_checked(p_user_id uuid) returns void
language sql security definer set search_path = '' as $$
  insert into public.checked_photos (user_id, photo_ids)
  select p_user_id, coalesce(array_agg(ph.id), '{}') from public.photos ph
  where ph.user_id = p_user_id and ph.moderation <> 'rejected'
  on conflict (user_id) do update set photo_ids = excluded.photo_ids, checked_at = now();
$$;

-- The first approval is the first comparison. A later one, after changes were
-- asked for, is not: the selfie of the identity check is long gone by then.
create function public.photos_checked_at_approval() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if old.is_reviewed then
    perform public.check_photo_change(new.id);
  else
    perform public.mark_photos_checked(new.id);
  end if;
  return null;
end $$;
create trigger profiles_photos_checked after update of onboarding_state on public.profiles
  for each row when (old.onboarding_state = 'profile_submitted'
    and new.onboarding_state in ('approved', 'active', 'paused'))
  execute function public.photos_checked_at_approval();

-- Every 12 months, a few hundred a day so that staff can keep up.
create function public.ask_yearly_selfies(p_now timestamptz default now()) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid;
  v_asked int := 0;
begin
  for v_uid in
    select p.id from public.profiles p
    where p.onboarding_state in ('approved', 'active', 'paused') and p.deleted_at is null
      and not exists (select 1 from public.selfie_checks c
                      where c.user_id = p.id and c.done_at is null)
      and coalesce(greatest(
            (select max(v.completed_at) from public.verifications v
             where v.user_id = p.id and v.status = 'passed'),
            (select max(c.done_at) from public.selfie_checks c
             where c.user_id = p.id and c.passed)),
          p.created_at) < p_now - interval '12 months'
    order by p.created_at, p.id
    limit 200
  loop
    perform public.ask_new_selfie(v_uid, 'yearly');
    v_asked := v_asked + 1;
  end loop;
  return v_asked;
end $$;

select cron.schedule('yearly-selfies', '23 4 * * *', 'select public.ask_yearly_selfies()');

---------------------------------------------------------------------------
-- What being held means
---------------------------------------------------------------------------
-- As before (0022), and not while a new selfie is overdue or staff have asked.
create or replace function public.member_is_safe(p_user_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.profiles p
    where p.id = p_user_id
      and p.onboarding_state in ('approved', 'active')
      and p.paused_at is null
      and p.suspended_at is null
      and not public.selfie_check_holds(p.id)
      and not exists (
        select 1 from public.reports r
        where r.reported_id = p.id and r.status in ('open', 'in_review')
          and r.priority in ('p0', 'p1') and r.holds)
      and (select count(distinct coalesce(r.reporter_id, r.id)) from public.reports r
           where r.reported_id = p.id and r.status in ('open', 'in_review') and r.holds) < 2
      and not exists (
        select 1 from public.moderation_queue m
        where m.item_type = 'profile' and m.user_id = p.id and m.status = 'pending'
          and m.reason = 'did_not_match_photos'));
$$;

-- As before (0025), saying what to do when it is a selfie that is missing.
create or replace function public.require_attendee(p_user_id uuid, p_event_id uuid)
returns public.events
language plpgsql stable security definer set search_path = '' as $$
declare v_event public.events;
begin
  select e.* into v_event
  from public.events e
  join public.event_rsvps r on r.event_id = e.id
  where e.id = p_event_id and r.user_id = p_user_id and r.status = 'going'
    and r.checked_in_at is not null;
  if v_event.id is null then
    raise exception using errcode = 'P0001', message = 'not_attended',
      detail = 'Picks are for people who checked in at the event.';
  end if;
  if not public.picks_open(v_event) then
    raise exception using errcode = 'P0001', message = 'picks_closed',
      detail = case when now() < v_event.ends_at then 'Picks open when the event ends.'
                    else 'Picks for this event have closed.' end;
  end if;
  if not public.member_is_safe(p_user_id) then
    if not public.member_can_meet(p_user_id) then
      raise exception using errcode = 'P0001', message = 'suspended',
        detail = 'Your account is on hold.';
    end if;
    raise exception using errcode = 'P0001', message = 'not_eligible',
      detail = case when public.selfie_check_holds(p_user_id)
        then 'Take a new selfie first. You can find it on the Intros tab.'
        else 'Turn your profile back on to pick people.' end;
  end if;
  return v_event;
end $$;

---------------------------------------------------------------------------
-- Taking the selfie in (verification-selfie, service role)
---------------------------------------------------------------------------
-- As before (0252). A selfie check is sent the same way, under its own id.
create or replace function public.verification_for_selfie(p_user_id uuid, p_ref text)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_row public.verifications;
  v_check public.selfie_checks;
begin
  select * into v_row from public.verifications v
  where v.provider_ref = p_ref and v.user_id = p_user_id;
  if v_row.id is null then
    select * into v_check from public.selfie_checks c
    where c.id::text = p_ref and c.user_id = p_user_id;
  end if;
  if (v_row.id is null and v_check.id is null) or v_row.provider = 'sandbox' then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'Start the check again.';
  elsif (v_row.id is not null and (v_row.status <> 'pending' or v_row.step <> 'selfie'))
        or (v_row.id is null and (v_check.done_at is not null or v_check.selfie_at is not null)) then
    raise exception using errcode = 'P0001', message = 'already_done',
      detail = 'We already have your picture.';
  elsif not public.has_core_consent(p_user_id) then
    -- A check started before the notice changed sends no picture to be read.
    raise exception using errcode = 'P0001', message = 'consent_required',
      detail = 'Please read and accept the privacy notice first.';
  end if;
  return jsonb_build_object(
    'verification_id', coalesce(v_row.id, v_check.id),
    'provider', coalesce(v_row.provider, 'check'),
    'first_name', (select nullif(btrim(p.first_name), '') from public.profiles p
                   where p.id = p_user_id));
end $$;

create function public.selfie_check_sent(p_check_id uuid) returns void
language sql security definer set search_path = '' as $$
  update public.selfie_checks c set
    selfie_at = now(), uploaded_at = now(), selfie_deleted_at = null, refused_note = null
  where c.id = p_check_id and c.done_at is null;
$$;
grant execute on function public.selfie_check_sent(uuid) to service_role;

-- As before (0023), with the selfies of later checks.
create or replace function public.selfies_due_for_deletion(p_limit int default 100)
returns table (verification_id uuid, user_id uuid)
language sql stable security definer set search_path = '' as $$
  select s.id, s.user_id from (
    select v.id, v.user_id, coalesce(v.completed_at, v.created_at) as at
    from public.verifications v where v.selfie_deleted_at is null
    union all
    select c.id, c.user_id, coalesce(c.done_at, c.uploaded_at)
    from public.selfie_checks c
    where c.selfie_deleted_at is null and c.uploaded_at is not null
  ) s
  where s.at < now() - interval '30 days'
  order by s.at limit p_limit;
$$;

create or replace function public.mark_selfies_deleted(p_ids uuid[]) returns void
language sql security definer set search_path = '' as $$
  update public.verifications set selfie_deleted_at = now() where id = any (p_ids);
  update public.selfie_checks set selfie_deleted_at = now() where id = any (p_ids);
$$;

---------------------------------------------------------------------------
-- Staff
---------------------------------------------------------------------------
create function public.admin_ask_new_selfie(user_id uuid, note text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_uid uuid := admin_ask_new_selfie.user_id;
  v_note text := nullif(btrim(coalesce(admin_ask_new_selfie.note, '')), '');
  v_id uuid;
begin
  if v_uid = v_staff then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Someone else has to check you.';
  elsif v_note is null or char_length(v_note) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 500 characters.';
  end if;
  v_id := public.ask_new_selfie(v_uid, 'staff', v_staff, v_note);
  if v_id is null then
    raise exception using errcode = 'P0001', message = 'not_verified',
      detail = 'Only an approved member can be asked for a new selfie.';
  end if;
  perform public.audit('staff', 'selfie_asked', 'profile', v_uid::text,
    jsonb_build_object('note', v_note));
  return jsonb_build_object('check_id', v_id);
end $$;
grant execute on function public.admin_ask_new_selfie(uuid, text) to authenticated;

-- The selfies waiting, longest first, and how many are still to be sent.
create function public.admin_selfie_checks() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
begin
  return jsonb_build_object(
    'waiting', coalesce((
      select jsonb_agg(jsonb_build_object('check_id', c.id, 'user_id', c.user_id,
               'first_name', nullif(btrim(p.first_name), ''), 'reason', c.reason,
               'selfie_at', c.selfie_at) order by c.selfie_at, c.id)
      from public.selfie_checks c
      join public.profiles p on p.id = c.user_id
        and p.onboarding_state not in ('banned', 'deleted')
      where c.done_at is null and c.selfie_at is not null and c.user_id <> v_staff),
      '[]'::jsonb),
    'not_sent', (
      select count(*) from public.selfie_checks c
      where c.done_at is null and c.selfie_at is null));
end $$;
grant execute on function public.admin_selfie_checks() to authenticated;

create function public.admin_selfie_check(check_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_check public.selfie_checks;
  v_p public.profiles;
begin
  select * into v_check from public.selfie_checks c
  where c.id = admin_selfie_check.check_id;
  if v_check.id is null or v_check.done_at is not null or v_check.selfie_at is null
     or v_check.user_id = v_staff then
    raise exception using errcode = 'P0001', message = 'not_pending',
      detail = 'This selfie isn''t waiting for a check.';
  end if;
  select * into v_p from public.profiles p where p.id = v_check.user_id;
  perform public.audit('staff', 'selfie_check_read', 'profile', v_p.id::text);
  return jsonb_build_object(
    'check_id', v_check.id, 'user_id', v_p.id,
    'first_name', nullif(btrim(v_p.first_name), ''),
    'phone_e164', (select d.phone_e164 from public.private_details d where d.user_id = v_p.id),
    'reason', v_check.reason, 'asked_at', v_check.asked_at, 'selfie_at', v_check.selfie_at,
    'note', v_check.staff_note,
    'asked_by', (select u.email from auth.users u where u.id = v_check.asked_by),
    'refusals', v_check.refusals,
    'photos', coalesce((
      select jsonb_agg(jsonb_build_object('id', ph.id, 'path', ph.storage_path,
               'position', ph.position, 'moderation', ph.moderation,
               'new', not exists (select 1 from public.checked_photos k
                                  where k.user_id = v_p.id and ph.id = any (k.photo_ids)))
             order by ph.position)
      from public.photos ph
      where ph.user_id = v_p.id and ph.moderation <> 'rejected'), '[]'::jsonb));
end $$;
grant execute on function public.admin_selfie_check(uuid) to authenticated;

-- Which file the selfie is, and a record that it was looked at.
create function public.admin_selfie_check_path(check_id uuid) returns text
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_check public.selfie_checks;
begin
  select * into v_check from public.selfie_checks c
  where c.id = admin_selfie_check_path.check_id;
  if v_check.id is null or v_check.done_at is not null or v_check.selfie_at is null
     or v_check.user_id = v_staff then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No selfie to show.';
  end if;
  perform public.audit('staff', 'selfie_viewed', 'profile', v_check.user_id::text);
  return v_check.user_id::text || '/' || v_check.id::text || '.jpg';
end $$;
grant execute on function public.admin_selfie_check_path(uuid) to authenticated;

create function public.admin_decide_selfie_check(
  check_id uuid, passed boolean, note text default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_passed boolean := admin_decide_selfie_check.passed;
  v_note text := nullif(btrim(coalesce(admin_decide_selfie_check.note, '')), '');
  v_check public.selfie_checks;
begin
  select * into v_check from public.selfie_checks c
  where c.id = admin_decide_selfie_check.check_id for update;
  if v_check.id is null or v_check.done_at is not null or v_check.selfie_at is null
     or v_passed is null then
    raise exception using errcode = 'P0001', message = 'not_pending',
      detail = 'This selfie isn''t waiting for a check.';
  elsif v_check.user_id = v_staff then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Someone else has to check you.';
  elsif not v_passed and (v_note is null or char_length(v_note) not between 5 and 200) then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say why, in 5 to 200 characters. They read it.';
  end if;

  if v_passed then
    update public.selfie_checks c set done_at = now(), passed = true, decided_by = v_staff
    where c.id = v_check.id;
    perform public.mark_photos_checked(v_check.user_id);
    perform public.enqueue_notification(v_check.user_id, 'new_selfie_ok',
      jsonb_build_object('dedupe', v_check.id), 'push');
  else
    update public.selfie_checks c set selfie_at = null, refused_note = v_note,
      refusals = c.refusals + 1,
      -- Time to take another, however long the last one waited for us.
      due_by = greatest(c.due_by, now() + interval '2 days')
    where c.id = v_check.id;
    perform public.enqueue_notification(v_check.user_id, 'new_selfie', jsonb_build_object(
      'text', 'We couldn''t use your selfie: ' || v_note || ' Please take another.',
      'dedupe', v_check.id::text || ':again:' || v_check.refusals), 'push');
  end if;
  perform public.audit('staff', case when v_passed then 'selfie_accepted' else 'selfie_refused' end,
    'profile', v_check.user_id::text,
    jsonb_build_object('check_id', v_check.id, 'note', v_note));
  return jsonb_build_object('passed', v_passed);
end $$;
grant execute on function public.admin_decide_selfie_check(uuid, boolean, text) to authenticated;

-- A selfie that has waited a day is on staff, as a late identity call is.
create function public.selfie_watch(p_now timestamptz default now()) returns void
language plpgsql security definer set search_path = '' as $$
declare v_n int;
begin
  select count(*) into v_n from public.selfie_checks c
  join public.profiles p on p.id = c.user_id and not p.is_test
  where c.done_at is null and c.selfie_at < p_now - interval '24 hours';
  perform public.health_flag('calls_late:selfies', v_n > 0, 'warn',
    format('Waiting over a day: %s new %s to check.',
      v_n, case when v_n = 1 then 'selfie' else 'selfies' end));
end $$;

select cron.schedule('selfie-watch', '17 * * * *', 'select public.selfie_watch()');
