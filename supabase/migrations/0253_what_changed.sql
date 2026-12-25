-- Someone asked to agree again was shown the notice as on the first day, with
-- nothing to say why. Each agreement now notes what the notice said, and the
-- member is told what it says now that it didn't then.

alter table public.consents
  add column notice_facts jsonb,
  add column notice_words text;

create function public.note_what_was_agreed() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.purpose = 'core_service' and new.granted
     and new.notice_version = public.cfg('consent_notice_version') #>> '{}' then
    new.notice_facts := public.data_handling();
    new.notice_words := public.notice_words_version();
  end if;
  return new;
end $$;
create trigger consents_note_agreed before insert on public.consents
  for each row execute function public.note_what_was_agreed();

-- Plain sentences for the member, empty for one who never agreed or has agreed
-- to the notice in force. New words add their sentence here.
create function public.notice_changes() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public.require_member();
  v_last public.consents;
  v_now jsonb := public.data_handling();
  v_was jsonb;
  v_words int;
  v_out text[] := array[]::text[];
begin
  select * into v_last from public.consents c
  where c.user_id = v_uid and c.purpose = 'core_service' and c.granted
  order by c.created_at desc, c.id desc limit 1;
  if v_last.id is null
     or v_last.notice_version = public.cfg('consent_notice_version') #>> '{}' then
    return '[]'::jsonb;
  end if;
  -- Agreements from before this was noted: `v1` carried the first words.
  v_words := ltrim(coalesce(v_last.notice_words,
    case when v_last.notice_version = 'v1' then 'v1' else 'v2' end), 'v')::int;
  if v_words < 2 then
    v_out := v_out || 'Where your data is kept and who handles it are now listed as this '
      'service is really set up.'::text;
  end if;
  if v_words < 3 then
    v_out := v_out || array['We now say that we keep the name on your ID.',
      'We now say that the café you book is told both first names and the time.'];
  end if;
  v_was := v_last.notice_facts;
  if v_was is not null then
    v_out := v_out || array(
      select format('%s: now %s.', k.label, rtrim(v_now ->> k.key, '.'))
      from (values (1, 'hosting', 'Where your data is kept'), (2, 'identity', 'Identity checks'),
                   (3, 'photo', 'Photo checks')) k(n, key, label)
      where v_now ->> k.key <> '' and v_now ->> k.key is distinct from v_was ->> k.key
      order by k.n);
    v_out := v_out || array(
      select 'New: ' || l.line
      from jsonb_array_elements_text(v_now -> 'others') with ordinality l(line, n)
      where not (v_was -> 'others') ? l.line
      order by l.n);
    if (v_now ->> 'delete_days')::int > (v_was ->> 'delete_days')::int then
      v_out := v_out || format('A deleted account is now erased after %s days, not %s.',
        v_now ->> 'delete_days', v_was ->> 'delete_days');
    end if;
    if (v_now ->> 'inactive_months')::int > (v_was ->> 'inactive_months')::int then
      v_out := v_out || format('An unused account is now erased after %s months, not %s.',
        v_now ->> 'inactive_months', v_was ->> 'inactive_months');
    end if;
  end if;
  if cardinality(v_out) = 0 then
    v_out := array['We have asked everyone to read the notice and agree again.'];
  end if;
  return to_jsonb(v_out);
end $$;
grant execute on function public.notice_changes() to authenticated;
