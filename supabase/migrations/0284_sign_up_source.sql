-- The waiting list said 'organic' of everyone. It now keeps where someone came
-- from: the tag on the link they followed, else the partner or invite code
-- they arrived with, whether or not it could be used.

-- A tag as a link carries it: short and plain, so it can't pose as a code's.
create function public.sign_up_source(p_link text, p_code text) returns text
language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select t from (select lower(btrim(coalesce(p_link, ''))) as t) x
     where x.t ~ '^[a-z0-9_.-]{1,32}$' and x.t <> 'organic'),
    (select 'partner:' || c.code from public.partner_codes c
     where c.code = public.normalize_code(p_code)),
    (select 'invite' from public.invites i where i.code = public.normalize_code(p_code)),
    'organic');
$$;
revoke execute on function public.sign_up_source(text, text) from public, anon, authenticated;

-- As before (0016), keeping where they came from.
drop function public.join_waitlist(text, public.gender);
create function public.join_waitlist(
  city_code text, gender public.gender, source text default null, code text default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_consented_member();
  v_city text := join_waitlist.city_code;
  v_gender public.gender;
  v_phone text;
  v_entry public.waitlist;
begin
  if join_waitlist.gender is null then
    raise exception using errcode = 'P0001', message = 'gender_required',
      detail = 'Tell us your gender so we can give you an honest wait estimate.';
  end if;
  if not exists (select 1 from public.cities c where c.code = v_city) then
    raise exception using errcode = 'P0001', message = 'unknown_city',
      detail = 'Choose one of the listed cities.';
  end if;

  -- A gender already on the profile wins over the one sent now.
  select coalesce(p.gender, join_waitlist.gender) into v_gender
  from public.profiles p where p.id = v_uid;
  select d.phone_e164 into v_phone from public.private_details d where d.user_id = v_uid;

  insert into public.waitlist (phone_e164, city_code, gender, source)
  values (v_phone, v_city, v_gender,
    public.sign_up_source(join_waitlist.source, join_waitlist.code))
  on conflict (phone_e164) do nothing
  returning * into v_entry;
  if v_entry.id is null then
    raise exception using errcode = 'P0001', message = 'already_listed',
      detail = 'You''re already on the waitlist.';
  end if;

  update public.profiles p
  set city_code = coalesce(p.city_code, v_city), gender = coalesce(p.gender, v_gender)
  where p.id = v_uid;

  perform public.admit_waitlist(v_city);
  select * into v_entry from public.waitlist w where w.id = v_entry.id;
  return jsonb_build_object('admitted', v_entry.admitted_at is not null,
    'position_band', public.waitlist_band(v_entry));
end $$;
grant execute on function public.join_waitlist(text, public.gender, text, text) to authenticated;

-- As before (0092): a code used from the waiting list also says where that
-- place came from, and the answer names the partner behind a code.
create or replace function public.redeem_code_now(code text, move_city boolean default false)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_consented_member();
  v_code text := public.normalize_code(redeem_code_now.code);
  v_info jsonb;
  v_rows int;
  v_own public.cities;
  v_moving boolean := false;
begin
  -- Serialise concurrent redemptions of the same code before validating it.
  perform 1 from public.invites i where i.code = v_code for update;
  perform 1 from public.partner_codes c where c.code = v_code for update;

  -- Partner attribution is for people who join through a code, not for members
  -- who were already in.
  if public.is_admitted(v_uid) then
    return jsonb_build_object('already_member', true,
      'city_code', (select p.city_code from public.profiles p where p.id = v_uid));
  end if;

  v_info := public.code_info(v_code);

  select c.* into v_own from public.profiles p join public.cities c on c.code = p.city_code
  where p.id = v_uid;
  if v_own.code <> v_info ->> 'city_code' and not v_own.is_open then
    if not coalesce(redeem_code_now.move_city, false) then
      raise exception using errcode = 'P0001', message = 'other_city',
        detail = format('Mila isn''t open in %s yet. This code is for %s.', v_own.name,
          (select c.name from public.cities c where c.code = v_info ->> 'city_code'));
    end if;
    v_moving := true;
  end if;

  if v_info ->> 'kind' = 'invite' then
    update public.invites i set redeemed_by = v_uid, redeemed_at = now()
    where i.code = v_code and i.inviter_id <> v_uid;
    get diagnostics v_rows = row_count;
    if v_rows = 0 then
      raise exception using errcode = 'P0001', message = 'code_invalid',
        detail = 'You can''t use your own invite.';
    end if;
  else
    insert into public.partner_members (user_id, partner_id, code, share_until)
    select v_uid, c.partner_id, c.code, now() + make_interval(months => pt.share_months)
    from public.partner_codes c
    join public.partners pt on pt.id = c.partner_id
    where c.code = v_code;
    update public.partner_codes c set uses = c.uses + 1 where c.code = v_code;
    v_info := v_info || jsonb_build_object('partner_id',
      (select c.partner_id from public.partner_codes c where c.code = v_code));
  end if;

  update public.profiles p set city_code = v_info ->> 'city_code',
    area_id = case when v_moving then null else p.area_id end
  where p.id = v_uid and (p.city_code is null or v_moving);
  update public.waitlist w
  set admitted_at = now(),
      city_code = case when v_moving then v_info ->> 'city_code' else w.city_code end,
      source = case when coalesce(w.source, 'organic') = 'organic'
                    then public.sign_up_source(null, v_code) else w.source end
  from public.private_details d
  where d.user_id = v_uid and w.phone_e164 = d.phone_e164 and w.admitted_at is null;
  return v_info;
end $$;

-- As before (0038), with where people came from: the partner behind a code on
-- each line, and a count of everyone who ever joined this city's list, since
-- many are let in at once and never stand on it.
create or replace function public.admin_waitlist(city_code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_city public.cities;
  v_out jsonb;
begin
  perform public.require_staff(array['owner', 'support']::public.staff_role[]);
  select * into v_city from public.cities c where c.code = admin_waitlist.city_code;
  if v_city.code is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such city.';
  end if;
  v_out := jsonb_build_object(
    'city', jsonb_build_object('code', v_city.code, 'name', v_city.name,
      'is_open', v_city.is_open, 'max_male_share', v_city.max_male_share),
    'counts', coalesce((
      select jsonb_agg(jsonb_build_object('gender', x.gender, 'waiting', x.waiting,
               'admitted', x.admitted, 'oldest_at', x.oldest_at) order by x.gender)
      from (
        select w.gender, count(*) filter (where w.admitted_at is null) as waiting,
          count(*) filter (where w.admitted_at is not null) as admitted,
          min(w.created_at) filter (where w.admitted_at is null) as oldest_at
        from public.waitlist w where w.city_code = v_city.code
        group by w.gender) x), '[]'::jsonb),
    'sources', coalesce((
      select jsonb_agg(jsonb_build_object('source', x.source, 'partner', pt.name,
               'joined', x.joined, 'admitted', x.admitted)
               order by x.joined desc, x.source)
      from (
        select coalesce(w.source, 'organic') as source, count(*) as joined,
          count(*) filter (where w.admitted_at is not null) as admitted
        from public.waitlist w where w.city_code = v_city.code
        group by 1) x
      left join public.partner_codes c on 'partner:' || c.code = x.source
      left join public.partners pt on pt.id = c.partner_id), '[]'::jsonb),
    'waiting', coalesce((
      select jsonb_agg(x.item order by x.created_at, x.id) from (
        select w.id, w.created_at, jsonb_build_object(
          'waitlist_id', w.id, 'phone_e164', w.phone_e164, 'gender', w.gender,
          'source', w.source, 'joined_at', w.created_at,
          'partner', (select pt.name from public.partner_codes c
                      join public.partners pt on pt.id = c.partner_id
                      where 'partner:' || c.code = w.source),
          'user_id', p.id, 'first_name', nullif(btrim(p.first_name), '')) as item
        from public.waitlist w
        left join public.private_details d on d.phone_e164 = w.phone_e164
        left join public.profiles p on p.id = d.user_id
        where w.city_code = v_city.code and w.admitted_at is null
        order by w.created_at, w.id limit 200) x), '[]'::jsonb));
  perform public.audit('staff', 'waitlist_viewed', 'city', v_city.code);
  return v_out;
end $$;
