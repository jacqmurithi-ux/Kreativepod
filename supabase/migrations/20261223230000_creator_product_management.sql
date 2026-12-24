-- Creator product editing, variants, inventory and private media.
-- No operation in this migration publishes a product or enables checkout.

-- Existing products remain editable only while draft or pending review.
drop policy products_creator_update on public.products;
create policy products_creator_update
  on public.products for update to authenticated
  using (
    (select auth.uid()) = creator_id
    and (select private.is_active_creator(creator_id))
    and status in ('draft', 'pending_review')
  )
  with check (
    (select auth.uid()) = creator_id
    and (select private.is_active_creator(creator_id))
    and status in ('draft', 'pending_review')
    and is_featured = false
  );

-- Variants can be removed only while their parent product is editable.
create policy product_variants_creator_delete
  on public.product_variants for delete to authenticated
  using (exists (
    select 1 from public.products p
    where p.id = product_id
      and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
      and p.status in ('draft', 'pending_review')
  ));
grant delete on public.product_variants to authenticated;

-- Product media rows can be managed only for editable products.
drop policy product_media_creator_update on public.product_media;
create policy product_media_creator_update
  on public.product_media for update to authenticated
  using (exists (
    select 1 from public.products p
    where p.id = product_id
      and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
      and p.status in ('draft', 'pending_review')
  ))
  with check (exists (
    select 1 from public.products p
    where p.id = product_id
      and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
      and p.status in ('draft', 'pending_review')
  ));

create policy product_media_creator_delete
  on public.product_media for delete to authenticated
  using (exists (
    select 1 from public.products p
    where p.id = product_id
      and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
      and p.status in ('draft', 'pending_review')
  ));
grant delete on public.product_media to authenticated;

-- Private bucket: unpublished product artwork is never world-readable.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'kp-product-media',
  'kp-product-media',
  false,
  5242880,
  array['image/jpeg', 'image/png', 'image/webp', 'image/avif']
)
on conflict (id) do update
set public = false,
    file_size_limit = 5242880,
    allowed_mime_types = excluded.allowed_mime_types;

-- Paths are <creator-user-id>/<product-id>/<unique-file-name>.
-- Storage policies independently verify the parent product and active membership.
create policy kp_product_media_read_own
  on storage.objects for select to authenticated
  using (
    bucket_id = 'kp-product-media'
    and (
      (select private.is_platform_admin())
      or exists (
        select 1 from public.products p
        where (storage.foldername(objects.name))[1] = (select auth.uid())::text
          and p.id::text = (storage.foldername(objects.name))[2]
          and p.creator_id = (select auth.uid())
          and (select private.is_active_creator(p.creator_id))
      )
    )
  );

create policy kp_product_media_upload_own
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'kp-product-media'
    and (storage.foldername(objects.name))[1] = (select auth.uid())::text
    and exists (
      select 1 from public.products p
      where p.id::text = (storage.foldername(objects.name))[2]
        and p.creator_id = (select auth.uid())
        and (select private.is_active_creator(p.creator_id))
        and p.status in ('draft', 'pending_review')
    )
  );

-- UPDATE is intentionally scoped to the same creator/product path. Supabase Storage
-- requires SELECT and UPDATE policies for client-side upsert/replacement operations.
create policy kp_product_media_update_own
  on storage.objects for update to authenticated
  using (
    bucket_id = 'kp-product-media'
    and (storage.foldername(objects.name))[1] = (select auth.uid())::text
    and exists (
      select 1 from public.products p
      where p.id::text = (storage.foldername(objects.name))[2]
        and p.creator_id = (select auth.uid())
        and (select private.is_active_creator(p.creator_id))
        and p.status in ('draft', 'pending_review')
    )
  )
  with check (
    bucket_id = 'kp-product-media'
    and (storage.foldername(objects.name))[1] = (select auth.uid())::text
    and exists (
      select 1 from public.products p
      where p.id::text = (storage.foldername(objects.name))[2]
        and p.creator_id = (select auth.uid())
        and (select private.is_active_creator(p.creator_id))
        and p.status in ('draft', 'pending_review')
    )
  );

create policy kp_product_media_delete_own
  on storage.objects for delete to authenticated
  using (
    bucket_id = 'kp-product-media'
    and (storage.foldername(objects.name))[1] = (select auth.uid())::text
    and exists (
      select 1 from public.products p
      where p.id::text = (storage.foldername(objects.name))[2]
        and p.creator_id = (select auth.uid())
        and (select private.is_active_creator(p.creator_id))
        and p.status in ('draft', 'pending_review')
    )
  );

comment on table public.product_variants is
  'Creator-managed variants for draft and pending-review products. No storefront publication or checkout is enabled.';
comment on table public.inventory is
  'Creator-managed on-hand stock for editable products. Reserved stock is controlled only by future server-side order workflows.';
comment on table public.product_media is
  'Media metadata for private product artwork; Storage objects remain in the private kp-product-media bucket until a future reviewed publication workflow.';
