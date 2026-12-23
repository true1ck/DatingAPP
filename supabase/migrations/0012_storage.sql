-- Storage buckets and object policies.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('photos', 'photos', false, 8388608, array['image/jpeg', 'image/heic', 'image/webp']),
  ('selfies', 'selfies', false, 8388608, array['image/jpeg']),
  ('exports', 'exports', false, 52428800, array['application/json']),
  ('event-assets', 'event-assets', true, 8388608, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

-- photos/{user_id}/{photo_id}.jpg
-- A file becomes immutable once a photos row points at it: there is no update
-- policy, and neither insert nor delete is allowed for a referenced name. That
-- stops an approved image being swapped for one that was never moderated.
create policy photos_object_insert on storage.objects for insert to authenticated
  with check (
    bucket_id = 'photos'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and not exists (select 1 from public.photos ph where ph.storage_path = objects.name));

create policy photos_object_delete on storage.objects for delete to authenticated
  using (
    bucket_id = 'photos'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and not exists (select 1 from public.photos ph where ph.storage_path = objects.name));

create policy photos_object_read on storage.objects for select to authenticated
  using (
    bucket_id = 'photos'
    and ((storage.foldername(name))[1] = (select auth.uid())::text
         or exists (select 1 from public.photos ph
                    where ph.storage_path = objects.name
                      and ph.moderation = 'approved'
                      and public.can_see_photos(ph.user_id))));

-- Selfies are written only by the server from the verification provider. If the
-- member could upload one, photo-to-selfie matching would prove nothing.
create policy selfies_safety_read on storage.objects for select to authenticated
  using (bucket_id = 'selfies'
         and public.is_staff(array['owner', 'safety']::public.staff_role[]));

-- exports: no policies; members get a signed URL.

create policy event_assets_partner_insert on storage.objects for insert to authenticated
  with check (
    bucket_id = 'event-assets'
    and exists (select 1 from public.events e
                where e.id::text = (storage.foldername(objects.name))[1]
                  and e.partner_id = (select public.current_partner_id())));
