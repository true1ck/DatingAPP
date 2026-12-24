-- What a host's event may say. Nobody under the joining age can join, so no
-- event is for them; and a refusal for contact details names the words.

-- Events made before this rule. A range wholly under the joining age loses its
-- upper end.
do $$
declare
  v_join int := coalesce((public.cfg('min_join_age') #>> '{}')::int, 21);
begin
  update public.events e set
    age_min = case when e.age_min < v_join then v_join else e.age_min end,
    age_max = case when e.age_max < v_join then null else e.age_max end
  where e.age_min < v_join or e.age_max < v_join;
  update public.events e set pending_change = e.pending_change
    || jsonb_build_object(
         'age_min', case when (e.pending_change ->> 'age_min')::int < v_join then v_join
                         else (e.pending_change ->> 'age_min')::int end,
         'age_max', case when (e.pending_change ->> 'age_max')::int < v_join then null
                         else (e.pending_change ->> 'age_max')::int end)
  where (e.pending_change ->> 'age_min')::int < v_join
     or (e.pending_change ->> 'age_max')::int < v_join;
end $$;

-- As before (0028), but for those two rules.
create or replace function public.partner_event_save(event jsonb, submit boolean default false)
returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_partner uuid := public.require_partner();
  v_form jsonb := case when jsonb_typeof(partner_event_save.event) = 'object'
                       then partner_event_save.event else '{}'::jsonb end;
  v_submit boolean := coalesce(partner_event_save.submit, false);
  v_old public.events;
  v_new public.events;
  v_current public.events;
  v_live boolean := false;
  v_venue public.venues;
  v_city text;
  v_bad text[] := array[]::text[];
  v_field record;
  v_id uuid;
  -- Nobody younger can join, so no event is for them.
  v_join int := coalesce((public.cfg('min_join_age') #>> '{}')::int, 21);
  v_contact text;
  v_where text;
begin
  select p.city_code into v_city from public.partners p where p.id = v_partner;
  if nullif(v_form ->> 'event_id', '') is not null then
    begin
      v_id := (v_form ->> 'event_id')::uuid;
    exception when others then v_id := null;
    end;
    select * into v_old from public.events e
    where e.id = v_id and e.partner_id = v_partner for update;
    if v_old.id is null or v_old.cancelled_at is not null
       or (v_old.approved_at is not null and v_old.starts_at <= now()) then
      raise exception using errcode = 'P0001', message = 'not_editable',
        detail = 'This event can''t be changed. Cancel it and make a new one.';
    end if;
    if v_old.approved_at is not null then
      v_live := true;
      v_current := v_old;
      -- Editing carries on from the change already being written.
      v_old := jsonb_populate_record(v_old, coalesce(v_old.pending_change, '{}'::jsonb));
    end if;
  end if;

  v_new := v_old;
  v_field := public.event_field(v_form, 'title', v_old.title, 'text', v_bad);
  v_new.title := v_field.value; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'description', v_old.description, 'text', v_bad);
  v_new.description := v_field.value; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'starts_at', v_old.starts_at::text, 'time', v_bad);
  v_new.starts_at := v_field.value::timestamptz; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'ends_at', v_old.ends_at::text, 'time', v_bad);
  v_new.ends_at := v_field.value::timestamptz; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'venue_id', v_old.venue_id::text, 'uuid', v_bad);
  v_new.venue_id := v_field.value::uuid; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'capacity', v_old.capacity::text, 'int', v_bad);
  v_new.capacity := v_field.value::int; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'age_min', v_old.age_min::text, 'int', v_bad);
  v_new.age_min := v_field.value::int; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'age_max', v_old.age_max::text, 'int', v_bad);
  v_new.age_max := v_field.value::int; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'target_women_share',
    case when v_old.id is null then '0.5' else v_old.target_women_share::text end, 'num', v_bad);
  v_new.target_women_share := v_field.value::numeric; v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'price_paise',
    coalesce(v_old.price_paise, 0)::text, 'int', v_bad);
  v_new.price_paise := coalesce(v_field.value::int, 0); v_bad := v_field.bad;
  v_field := public.event_field(v_form, 'image_path', v_old.image_path, 'text', v_bad);
  v_new.image_path := v_field.value; v_bad := v_field.bad;

  if coalesce(char_length(v_new.title), 0) not between 3 and 80 then
    v_bad := v_bad || 'title'::text;
  end if;
  if char_length(v_new.description) > 2000 then
    v_bad := v_bad || 'description'::text;
  end if;
  if v_new.starts_at is null or v_new.starts_at <= now()
     or v_new.starts_at > now() + interval '180 days' then
    v_bad := v_bad || 'starts_at'::text;
  end if;
  if v_new.ends_at is null or v_new.ends_at <= v_new.starts_at
     or v_new.ends_at > v_new.starts_at + interval '24 hours' then
    v_bad := v_bad || 'ends_at'::text;
  end if;
  if coalesce(v_new.capacity, 0) not between 2 and 1000
     or (v_live and v_new.capacity < (select count(*) from public.event_rsvps r
                                      where r.event_id = v_old.id and r.status = 'going')) then
    v_bad := v_bad || 'capacity'::text;
  end if;
  if v_new.age_min not between v_join and 99 then
    v_bad := v_bad || 'age_min'::text;
  end if;
  if v_new.age_max not between v_join and 99 or v_new.age_max < v_new.age_min then
    v_bad := v_bad || 'age_max'::text;
  end if;
  if v_new.target_women_share not between 0 and 1 then
    v_bad := v_bad || 'target_women_share'::text;
  end if;
  if v_new.price_paise not between 0 and 1000000 then
    v_bad := v_bad || 'price_paise'::text;
  end if;
  if v_new.venue_id is not null then
    select * into v_venue from public.venues v where v.id = v_new.venue_id;
    if v_venue.id is null or not v_venue.is_active or v_venue.city_code <> v_city then
      v_bad := v_bad || 'venue_id'::text;
    end if;
  elsif v_submit or v_live then
    v_bad := v_bad || 'venue_id'::text;
  end if;
  if v_new.image_path is distinct from v_old.image_path and v_new.image_path is not null
     and not exists (
       select 1 from storage.objects o
       where o.bucket_id = 'event-assets' and o.name = v_new.image_path
         and (storage.foldername(o.name))[1] = v_old.id::text) then
    v_bad := v_bad || 'image_path'::text;
  end if;
  if cardinality(v_bad) > 0 then
    raise exception using errcode = 'P0001', message = 'invalid_event',
      detail = 'Check the marked fields.',
      hint = (select jsonb_agg(distinct f) from unnest(v_bad) as f)::text;
  end if;
  v_contact := public.contact_detail_in(v_new.title);
  v_where := 'title';
  if v_contact is null then
    v_contact := public.contact_detail_in(v_new.description);
    v_where := 'description';
  end if;
  if v_contact is not null then
    raise exception using errcode = 'P0001', message = 'contains_contact_details',
      detail = format('Leave phone numbers, links and handles out of the %s. Take out "%s".',
        v_where, v_contact),
      hint = jsonb_build_array(v_where)::text;
  end if;

  if v_live then
    if (v_new.title, v_new.description, v_new.venue_id, v_new.starts_at, v_new.ends_at,
        v_new.age_min, v_new.age_max, v_new.target_women_share, v_new.price_paise,
        v_new.image_path)
       is not distinct from
       (v_current.title, v_current.description, v_current.venue_id, v_current.starts_at,
        v_current.ends_at, v_current.age_min, v_current.age_max, v_current.target_women_share,
        v_current.price_paise, v_current.image_path)
       and v_new.capacity >= v_current.capacity then
      update public.events e set capacity = v_new.capacity, pending_change = null,
        pending_submitted_at = null, review_note = null
      where e.id = v_current.id;
      if v_new.capacity > v_current.capacity then
        perform public.promote_waitlist(v_current.id);
      end if;
    else
      update public.events e set
        pending_change = jsonb_build_object('title', v_new.title,
          'description', v_new.description, 'venue_id', v_new.venue_id,
          'starts_at', v_new.starts_at, 'ends_at', v_new.ends_at, 'capacity', v_new.capacity,
          'age_min', v_new.age_min, 'age_max', v_new.age_max,
          'target_women_share', v_new.target_women_share, 'price_paise', v_new.price_paise,
          'image_path', v_new.image_path),
        pending_submitted_at = case when v_submit then now() end,
        review_note = case when v_submit then null else e.review_note end
      where e.id = v_current.id;
    end if;
    v_id := v_current.id;
  elsif v_old.id is null then
    if (select count(*) from public.events e
        where e.partner_id = v_partner and e.approved_at is null and e.cancelled_at is null
          and e.starts_at > now()) >= 20 then
      raise exception using errcode = 'P0001', message = 'invalid_event',
        detail = 'You have 20 events waiting. Finish or cancel one first.', hint = '[]';
    end if;
    insert into public.events (partner_id, city_code, venue_id, title, description, starts_at,
      ends_at, capacity, age_min, age_max, target_women_share, price_paise, is_test,
      submitted_at)
    values (v_partner, v_city, v_new.venue_id, v_new.title, v_new.description, v_new.starts_at,
      v_new.ends_at, v_new.capacity, v_new.age_min, v_new.age_max, v_new.target_women_share,
      v_new.price_paise, coalesce(v_venue.is_test, false),
      case when v_submit then now() end)
    returning id into v_id;
  else
    update public.events e
    set venue_id = v_new.venue_id, title = v_new.title, description = v_new.description,
        starts_at = v_new.starts_at, ends_at = v_new.ends_at, capacity = v_new.capacity,
        age_min = v_new.age_min, age_max = v_new.age_max,
        target_women_share = v_new.target_women_share, price_paise = v_new.price_paise,
        image_path = v_new.image_path, is_test = coalesce(v_venue.is_test, false),
        submitted_at = case when v_submit then coalesce(e.submitted_at, now()) end,
        review_note = case when v_submit then null else e.review_note end
    where e.id = v_old.id;
    v_id := v_old.id;
  end if;
  return public.partner_event_json(v_id);
end $$;
