-- A host is mailed when staff edit their event, or cancel it by switching the
-- host off. Cancelling one event already did.

insert into public.notification_templates (kind, channel, title, body, category) values
  ('event_edited_by_staff', 'email', 'We edited your event',
   'We changed the title or description of "{note}". Its time, place and price are as they '
   || 'were. See how it reads now: {url}', 'events');

create or replace function public.admin_event_edit(
  event_id uuid, title text, description text default null
) returns void
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_title text := btrim(coalesce(admin_event_edit.title, ''), E' \t\r\n');
  v_description text :=
    nullif(btrim(coalesce(admin_event_edit.description, ''), E' \t\r\n'), '');
  v_event public.events;
begin
  perform public.require_staff(array['owner', 'reviewer']::public.staff_role[]);
  select * into v_event from public.events e
  where e.id = admin_event_edit.event_id for update;
  if v_event.id is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such event.';
  elsif v_event.cancelled_at is not null or v_event.ends_at <= now() then
    raise exception using errcode = 'P0001', message = 'not_open',
      detail = 'This event can no longer be changed.';
  elsif v_event.pending_submitted_at is not null then
    raise exception using errcode = 'P0001', message = 'change_waiting',
      detail = 'Decide the host''s change first.';
  elsif char_length(v_title) not between 3 and 80 then
    raise exception using errcode = 'P0001', message = 'invalid_title',
      detail = 'Give it a title of 3 to 80 characters.';
  elsif char_length(v_description) > 2000 then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = 'Keep the description under 2000 characters.';
  elsif public.has_contact_details(concat_ws(' ', v_title, v_description)) then
    raise exception using errcode = 'P0001', message = 'contains_contact_details',
      detail = 'Events can''t carry contact details or links.';
  end if;
  update public.events e set title = v_title, description = v_description
  where e.id = v_event.id;
  perform public.audit('staff', 'event_edited', 'event', v_event.id::text,
    jsonb_build_object('before', jsonb_build_object('title', v_event.title,
                                                    'description', v_event.description)));
  -- By its old title, which is the one the host knows.
  if (v_title, v_description) is distinct from (v_event.title, v_event.description) then
    perform public.notify_host(v_event.id, 'event_edited_by_staff', v_event.title);
  end if;
end $$;

CREATE OR REPLACE FUNCTION public.admin_partner_save(partner jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
declare
  v_form jsonb := case when jsonb_typeof(admin_partner_save.partner) = 'object'
                       then admin_partner_save.partner else '{}'::jsonb end;
  v_old public.partners;
  v_id uuid;
  v_bad text[] := array[]::text[];
  v_field record;
  v_name text;
  v_kind text;
  v_city text;
  v_email text;
  v_bps int;
  v_months int;
  v_active text;
  v_event record;
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  if nullif(v_form ->> 'id', '') is not null then
    begin
      v_id := (v_form ->> 'id')::uuid;
    exception when others then v_id := null;
    end;
    select * into v_old from public.partners p where p.id = v_id for update;
    if v_old.id is null then
      raise exception using errcode = 'P0001', message = 'invalid_partner',
        detail = 'No such partner.', hint = '["id"]';
    end if;
  end if;

  v_field := public.event_field(v_form, 'name', v_old.name, 'text', v_bad);
  v_name := v_field.value;
  v_field := public.event_field(v_form, 'kind', v_old.kind::text, 'text', v_bad);
  v_kind := v_field.value;
  v_field := public.event_field(v_form, 'city_code', v_old.city_code, 'text', v_bad);
  v_city := v_field.value;
  v_field := public.event_field(v_form, 'contact_email', v_old.contact_email::text, 'text',
    v_bad);
  v_email := v_field.value;
  v_field := public.event_field(v_form, 'share_bps',
    coalesce(v_old.share_bps, 2500)::text, 'int', v_bad);
  v_bps := v_field.value::int; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'share_months',
    coalesce(v_old.share_months, 6)::text, 'int', v_bad);
  v_months := v_field.value::int; v_bad := v_field.bad;
  v_active := coalesce(v_form ->> 'is_active', coalesce(v_old.is_active, true)::text);

  if coalesce(char_length(v_name), 0) not between 1 and 80 then
    v_bad := v_bad || 'name'::text;
  end if;
  if v_kind is null or not (v_kind = any (enum_range(null::public.partner_kind)::text[])) then
    v_bad := v_bad || 'kind'::text;
  end if;
  if v_city is null or not exists (select 1 from public.cities c where c.code = v_city) then
    v_bad := v_bad || 'city_code'::text;
  end if;
  if v_email is null or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    v_bad := v_bad || 'contact_email'::text;
  end if;
  if v_bps is null or v_bps not between 0 and 5000 then
    v_bad := v_bad || 'share_bps'::text;
  end if;
  if v_months is null or v_months not between 0 and 36 then
    v_bad := v_bad || 'share_months'::text;
  end if;
  if v_active not in ('true', 'false') then
    v_bad := v_bad || 'is_active'::text;
  end if;
  if cardinality(v_bad) > 0 then
    raise exception using errcode = 'P0001', message = 'invalid_partner',
      detail = 'Check the marked fields.',
      hint = (select jsonb_agg(distinct f) from unnest(v_bad) as f)::text;
  end if;

  if v_old.id is null then
    insert into public.partners (name, kind, city_code, contact_email, share_bps,
      share_months, is_active)
    values (v_name, v_kind::public.partner_kind, v_city, v_email, v_bps, v_months,
      v_active::boolean)
    returning id into v_id;
  else
    update public.partners p
    set name = v_name, kind = v_kind::public.partner_kind, city_code = v_city,
        contact_email = v_email, share_bps = v_bps, share_months = v_months,
        is_active = v_active::boolean
    where p.id = v_old.id;
    v_id := v_old.id;
    -- A host that is switched off can't run anything: guests are told now.
    if v_old.is_active and not v_active::boolean then
      for v_event in
        -- A draft was never sent to us, so its cancelling is not mailed.
        select e.id, e.approved_at is not null or e.submitted_at is not null as sent_in
        from public.events e
        where e.partner_id = v_id and e.cancelled_at is null and e.ends_at > now()
        order by e.id
      loop
        perform public.cancel_event(v_event.id, 'The host is no longer with us.');
        if v_event.sent_in then
          perform public.notify_host(v_event.id, 'event_cancelled_by_staff',
            'Your host account has been switched off.');
        end if;
      end loop;
    end if;
  end if;
  perform public.audit('staff', 'partner_save', 'partner', v_id::text,
    v_form - 'contact_email');
  return public.admin_partner_json(v_id);
end $function$;
