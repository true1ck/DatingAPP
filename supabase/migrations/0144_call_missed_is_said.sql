-- "Nobody answered" told the member nothing, so the next call from a number they
-- didn't know went unanswered too. They are now told that we rang.

insert into public.notification_templates (kind, channel, title, body, route, category) values
  ('call_missed', 'push', 'We tried to ring you',
   'We''ll try again. The caller says they''re from Mila.', '/onboarding/verify', 'general');

-- As before (0034), telling them.
create or replace function public.admin_verification_missed(
  verification_id uuid, note text default null
) returns jsonb
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_staff uuid := public.require_staff(array['owner', 'safety']::public.staff_role[]);
  v_note text := nullif(btrim(coalesce(admin_verification_missed.note, '')), '');
  v_v public.verifications;
begin
  select * into v_v from public.verifications v
  where v.id = admin_verification_missed.verification_id for update;
  if v_v.id is null or v_v.status <> 'pending' or v_v.step <> 'call' then
    raise exception using errcode = 'P0001', message = 'not_pending',
      detail = 'This check isn''t waiting for a call.';
  elsif v_v.user_id = v_staff then
    raise exception using errcode = 'P0001', message = 'not_allowed',
      detail = 'Someone else has to check you.';
  elsif char_length(v_note) > 500 then
    raise exception using errcode = 'P0001', message = 'too_long',
      detail = 'Keep it under 500 characters.';
  elsif public.claimed_by_another('verification', v_v.id) then
    raise exception using errcode = 'P0001', message = 'already_claimed',
      detail = 'A colleague is calling this person. Take it over only if they aren''t.';
  elsif v_v.last_call_at > now() - interval '3 minutes' then
    raise exception using errcode = 'P0001', message = 'just_recorded',
      detail = 'A missed call was recorded a moment ago.';
  end if;
  update public.verifications v
  set missed_calls = v.missed_calls + 1, last_call_at = now(),
      call_note = coalesce(v_note, v.call_note),
      call_note_by = case when v_note is null then v.call_note_by else v_staff end
  where v.id = v_v.id
  returning * into v_v;
  -- The call is over: a colleague may try later.
  delete from public.staff_claims c where c.kind = 'verification' and c.item_id = v_v.id;
  -- So that the next call from a number they don't know is answered. Once a day.
  perform public.enqueue_notification(v_v.user_id, 'call_missed', jsonb_build_object(
    'dedupe', v_v.id::text || ':' || (now() at time zone 'Asia/Kolkata')::date), 'push');
  perform public.audit('staff', 'verification_call_missed', 'profile', v_v.user_id::text,
    jsonb_build_object('verification_id', v_v.id));
  return jsonb_build_object('missed_calls', v_v.missed_calls, 'last_call_at', v_v.last_call_at);
end $$;
