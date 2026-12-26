-- Public product artwork is a separate publication copy.
-- Draft/review originals remain in the existing private kp-product-media bucket.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('kp-product-media-public', 'kp-product-media-public', true, 5242880,
  array['image/jpeg', 'image/png', 'image/webp', 'image/avif'])
on conflict (id) do update set public = true, file_size_limit = 5242880,
  allowed_mime_types = excluded.allowed_mime_types;

create policy kp_product_media_public_read
  on storage.objects for select to anon, authenticated
  using (bucket_id = 'kp-product-media-public');

create policy kp_product_media_public_admin_insert
  on storage.objects for insert to authenticated
  with check (bucket_id = 'kp-product-media-public' and (select private.is_platform_admin()));

create policy kp_product_media_public_admin_update
  on storage.objects for update to authenticated
  using (bucket_id = 'kp-product-media-public' and (select private.is_platform_admin()))
  with check (bucket_id = 'kp-product-media-public' and (select private.is_platform_admin()));

create policy kp_product_media_public_admin_delete
  on storage.objects for delete to authenticated
  using (bucket_id = 'kp-product-media-public' and (select private.is_platform_admin()));

-- A product cannot transition to published unless its primary image has been
-- copied into the public bucket. This keeps drafts and review artwork private.
create or replace function private.require_public_product_image_before_publish()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, storage, private
as $$
begin
  if new.status = 'published' then
    if tg_op = 'UPDATE' and old.status = 'published' then
      return new;
    end if;
    if not exists (
      select 1
      from public.product_media pm
      join storage.objects so
        on so.bucket_id = 'kp-product-media-public'
       and so.name = pm.storage_path
      where pm.product_id = new.id
        and pm.is_primary
    ) then
      raise exception 'A primary product photo must be published before the product can go live'
        using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;

revoke all on function private.require_public_product_image_before_publish() from public, anon, authenticated;

drop trigger if exists products_require_public_image_before_publish on public.products;
create trigger products_require_public_image_before_publish
  before insert or update of status on public.products
  for each row execute function private.require_public_product_image_before_publish();

alter table public.creator_profiles
  add column if not exists cover_path text;

grant update (cover_path) on public.creator_profiles to authenticated;

comment on column public.creator_profiles.cover_path is
  'Optional public creator profile cover image stored in kp-creator-avatars.';
