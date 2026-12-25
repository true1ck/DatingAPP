-- The safety queue says a late check-in in the member's words, and shows an
-- incident raised without a reason or priority as an urgent one.
begin;
select no_plan();

create function pg_temp.t(p_name text) returns uuid language sql as $$
  select current_setting('t.' || p_name)::uuid;
$$;
create function pg_temp.queue() returns jsonb language plpgsql as $$
declare v_out jsonb;
begin
  perform tests.authenticate(pg_temp.t('safety'));
  v_out := public.admin_safety_queue();
  perform tests.as_postgres();
  return v_out;
end $$;
-- A date of two new members, with a check-in raised for the first.
create function pg_temp.raised(p_name text, p_phone text, p_answer text,
  p_reason text, p_priority public.report_priority)
returns void language plpgsql as $$
declare v_one uuid := tests.create_member(p_phone || '1', 'active', 'woman');
  v_two uuid := tests.create_member(p_phone || '2', 'active', 'man');
  v_date uuid := tests.create_date(tests.create_intro(v_one, v_two, 'mutual'));
  v_id uuid;
begin
  insert into public.date_checkins (date_id, user_id, due_at, escalated_at, respond_by,
    answered_at, answer, reason, priority)
  values (v_date, v_one, now() - interval '1 hour', now() - interval '30 minutes',
    case when p_priority is not null then now() + interval '1 hour' end,
    case when p_answer is not null then now() end, p_answer, p_reason, p_priority)
  on conflict (date_id, user_id, outside_window) do update set
    escalated_at = excluded.escalated_at, respond_by = excluded.respond_by,
    answered_at = excluded.answered_at, answer = excluded.answer,
    reason = excluded.reason, priority = excluded.priority
  returning id into v_id;
  perform set_config('t.' || p_name, v_id::text, true);
end $$;
create function pg_temp.item(p_name text) returns jsonb language sql as $$
  select i from jsonb_array_elements(pg_temp.queue()) i
  where i ->> 'id' = pg_temp.t(p_name)::text;
$$;

delete from public.date_checkins;
delete from public.reports;
select set_config('t.safety', tests.create_staff('safety@t919.test', 'safety')::text, true);
select pg_temp.raised('okay', '91980009190', 'all_good', 'missed', 'p1');
select pg_temp.raised('left', '91980009191', 'left', 'missed', 'p1');
select pg_temp.raised('bare', '91980009192', null, null, null);

select is(pg_temp.item('okay') ->> 'details', 'Answered "I''m okay" after this was opened.',
  'in the words of the button');
select is(pg_temp.item('left') ->> 'details', 'Answered "I''ve left" after this was opened.',
  'the other one too');
select is(pg_temp.item('bare') ->> 'category', 'missed', 'no reason reads as missed');
select is(pg_temp.item('bare') ->> 'priority', 'p0', 'and no priority as urgent');
select isnt(pg_temp.item('bare') ->> 'respond_by', null, 'with a time to answer it by');
select is((select i ->> 'id' from jsonb_array_elements(pg_temp.queue()) with ordinality
    as q(i, n) order by n limit 1), pg_temp.t('bare')::text, 'listed with the urgent ones');

select * from finish();
rollback;
