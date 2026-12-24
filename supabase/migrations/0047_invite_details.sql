-- The page a stranger lands on from a poster or a link has to say who is asking
-- them and to what. As before (0022), with the host's name and, for an event
-- code, the event. A member's own invite still names nobody.
create or replace function public.code_info(p_code text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_code text := public.normalize_code(p_code);
  v_invite public.invites;
  v_pc public.partner_codes;
  v_kind text;
  v_city text;
  v_partner_active boolean;
  v_host text;
  v_event jsonb;
begin
  select * into v_invite from public.invites i where i.code = v_code;
  if found then
    if v_invite.redeemed_at is not null then
      raise exception using errcode = 'P0001', message = 'code_used',
        detail = 'This invite has already been used.';
    end if;
    if v_invite.expires_at < now() then
      raise exception using errcode = 'P0001', message = 'code_expired',
        detail = 'This invite has expired. Ask for a new one.';
    end if;
    select p.city_code into v_city from public.profiles p
    where p.id = v_invite.inviter_id and p.onboarding_state not in ('banned', 'deleted');
    v_kind := 'invite';
  else
    select * into v_pc from public.partner_codes c where c.code = v_code;
    if found then
      select pt.city_code, pt.is_active into v_city, v_partner_active
      from public.partners pt where pt.id = v_pc.partner_id;
      if not (v_pc.is_active and v_partner_active) then
        raise exception using errcode = 'P0001', message = 'code_expired',
          detail = 'This code is no longer active.';
      end if;
      if v_pc.max_uses is not null and v_pc.uses >= v_pc.max_uses then
        raise exception using errcode = 'P0001', message = 'code_used',
          detail = 'This code has reached its limit.';
      end if;
      v_kind := case when v_pc.event_id is null then 'partner' else 'event' end;
    end if;
  end if;

  if v_city is null then
    raise exception using errcode = 'P0001', message = 'code_invalid',
      detail = 'We don''t recognise that code.';
  end if;
  if not exists (select 1 from public.cities c where c.code = v_city and c.is_open) then
    raise exception using errcode = 'P0001', message = 'city_closed',
      detail = 'We haven''t opened in that city yet. Join the waitlist.';
  end if;
  -- A partner's code is printed on posters: say whose it is and what it is for.
  if v_kind <> 'invite' and not public.partner_is_hidden(v_pc.partner_id) then
    select pt.name into v_host from public.partners pt where pt.id = v_pc.partner_id;
    select jsonb_build_object('title', e.title, 'starts_at', e.starts_at, 'venue', v.name,
      'area', a.name) into v_event
    from public.events e
    left join public.venues v on v.id = e.venue_id
    left join public.areas a on a.id = v.area_id
    where e.id = v_pc.event_id and e.approved_at is not null and e.cancelled_at is null
      and e.ends_at > now() and public.partner_is_live(e.partner_id);
  end if;
  return jsonb_build_object('kind', v_kind, 'city_code', v_city, 'event_id', v_pc.event_id)
    || jsonb_strip_nulls(jsonb_build_object('host', v_host, 'event', v_event));
end $$;
