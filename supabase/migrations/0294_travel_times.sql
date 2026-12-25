-- Real travel times (plan section 7): the travel-times function fetches them
-- from Google Routes or Ola Maps when the host has a key, once a month. Without
-- one, the straight-line estimates stay. Every figure is an estimate either way.

alter table public.area_travel_minutes add column source text not null default 'estimate'
  check (source in ('estimate', 'staff', 'google', 'ola'));

-- A time the owner types is theirs: imports leave it alone.
create function public.travel_typed_by_staff() returns trigger
language plpgsql set search_path = '' as $$
begin
  if auth.uid() is not null then
    new.source := 'staff';
  end if;
  return new;
end $$;
create trigger area_travel_typed before update on public.area_travel_minutes
  for each row execute function public.travel_typed_by_staff();

-- Each import and how it went; counts only.
create table public.travel_imports (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  source text not null check (source in ('google', 'ola')),
  saved int not null check (saved >= 0),
  -- Pairs the provider gave no route for.
  missed int not null check (missed >= 0),
  error text check (char_length(error) <= 200)
);
alter table public.travel_imports enable row level security;

create function public.travel_areas() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', a.id, 'city_code', a.city_code,
      'lat', round(extensions.st_y(a.centroid::extensions.geometry)::numeric, 6),
      'lng', round(extensions.st_x(a.centroid::extensions.geometry)::numeric, 6))
    order by a.city_code, a.name), '[]'::jsonb)
  from public.areas a;
$$;
grant execute on function public.travel_areas() to service_role;

-- [{"from", "to", "minutes"}]; returns how many were written.
create function public.save_travel_minutes(p_source text, p_rows jsonb) returns int
language plpgsql security definer set search_path = '' as $$
declare v_saved int;
begin
  insert into public.area_travel_minutes as m (from_area, to_area, minutes, source)
  select r."from", r."to", r.minutes, p_source
  from jsonb_to_recordset(p_rows) r("from" uuid, "to" uuid, minutes int)
  where r."from" <> r."to"
    -- An area removed since it was asked about is skipped.
    and exists (select 1 from public.areas a where a.id = r."from")
    and exists (select 1 from public.areas a where a.id = r."to")
  on conflict (from_area, to_area) do update
    set minutes = excluded.minutes, source = excluded.source, refreshed_at = now()
    where m.source <> 'staff';
  get diagnostics v_saved = row_count;
  return v_saved;
end $$;
grant execute on function public.save_travel_minutes(text, jsonb) to service_role;

create function public.record_travel_import(
  p_source text, p_saved int, p_missed int, p_error text default null
) returns void
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.travel_imports (source, saved, missed, error)
  values (p_source, p_saved, p_missed, left(p_error, 200));
  delete from public.travel_imports t where t.at < now() - interval '2 years';
  if p_error is null then
    perform public.resolve_alert('travel_times');
  else
    perform public.raise_alert('travel_times_failed', 'warn', 'travel_times',
      'Travel times could not be imported; the old ones stay. See sudo mila logs functions.');
  end if;
end $$;
grant execute on function public.record_travel_import(text, int, int, text) to service_role;

-- What the areas page says about a city's times.
create function public.admin_travel_status(city_code text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  return jsonb_build_object(
    'last', (select jsonb_build_object('at', t.at, 'source', t.source, 'saved', t.saved,
                    'missed', t.missed, 'failed', t.error is not null)
             from public.travel_imports t order by t.id desc limit 1),
    'pairs', coalesce((
      select jsonb_object_agg(x.source, x.n)
      from (select m.source, count(*) as n from public.area_travel_minutes m
            join public.areas a on a.id = m.from_area
            where a.city_code = admin_travel_status.city_code and m.from_area <> m.to_area
            group by m.source) x), '{}'::jsonb));
end $$;
grant execute on function public.admin_travel_status(text) to authenticated;

-- Once a month; a failed import is tried again the next day. Without a key the
-- function does nothing.
select cron.schedule('travel-times', '23 21 * * *', $$
  select public.invoke_edge_function('travel-times')
  where not exists (select 1 from public.travel_imports t
                    where t.error is null and t.at > now() - interval '30 days')
$$);
