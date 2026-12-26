-- Live updates, pushed to the member they are for.
--
-- Until now the live-update server read the database's change log and asked the
-- database, for every changed row, which of the open subscriptions might see
-- it: with 500 chats open a message cost about 20 ms of database time, one
-- change after another, and chat fell seconds behind on a busy evening.
--
-- Now the database says who hears what, once, as it writes: each signed-in
-- member listens on one private channel of their own, "member:<id>", and the
-- only check is made when they join it.

-- One member's channel. Nobody else may listen on it, and the app can't write to
-- any channel: there is no insert policy.
create policy member_hears_own on realtime.messages for select to authenticated using (
  realtime.messages.extension = 'broadcast'
  and realtime.messages.topic = (select realtime.topic())
  and (select realtime.topic()) = 'member:' || (select auth.uid())::text
  and (select public.caller_is_open()));

-- Nothing to someone who could no longer read it (caller_is_open's rule).
create function public.send_live(p_user_id uuid, p_event text, p_payload jsonb) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.profiles p
             where p.id = p_user_id and p.deleted_at is null
               and p.onboarding_state not in ('banned', 'deleted')) then
    perform realtime.send(p_payload, p_event, 'member:' || p_user_id, true);
  end if;
end $$;
revoke execute on function public.send_live(uuid, text, jsonb) from public, anon, authenticated;

-- A message goes to the two people in its chat; a held one only to its sender,
-- as messages_participant_read has it. Released, it goes to the other person.
create function public.messages_live() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_other uuid;
  v_row jsonb;
begin
  if new.deleted_at is not null then
    return null;
  end if;
  select case when c.a_id = new.sender_id then c.b_id else c.a_id end into v_other
  from public.conversations c where c.id = new.conversation_id;
  -- The columns a member may select, and no other.
  v_row := jsonb_build_object('id', new.id, 'conversation_id', new.conversation_id,
    'sender_id', new.sender_id, 'body', new.body, 'created_at', new.created_at);
  if tg_op = 'INSERT' then
    perform public.send_live(new.sender_id, 'message', v_row);
  end if;
  if not new.held then
    perform public.send_live(v_other, 'message', v_row);
  end if;
  return null;
end $$;
create trigger messages_live after insert on public.messages
  for each row execute function public.messages_live();
create trigger messages_live_released after update of held on public.messages
  for each row when (old.held and not new.held) execute function public.messages_live();

-- The server keeps what it sent for a few days. A message that is erased goes
-- from there too.
create function public.messages_live_forget() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from realtime.messages r
  using (select id::text as id from gone) g
  where r.event = 'message' and r.payload ->> 'id' = g.id;
  return null;
end $$;
create trigger messages_live_forget after delete on public.messages
  referencing old table as gone
  for each statement execute function public.messages_live_forget();

-- Introductions and dates only say "read again": no row is sent. Once for each
-- person a statement touched, so the drop says it once to each.
create function public.introductions_live() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  -- The ones a member can see (intros_participant_read).
  perform public.send_live(u.id, 'introductions', '{}'::jsonb)
  from (select distinct who.id
        from changed c cross join lateral (values (c.a_id), (c.b_id)) who(id)
        where c.status in ('sent', 'mutual', 'closed', 'expired')) u;
  return null;
end $$;
create trigger introductions_live_new after insert on public.introductions
  referencing new table as changed
  for each statement execute function public.introductions_live();
create trigger introductions_live_changed after update on public.introductions
  referencing new table as changed
  for each statement execute function public.introductions_live();

create function public.dates_live() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform public.send_live(u.id, 'dates', '{}'::jsonb)
  from (select distinct who.id
        from changed c
        join public.introductions i on i.id = c.intro_id
        cross join lateral (values (i.a_id), (i.b_id)) who(id)) u;
  return null;
end $$;
create trigger dates_live_new after insert on public.dates
  referencing new table as changed
  for each statement execute function public.dates_live();
create trigger dates_live_changed after update on public.dates
  referencing new table as changed
  for each statement execute function public.dates_live();

-- Nothing is read from the change log for members any more.
alter publication supabase_realtime drop table public.messages, public.introductions, public.dates;
