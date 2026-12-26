begin;
select plan(10);

select ok(exists (
  select 1 from storage.buckets
  where id = 'kp-product-media-public' and public = true
    and file_size_limit = 5242880
    and allowed_mime_types @> array['image/jpeg','image/png','image/webp','image/avif']
), 'published product photos use a public image-only bucket');

select ok(exists (
  select 1 from pg_policies
  where schemaname = 'storage' and tablename = 'objects'
    and policyname = 'kp_product_media_public_read'
    and roles @> array['anon']::name[]
), 'anonymous visitors can read published product photo copies');

select ok(exists (
  select 1 from pg_policies
  where schemaname = 'storage' and tablename = 'objects'
    and policyname = 'kp_product_media_public_admin_insert'
    and with_check like '%is_platform_admin%'
), 'only platform administrators can create public product photo copies');

select ok(exists (
  select 1 from pg_trigger
  where tgname = 'products_require_public_image_before_publish'
    and not tgisinternal
), 'product publication is guarded by a database trigger');

select ok((select pg_get_triggerdef(oid) like '%INSERT%' from pg_trigger where tgname = 'products_require_public_image_before_publish'),
  'the photo publication gate also covers direct published inserts');

select ok(not has_function_privilege('anon', 'private.require_public_product_image_before_publish()', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.require_public_product_image_before_publish()', 'EXECUTE'),
  'publication guard is not directly executable by browser roles');

select ok((select prosecdef from pg_proc
  where oid = 'private.require_public_product_image_before_publish()'::regprocedure),
  'publication image guard runs as a security definer');

select ok(position('is_primary' in pg_get_functiondef(
  'private.require_public_product_image_before_publish()'::regprocedure
)) > 0 and position('kp-product-media-public' in pg_get_functiondef(
  'private.require_public_product_image_before_publish()'::regprocedure
)) > 0, 'publication requires a primary image copy in the public bucket');

select ok(exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'creator_profiles' and column_name = 'cover_path'),
  'creator profiles support a public cover image path');

select ok(has_column_privilege('authenticated', 'public.creator_profiles', 'cover_path', 'UPDATE'),
  'authenticated profile owners have the column grant needed to update cover images');

select * from finish();
rollback;
