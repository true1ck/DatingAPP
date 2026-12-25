-- Two things staff are now told about matching: a group that is passed over far
-- more often than the rest (plan section 11, learning plan 3), and a weekly run
-- that proposes nobody (plan section 19).

---------------------------------------------------------------------------
-- The monthly fairness check
---------------------------------------------------------------------------
-- One record a city a month, of counts only.
create table public.fairness_checks (
  city_code text not null references public.cities(code) on delete cascade,
  month date not null check (extract(day from month) = 1),
  report jsonb not null,
  checked_at timestamptz not null default now(),
  primary key (city_code, month)
);
alter table public.fairness_checks enable row level security;

-- Who had no introduction in the last 4 weeks, by gender, age band and area.
-- Counted are real members in the weekly pool who were approved for the whole
-- of the 4 weeks, so that nobody new looks passed over. A group is flagged when
-- its share is over 1.5 times the city's; a group under 5 people is too small
-- to say anything about.
create function public.fairness_report(p_city text, p_now timestamptz default now())
returns jsonb
language sql stable security definer set search_path = '' as $$
  with approved as (
    select l.target_id, min(l.created_at) as at from public.audit_log l
    where l.action = 'profile_approve' group by l.target_id
  ),
  members as (
    select p.gender::text as gender,
      case
        when p.birth_date is null then 'unknown'
        when date_part('year', age(p_now, p.birth_date)) < 25 then '21 to 24'
        when date_part('year', age(p_now, p.birth_date)) < 30 then '25 to 29'
        when date_part('year', age(p_now, p.birth_date)) < 35 then '30 to 34'
        when date_part('year', age(p_now, p.birth_date)) < 40 then '35 to 39'
        else '40 and over'
      end as age_band,
      coalesce(a.name, 'No area') as area,
      not exists (
        select 1 from public.introductions i
        where (i.a_id = p.id or i.b_id = p.id)
          and i.sent_at > p_now - interval '28 days' and i.sent_at <= p_now) as missed
    from public.profiles p
    left join public.areas a on a.id = p.area_id
    left join approved ap on ap.target_id = p.id::text
    where p.city_code = p_city and not p.is_test
      and coalesce(ap.at, p.created_at) <= p_now - interval '28 days'
      and public.in_matching_pool(p.id)
  ),
  city as (
    select count(*)::int as eligible, count(*) filter (where missed)::int as missed from members
  ),
  grouped as (
    select d.by, d.name, count(*)::int as eligible,
      count(*) filter (where m.missed)::int as missed
    from members m
    cross join lateral (values
      ('gender', coalesce(m.gender, 'unknown')), ('age', m.age_band), ('area', m.area)
    ) d(by, name)
    group by d.by, d.name
  )
  select jsonb_build_object(
    'eligible', c.eligible,
    'missed', c.missed,
    'share', case when c.eligible > 0 then round(c.missed::numeric / c.eligible, 3) end,
    'groups', coalesce((
      select jsonb_agg(jsonb_build_object(
          'by', g.by, 'group', g.name, 'eligible', g.eligible, 'missed', g.missed,
          'share', round(g.missed::numeric / g.eligible, 3),
          -- Whole numbers, so that exactly 1.5 times is not over it.
          'over', g.eligible >= 5 and c.missed > 0
            and g.missed::bigint * c.eligible * 2 > c.missed::bigint * g.eligible * 3)
        order by g.by, g.name)
      from grouped g), '[]'::jsonb))
  from city c;
$$;
grant execute on function public.fairness_report(text, timestamptz) to service_role;

-- Records each city's check once a month and says when a group is over the line.
-- A city whose weekly introductions are younger than 4 weeks is not judged yet.
create function public.fairness_watch(p_now timestamptz default now()) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_month date := date_trunc('month', p_now at time zone 'Asia/Kolkata')::date;
  v_city record;
  v_report jsonb;
  v_over text;
  v_done int := 0;
begin
  for v_city in
    select c.code, c.name from public.cities c
    where c.weekly_matching_open
      and coalesce(c.weekly_matching_since, '-infinity') <= p_now - interval '28 days'
      and not exists (select 1 from public.fairness_checks f
                      where f.city_code = c.code and f.month = v_month)
    order by c.code
  loop
    v_report := public.fairness_report(v_city.code, p_now);
    insert into public.fairness_checks (city_code, month, report, checked_at)
    values (v_city.code, v_month, v_report, p_now);
    v_done := v_done + 1;

    -- This month's answer replaces the last one's.
    update public.ops_alerts a set resolved_at = p_now, next_send_at = null
    where a.kind = 'fairness_gap' and a.resolved_at is null
      and a.context ->> 'city_code' = v_city.code;

    select string_agg(
        case g ->> 'by'
          when 'gender' then case g ->> 'group'
            when 'woman' then 'women' when 'man' then 'men'
            when 'nonbinary' then 'non-binary members' else 'gender not given' end
          when 'age' then 'age ' || (g ->> 'group')
          else g ->> 'group'
        end, ', '
        order by case g ->> 'by' when 'gender' then 1 when 'age' then 2 else 3 end, g ->> 'group')
      into v_over
    from jsonb_array_elements(v_report -> 'groups') g
    where (g ->> 'over')::boolean;

    if v_over is not null then
      perform public.raise_alert('fairness_gap', 'warn',
        format('fairness_gap:%s:%s', v_city.code, v_month),
        format('In %s these had no introduction in 4 weeks over 1.5 times as often as average: %s.',
               v_city.name, v_over),
        jsonb_build_object('city_code', v_city.code));
    end if;
  end loop;
  return v_done;
end $$;
grant execute on function public.fairness_watch(timestamptz) to service_role;

select cron.schedule('fairness-watch', '37 4 * * *', 'select public.fairness_watch()');

-- The staff page: each city as it stands now, and the last year of checks.
create function public.admin_fairness() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_staff(null);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
        'city_code', c.code, 'name', c.name,
        'weekly_matching_open', c.weekly_matching_open,
        'weekly_matching_since', c.weekly_matching_since,
        'now', case when c.weekly_matching_open then public.fairness_report(c.code) end,
        'checks', coalesce((
          select jsonb_agg(jsonb_build_object('month', f.month, 'checked_at', f.checked_at,
              'eligible', f.report -> 'eligible', 'missed', f.report -> 'missed',
              'share', f.report -> 'share',
              'over', coalesce((select jsonb_agg(g) from jsonb_array_elements(f.report -> 'groups') g
                                where (g ->> 'over')::boolean), '[]'::jsonb))
            order by f.month desc)
          from (select * from public.fairness_checks x where x.city_code = c.code
                order by x.month desc limit 12) f), '[]'::jsonb))
      order by c.weekly_matching_open desc, c.name)
    from public.cities c where c.is_open or c.weekly_matching_open), '[]'::jsonb);
end $$;
grant execute on function public.admin_fairness() to authenticated;

---------------------------------------------------------------------------
-- A weekly run that proposes nobody
---------------------------------------------------------------------------
-- The run succeeded, so the failure watches say nothing about it. An extra run
-- after the week's own may well find nobody left, and is not told.
create function public.match_run_empty_told() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_city public.cities;
begin
  if coalesce(new.params ->> 'test', '') = 'true' or new.kind = 'event' then
    return null;
  end if;
  if new.pairs_proposed > 0 then
    update public.ops_alerts a set resolved_at = now(), next_send_at = null
    where a.kind = 'match_run_empty' and a.resolved_at is null
      and a.context ->> 'city_code' = new.city_code;
    return null;
  end if;
  select * into v_city from public.cities c where c.code = new.city_code;
  if new.kind = 'weekly' and v_city.weekly_matching_open then
    perform public.raise_alert('match_run_empty', 'warn',
      format('match_run_empty:%s:%s', new.city_code, new.week_start),
      format('The weekly matching run for %s proposed no pairs (%s in the pool). Look at the '
             || 'matching page.', v_city.name,
             case new.pool_size when 1 then '1 member' else coalesce(new.pool_size, 0) || ' members' end),
      jsonb_build_object('city_code', new.city_code, 'run_id', new.id));
  end if;
  return null;
end $$;

create trigger match_runs_empty_told
  after insert or update of status on public.match_runs
  for each row
  when (new.status = 'proposed' and new.pairs_proposed is not null)
  execute function public.match_run_empty_told();

-- As before (0182), with the two new kinds: those who review the pairs.
create or replace function public.alert_roles(p_kind text, p_severity text)
returns public.staff_role[]
language sql immutable set search_path = '' as $$
  select case
    when p_kind in ('report_p0', 'report_p1', 'chat_scam', 'checkin_missed', 'checkin_help',
                    'reported_has_dates', 'late_refund', 'erasure_held')
      then array['owner', 'safety']
    when p_kind = 'support_safety' then array['owner', 'safety', 'support']
    -- Identity calls are made by safety staff.
    when p_kind = 'calls_late' then array['owner', 'safety']
    when p_kind in ('match_run_failed', 'match_run_missing', 'match_run_slow', 'match_run_empty',
                    'fairness_gap', 'drop_run_missing', 'drop_not_sent', 'drop_unreviewed',
                    'review_late', 'cafe_event_clash')
      then array['owner', 'reviewer']
    when p_kind in ('captured_not_booked', 'payment_unknown', 'payment_amount_mismatch',
                    'payment_event_failed', 'refund_failed', 'refund_mismatch',
                    'refund_retrying', 'refund_stuck', 'export_failed', 'erasure_late')
      then array['owner', 'support']
    -- Venues, partners, settings, staff and the server: the owner's pages.
    when p_kind in ('slots_low', 'slots_none', 'cafe_cannot_host', 'cafe_not_told',
                    'partner_held', 'payments_keys_missing', 'push_auth_failed', 'mfa_locked',
                    'access_change', 'cron_failed', 'cron_stale', 'edge_errors',
                    'outbox_stuck', 'otp_failures', 'disk_full', 'backup_old', 'host_silent',
                    'host')
      or p_kind like 'sms\_%'
      then array['owner']
    -- One not listed that rings: whoever is on call.
    when p_severity = 'p0' then array['owner', 'safety']
    else array['owner']
  end::public.staff_role[];
$$;
