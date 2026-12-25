-- Someone let in by hand within a minute of joining was sent nothing, on the
-- guess that they were still looking. They had been shown a place in the line,
-- and whoever closed the app on it was never told. Letting someone in by hand
-- now always sends the word.
create or replace function public.admin_admit_one(waitlist_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_row public.waitlist;
  v_user uuid;
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  update public.waitlist w set admitted_at = now()
  where w.id = admin_admit_one.waitlist_id and w.admitted_at is null
  returning * into v_row;
  if v_row.id is null then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'They are no longer waiting.';
  end if;
  -- Not when they joined: that is for someone let in as they join, who reads it
  -- in the answer.
  perform public.notify_admitted(v_row.phone_e164, '-infinity');
  perform public.audit('staff', 'waitlist_admitted_by_hand', 'waitlist', v_row.id::text,
    jsonb_build_object('city_code', v_row.city_code));

  select d.user_id into v_user from public.private_details d
  where d.phone_e164 = v_row.phone_e164;
  return jsonb_build_object('user_id', v_user, 'told', case
    when v_user is null then 'nothing'
    when exists (select 1 from public.devices x where x.user_id = v_user) then 'push'
    when exists (select 1 from public.notification_templates t
                 where t.kind = 'waitlist_admitted' and t.channel = 'sms'
                   and coalesce(t.dlt_template_id, '') <> '') then 'sms'
    else 'nothing'
  end);
end $$;
