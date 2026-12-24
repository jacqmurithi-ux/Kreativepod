begin;
select plan(9);

select ok(exists (
  select 1 from storage.buckets
  where id = 'kp-creator-avatars' and public = true
    and file_size_limit = 2097152
    and allowed_mime_types @> array['image/jpeg','image/png','image/webp','image/avif']
), 'creator avatars use a public image-only bucket with a 2 MB limit');

select ok(exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'kp_creator_avatars_public_read' and roles @> array['anon']::name[]), 'anonymous visitors can read public creator avatars');

select ok(exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'kp_creator_avatars_insert_own' and with_check like '%auth.uid%' and with_check like '%foldername%' and with_check like '%is_active_creator%'), 'avatar uploads require the signed-in active creator own folder');

select ok(exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'kp_creator_avatars_update_own' and qual like '%auth.uid%' and qual like '%foldername%' and qual like '%is_active_creator%' and with_check like '%auth.uid%' and with_check like '%foldername%' and with_check like '%is_active_creator%'), 'avatar replacement is restricted to the active owner');

select ok(exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'kp_creator_avatars_delete_own' and qual like '%auth.uid%' and qual like '%foldername%' and qual like '%is_active_creator%'), 'avatar deletion is restricted to the active owner');

select ok(exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'creator_profiles' and policyname = 'creator_profiles_public_read_active'), 'public profile reads remain controlled by active membership');

select ok(exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'creator_profiles' and policyname = 'creator_profiles_update_active_own' and qual like '%auth.uid%' and with_check like '%auth.uid%'), 'profile edits remain restricted to the active profile owner');

select ok(has_column_privilege('authenticated', 'public.creator_profiles', 'avatar_path', 'UPDATE'), 'active creator profile editor may update only the granted avatar path column');

select ok(not has_table_privilege('authenticated', 'public.creator_memberships', 'UPDATE'), 'creator profile editing does not grant membership or approval control');

select * from finish();
rollback;
