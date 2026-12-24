-- Someone found to be under age after the identity check could not be closed as
-- such: a ban keeps what they gave and records them as banned, not under age.
-- Safety staff can now do what the identity call does, and the person is told.

insert into public.notification_templates (kind, channel, title, body, category, critical)
values ('account_closed_age', 'sms', 'Mila',
  'Mila: your account is closed as you are under our age limit. Your details are being '
  || 'erased. A pass for a date to come is refunded.', 'general', true);

-- A text to someone whose account is being erased has no profile to take the
-- number from, so it carries it. It is taken out once the text is sent or given up.
alter table public.notifications drop constraint notifications_recipient_check;
alter table public.notifications add constraint notifications_recipient_check
  check (user_id is not null
    or (channel = 'email' and payload ? 'to_email')
    or (channel = 'sms' and (payload ? 'to_phone' or sent_at is not null)));

create function public.notifications_forget_number() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.payload := new.payload - 'to_phone';
  return new;
end $$;
create trigger notifications_forget_number before update of sent_at on public.notifications
  for each row when (new.sent_at is not null and new.payload ? 'to_phone')
  execute function public.notifications_forget_number();

-- As before (0080), also sending a text that carries its own number.
create or replace function public.claim_push(p_limit int default 200) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_claimed jsonb;
begin
  -- News that is days old is not worth a buzz; it stays in the list.
  update public.notifications n set sent_at = now(), error = 'stale'
  where n.channel in ('push', 'sms') and n.sent_at is null
    and n.scheduled_for < now() - case when n.critical then interval '72 hours'
                                       else interval '24 hours' end;

  -- Nor is a text about something already dealt with. It frees its place, so
  -- the next one of its kind is sent.
  update public.notifications n set sent_at = now(), error = 'moot', dedupe_key = null
  where n.channel = 'sms' and n.sent_at is null and n.scheduled_for <= now()
    and (n.next_attempt_at is null or n.next_attempt_at <= now())
    and (n.claimed_at is null or n.claimed_at < now() - interval '3 minutes')
    and public.text_is_moot(n.kind, n.user_id, n.payload);

  with due as (
    select n.id from public.notifications n
    where n.channel in ('push', 'sms') and n.sent_at is null and n.scheduled_for <= now()
      and (n.next_attempt_at is null or n.next_attempt_at <= now())
      and (n.claimed_at is null or n.claimed_at < now() - interval '3 minutes')
    order by n.critical desc, n.scheduled_for
    limit least(greatest(coalesce(p_limit, 200), 1), 500)
    for update skip locked
  ), claimed as (
    update public.notifications n set claimed_at = now(), attempts = n.attempts + 1
    from due where n.id = due.id
    returning n.*
  )
  select jsonb_agg(jsonb_build_object(
    'id', c.id, 'user_id', c.user_id, 'kind', c.kind, 'channel', c.channel,
    'title', c.title, 'body', c.body, 'route', c.route, 'critical', c.critical,
    -- Messages about one chat or one check-in replace each other on the phone.
    'collapse', case
      when c.kind = 'new_message' then 'chat:' || (c.payload ->> 'conversation_id')
      when c.kind in ('checkin_due', 'checkin_followup')
        then 'checkin:' || (c.payload ->> 'date_id')
    end,
    'devices', coalesce((
      select jsonb_agg(jsonb_build_object('token', d.fcm_token, 'platform', d.platform))
      from public.devices d where d.user_id = c.user_id), '[]'::jsonb),
    'sms', case when c.critical or c.channel = 'sms' then jsonb_build_object(
      -- A test number can't receive one, so production doesn't try.
      'phone', coalesce(
        (select pd.phone_e164 from public.private_details pd
         join public.profiles p on p.id = pd.user_id
         where pd.user_id = c.user_id and not (p.is_test and public.is_production())),
        case when c.user_id is null then c.payload ->> 'to_phone' end),
      'template_id', t.dlt_template_id,
      'variables', coalesce((
        select jsonb_object_agg(m[1], coalesce(c.payload ->> m[1], ''))
        from regexp_matches(t.body, '\{([a-z_]+)\}', 'g') as m), '{}'::jsonb)) end)
    order by c.critical desc, c.scheduled_for, c.id)
  into v_claimed
  from claimed c
  left join public.notification_templates t on t.kind = c.kind and t.channel = 'sms';

  return coalesce(v_claimed, '[]'::jsonb);
end $$;

-- What the identity call does for an under-age answer, for an account that has
-- already passed: the dates go, the number is refused for 90 days and the
-- account is erased (member-access), and the person is texted.
create function public.admin_close_underage(
  user_id uuid, reason text, dob date default null, report_id uuid default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_uid uuid := admin_close_underage.user_id;
  v_reason text := nullif(btrim(coalesce(admin_close_underage.reason, ''), E' \t\r\n'), '');
  v_dob date := admin_close_underage.dob;
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_report public.reports;
  v_profile public.profiles;
  v_phone text;
  v_dates uuid[];
  v_date uuid;
begin
  if v_uid = v_staff or public.is_staff_account(v_uid) then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'This is a staff account. Remove the staff role first.';
  elsif v_reason is null or char_length(v_reason) not between 5 and 500 then
    raise exception using errcode = 'P0001', message = 'reason_required',
      detail = 'Say how you know, in 5 to 500 characters.';
  elsif public.holds_id_number(v_reason) then
    raise exception using errcode = 'P0001', message = 'id_number',
      detail = 'Leave ID numbers out of the reason.';
  elsif v_dob is not null and (v_dob > v_today or v_dob < date '1900-01-01') then
    raise exception using errcode = 'P0001', message = 'dob_required',
      detail = 'Enter the date of birth on the ID.';
  -- A date of birth that shows them old enough stops a slip.
  elsif v_dob <= (v_today - make_interval(years =>
          (public.cfg('min_join_age') #>> '{}')::int))::date then
    raise exception using errcode = 'P0001', message = 'not_underage',
      detail = 'That date of birth makes them old enough.';
  end if;

  -- The report before the profile, the order report decisions lock in.
  if admin_close_underage.report_id is not null then
    select * into v_report from public.reports r
    where r.id = admin_close_underage.report_id for update;
    if v_report.id is null or v_report.reported_id is distinct from v_uid then
      raise exception using errcode = 'P0001', message = 'not_found',
        detail = 'No such report about this member.';
    elsif v_report.status in ('actioned', 'dismissed') then
      raise exception using errcode = 'P0001', message = 'already_closed',
        detail = 'Someone has already closed this report.';
    end if;
  end if;

  select * into v_profile from public.profiles p where p.id = v_uid for update;
  if v_profile.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such member.';
  elsif v_profile.onboarding_state = 'banned' then
    -- A ban refuses the number for good; this would shorten that to 90 days.
    raise exception using errcode = 'P0001', message = 'banned',
      detail = 'This account is banned, which already keeps them out.';
  elsif v_profile.erasing_at is not null then
    raise exception using errcode = 'P0001', message = 'already_ordered',
      detail = 'This account is already being erased.';
  elsif not exists (select 1 from public.verifications v
                    where v.user_id = v_uid and v.status = 'passed') then
    raise exception using errcode = 'P0001', message = 'not_verified',
      detail = 'They haven''t passed an identity check. Record their age on that call.';
  end if;

  select array_agg(d.id) into v_dates
  from public.introductions i
  join public.dates d on d.intro_id = i.id
    and d.status in ('pending_slot', 'pending_payment', 'booked')
  left join public.venue_slots s on s.id = d.slot_id
  where v_uid in (i.a_id, i.b_id) and (s.starts_at is null or s.starts_at > now());
  perform public.close_member(v_uid, 'delete');
  -- Their own pass goes back too, however late: it should never have been sold.
  foreach v_date in array coalesce(v_dates, '{}') loop
    perform public.start_refunds(v_date, null, 'safety');
  end loop;

  select d.phone_e164 into v_phone
  from public.private_details d join public.profiles p on p.id = d.user_id
  where d.user_id = v_uid and not (p.is_test and public.is_production());
  if v_phone is not null then
    insert into public.notifications (user_id, kind, channel, payload, scheduled_for, title,
      body, route, critical, dedupe_key)
    select null, t.kind, 'sms', jsonb_build_object('to_phone', v_phone), now(), t.title,
      t.body, '/you/updates', true, 'account_closed_age:' || v_uid
    from public.notification_templates t
    where t.kind = 'account_closed_age' and t.channel = 'sms'
    on conflict (dedupe_key) do nothing;
  end if;

  -- Closed now, and too late to take back.
  update public.profiles p set onboarding_state = 'deleted',
    deleted_at = coalesce(p.deleted_at, now()), deleted_from_state = null,
    erase_after = null, erasing_at = now()
  where p.id = v_uid;
  delete from auth.sessions s where s.user_id = v_uid;

  if v_report.id is not null then
    update public.reports r set status = 'actioned', resolution = 'underage: ' || v_reason,
      resolved_at = now(), resolved_by = v_staff,
      assigned_to = coalesce(r.assigned_to, v_staff)
    where r.id = v_report.id;
    perform public.tell_reporter(v_report,
      'We''ve taken action on your report. Thank you for telling us.');
    perform public.resolve_alert('report:' || v_report.id);
    perform public.resolve_alert('report_dates:' || v_report.id);
    perform public.audit('staff', 'report_underage', 'report', v_report.id::text,
      jsonb_build_object('note', v_reason));
  end if;

  perform public.queue_access_change(v_uid, 'erase_underage');
  -- How staff knew, not the date of birth: the log outlives the account.
  perform public.audit('staff', 'closed_as_underage', 'profile', v_uid::text,
    jsonb_build_object('reason', v_reason, 'report_id', v_report.id,
      'dates_cancelled', coalesce(cardinality(v_dates), 0)));
  return jsonb_build_object('dates_cancelled', coalesce(cardinality(v_dates), 0));
end $$;
grant execute on function public.admin_close_underage(uuid, text, date, uuid) to authenticated;
