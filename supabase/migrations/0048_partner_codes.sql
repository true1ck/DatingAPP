-- Codes a host can name, switch off when one ends up somewhere it shouldn't,
-- and switch on again. One stopped because its event was cancelled stays off.
alter table public.partner_codes
  add column label text check (char_length(label) between 1 and 40),
  add column switched_off_at timestamptz;

-- As before (0025), with the name, and whether the host can switch it back on.
create or replace function public.partner_code_json(p_code text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'code', c.code,
    'event_id', c.event_id,
    'uses', c.uses,
    'max_uses', c.max_uses,
    'is_active', c.is_active,
    'url', nullif(rtrim(public.cfg('site_url') #>> '{}', '/'), '')
           || case when c.event_id is null then '/p/' else '/e/' end || c.code)
    || jsonb_strip_nulls(jsonb_build_object(
    'label', c.label,
    'can_switch_on', case when not c.is_active and c.switched_off_at is not null
      and not exists (select 1 from public.events e
                      where e.id = c.event_id and e.cancelled_at is not null) then true end))
  from public.partner_codes c where c.code = p_code;
$$;

-- As before (0025), with a name and an answer that says what was wrong.
drop function public.partner_code_create(text, uuid, int);
create function public.partner_code_create(
  code text default null, event_id uuid default null, max_uses int default null,
  label text default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_partner uuid := public.require_partner();
  v_code text := nullif(public.normalize_code(partner_code_create.code), '');
  v_label text := nullif(btrim(coalesce(partner_code_create.label, '')), '');
  v_problem text;
  v_detail text;
  v_row public.partner_codes;
  v_made boolean := v_code is null;
begin
  -- One thing at a time, each said plainly.
  if v_code is not null and v_code !~ '^[A-Z0-9]{4,20}$' then
    v_problem := 'invalid_code';
    v_detail := 'A code is 4 to 20 letters and numbers, from A to Z and 0 to 9.';
  elsif partner_code_create.max_uses not between 1 and 100000 then
    v_problem := 'invalid_limit';
    v_detail := 'The limit is from 1 to 100,000 people.';
  elsif char_length(v_label) > 40 then
    v_problem := 'invalid_label';
    v_detail := 'A name for a code is at most 40 characters.';
  elsif partner_code_create.event_id is not null and not exists (
      select 1 from public.events e
      where e.id = partner_code_create.event_id and e.partner_id = v_partner
        and e.cancelled_at is null) then
    v_problem := 'invalid_event';
    v_detail := 'Choose one of your events that isn''t cancelled.';
  elsif (select count(*) from public.partner_codes c where c.partner_id = v_partner) >= 100 then
    v_problem := 'too_many_codes';
    v_detail := 'You have 100 codes, which is the most. Write to us if you need more.';
  end if;
  if v_problem is not null then
    raise exception using errcode = 'P0001', message = v_problem, detail = v_detail;
  end if;
  loop
    if v_made then
      v_code := public.random_code(8);
    end if;
    if not exists (select 1 from public.invites i where i.code = v_code) then
      insert into public.partner_codes (code, partner_id, event_id, max_uses, label)
      values (v_code, v_partner, partner_code_create.event_id, partner_code_create.max_uses,
        v_label)
      on conflict (code) do nothing
      returning * into v_row;
    end if;
    exit when v_row.code is not null;
    if not v_made then
      raise exception using errcode = 'P0001', message = 'code_taken',
        detail = 'That code is in use. Try another.';
    end if;
  end loop;
  return public.partner_code_json(v_row.code);
end $$;
grant execute on function public.partner_code_create(text, uuid, int, text) to authenticated;

create function public.partner_code_set_active(code text, active boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_partner uuid := public.require_partner();
  v_row public.partner_codes;
  v_active boolean := coalesce(partner_code_set_active.active, false);
begin
  select * into v_row from public.partner_codes c
  where c.code = public.normalize_code(partner_code_set_active.code)
    and c.partner_id = v_partner for update;
  if v_row.code is null then
    raise exception using errcode = 'P0001', message = 'not_found', detail = 'No such code.';
  end if;
  if v_row.is_active = v_active then
    return public.partner_code_json(v_row.code);
  end if;
  if v_active and (v_row.switched_off_at is null or exists (
      select 1 from public.events e
      where e.id = v_row.event_id and e.cancelled_at is not null)) then
    raise exception using errcode = 'P0001', message = 'code_stopped',
      detail = 'That code was stopped for good. Make a new one.';
  end if;
  update public.partner_codes c
  set is_active = v_active, switched_off_at = case when v_active then null else now() end
  where c.code = v_row.code;
  perform public.audit('partner', 'partner_code_switch', 'partner_code', v_row.code,
    jsonb_build_object('active', v_active));
  return public.partner_code_json(v_row.code);
end $$;
grant execute on function public.partner_code_set_active(text, boolean) to authenticated;
