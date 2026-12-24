-- Public creator avatars are separate from private product artwork.
-- Only an active creator may write within their own user-id folder.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'kp-creator-avatars',
  'kp-creator-avatars',
  true,
  2097152,
  array['image/jpeg', 'image/png', 'image/webp', 'image/avif']
)
on conflict (id) do update
set public = true,
    file_size_limit = 2097152,
    allowed_mime_types = excluded.allowed_mime_types;

create policy kp_creator_avatars_public_read
  on storage.objects for select to anon, authenticated
  using (bucket_id = 'kp-creator-avatars');

create policy kp_creator_avatars_insert_own
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'kp-creator-avatars'
    and (storage.foldername(objects.name))[1] = (select auth.uid())::text
    and (select private.is_active_creator((select auth.uid())))
  );

create policy kp_creator_avatars_update_own
  on storage.objects for update to authenticated
  using (
    bucket_id = 'kp-creator-avatars'
    and (storage.foldername(objects.name))[1] = (select auth.uid())::text
    and (select private.is_active_creator((select auth.uid())))
  )
  with check (
    bucket_id = 'kp-creator-avatars'
    and (storage.foldername(objects.name))[1] = (select auth.uid())::text
    and (select private.is_active_creator((select auth.uid())))
  );

create policy kp_creator_avatars_delete_own
  on storage.objects for delete to authenticated
  using (
    bucket_id = 'kp-creator-avatars'
    and (storage.foldername(objects.name))[1] = (select auth.uid())::text
    and (select private.is_active_creator((select auth.uid())))
  );

comment on table storage.buckets is
  'KREATIVE POD creator avatars are public profile assets; writes are owner- and active-membership-scoped.';
