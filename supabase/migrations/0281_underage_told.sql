-- Someone refused as under age was signed out and, once their number was shut,
-- never told why: no code arrives at a blocked number. They are told twice, in
-- ways that say nothing to anyone else: the app asks with the sign-in it still
-- holds, and one text goes to the number itself. Nothing here can be asked
-- about another person's number.

-- Whose sign-in may be told why, for a day. A hash: the account is erased.
create table public.underage_refusals (
  user_hash text primary key,
  at timestamptz not null default now()
);
alter table public.underage_refusals enable row level security;  -- functions only

select cron.schedule('forget-refusals', '27 * * * *', $$
  delete from public.underage_refusals where at < now() - interval '1 day'
$$);

insert into public.notification_templates (kind, channel, title, body, category, critical)
values ('signup_refused_age', 'sms', 'Mila',
  'Mila is only for people aged {age} and over, so we have not opened an account for you. '
  || 'What you gave us is being erased.', 'general', true);

-- As before (0172), also telling them.
create or replace function public.record_underage(p_user_id uuid, p_phone_hash text)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare v_hash text := encode(sha256(convert_to(p_user_id::text, 'utf8')), 'hex');
begin
  if p_phone_hash is not null then
    insert into public.blocked_phones (phone_hash, reason, expires_at)
    values (p_phone_hash, 'underage', now() + interval '90 days')
    on conflict (phone_hash) do update set reason = excluded.reason,
      expires_at = excluded.expires_at;
  end if;
  delete from public.waitlist w using public.private_details d
  where d.user_id = p_user_id and w.phone_e164 = d.phone_e164;
  insert into public.underage_refusals (user_hash) values (v_hash)
  on conflict (user_hash) do nothing;
  -- One text, before the number is erased with the rest. Staff who close a
  -- member already verified have sent their own.
  insert into public.notifications (user_id, kind, channel, payload, scheduled_for, title,
    body, route, critical, dedupe_key)
  select null, t.kind, 'sms', x.payload || jsonb_build_object('to_phone', d.phone_e164), now(),
    t.title, public.render_text(t.body, x.payload), '/you/updates', true,
    'signup_refused_age:' || v_hash
  from public.private_details d
  join public.profiles p on p.id = d.user_id
  join public.notification_templates t
    on t.kind = 'signup_refused_age' and t.channel = 'sms'
  cross join lateral (
    select jsonb_build_object('age', public.cfg('min_join_age') #>> '{}') as payload) x
  where d.user_id = p_user_id and not (p.is_test and public.is_production())
    and not exists (select 1 from public.notifications n
                    where n.dedupe_key = 'account_closed_age:' || p_user_id::text)
  on conflict (dedupe_key) do nothing;
  if exists (select 1 from public.profiles p where p.id = p_user_id) then
    perform public.schedule_erasure(p_user_id, now());
    -- Also for one the identity call had closed itself.
    perform public.close_member(p_user_id, 'delete');
    -- Marked as being erased: there is no taking it back.
    update public.profiles p set deleted_at = coalesce(p.deleted_at, now()),
      deleted_from_state = null, erasing_at = coalesce(p.erasing_at, now())
    where p.id = p_user_id;
    delete from auth.sessions s where s.user_id = p_user_id;
  end if;
  perform public.audit('system', 'underage_refused', 'profile', p_user_id::text, '{}'::jsonb);
  return not public.erasure_is_held(p_user_id);
end $$;

-- Why the caller's own account was refused, or null. Their access token still
-- names them for up to an hour after the account is gone, and says nothing
-- about anyone else.
create function public.my_refusal() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('reason', 'underage',
           'min_age', (public.cfg('min_join_age') #>> '{}')::int)
  where auth.uid() is not null and (
    exists (select 1 from public.underage_refusals r
            where r.user_hash = encode(sha256(convert_to(auth.uid()::text, 'utf8')), 'hex'))
    -- Refused on the staff call, before the account is taken away.
    or exists (select 1 from public.verifications v
               where v.user_id = auth.uid() and v.failure_reason = 'underage'));
$$;
revoke execute on function public.my_refusal() from public, anon;
grant execute on function public.my_refusal() to authenticated;
