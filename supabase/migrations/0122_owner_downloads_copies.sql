-- A copy of someone's data holds their chats, answers, reports and identity
-- details, which support can't otherwise read. Support may still ask for one;
-- only an owner downloads it. An account's state is no guard: support can close
-- an account itself.

-- As before (0038), for the owner alone.
CREATE OR REPLACE FUNCTION public.staff_may_read_export(p_name text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select public.is_staff(array['owner']::public.staff_role[]) and exists (
    select 1 from public.data_requests d
    join public.profiles p on p.id = d.user_id
    where d.file_path = p_name and d.kind = 'export' and d.status = 'done'
      and d.requested_by is not null and p.onboarding_state in ('banned', 'deleted')
      and public.export_expires_at(d.completed_at) > now());
$function$;

CREATE OR REPLACE FUNCTION public.admin_export_file(request_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
declare v_path text;
begin
  perform public.require_staff(array['owner']::public.staff_role[]);
  select d.file_path into v_path from public.data_requests d
  where d.id = admin_export_file.request_id and public.staff_may_read_export(d.file_path);
  if v_path is null then
    raise exception using errcode = 'P0001', message = 'not_found',
      detail = 'There is no copy here to download.';
  end if;
  perform public.audit('staff', 'export_downloaded', 'data_request',
    admin_export_file.request_id::text);
  return v_path;
end $function$;

-- As before (0038), also saying which copies wait for an owner.
CREATE OR REPLACE FUNCTION public.admin_data_requests()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  perform public.require_staff(array['owner', 'support']::public.staff_role[]);
  return jsonb_build_object(
    'exports', coalesce((
      select jsonb_agg(item order by requested_at desc) from (
        select d.requested_at, jsonb_build_object('request_id', d.id, 'user_id', d.user_id,
          'first_name', p.first_name, 'status', d.status, 'requested_at', d.requested_at,
          'completed_at', d.completed_at, 'error', d.error,
          'requested_by', (select u.email from auth.users u where u.id = d.requested_by),
          'staff_can_download',
            coalesce(d.file_path is not null
                     and public.staff_may_read_export(d.file_path), false),
          -- Whether it is one staff send on, which an owner downloads.
          'sent_by_staff',
            coalesce(d.status = 'done' and d.requested_by is not null
                     and p.onboarding_state in ('banned', 'deleted')
                     and public.export_expires_at(d.completed_at) > now(), false)) as item
        from public.data_requests d
        left join public.profiles p on p.id = d.user_id
        where d.kind = 'export'
          and (d.status <> 'done' or d.requested_at > now() - interval '30 days')
        order by d.requested_at desc limit 100) x), '[]'::jsonb),
    'deletions', coalesce((
      select jsonb_agg(item order by erase_after) from (
        select p.erase_after, jsonb_build_object('user_id', p.id, 'first_name', p.first_name,
          'state', p.onboarding_state, 'requested_at', p.deleted_at,
          'hard_delete_on', (p.erase_after at time zone 'Asia/Kolkata')::date,
          'held', public.erasure_is_held(p.id)) as item
        from public.profiles p
        where p.erase_after is not null
        order by p.erase_after limit 200) x), '[]'::jsonb),
    'erased_last_30_days', (
      select count(*) from public.erasures e where e.erased_at > now() - interval '30 days'));
end $function$;
