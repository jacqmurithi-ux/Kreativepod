-- Make failed publication attempts auditable without inventing file metadata.
alter table public.kp_product_media_publication_audit
  alter column content_type drop not null,
  alter column byte_size drop not null,
  alter column sha256 drop not null;

alter table public.kp_product_media_publication_audit
  drop constraint if exists kp_product_media_publication_audit_content_type_check,
  drop constraint if exists kp_product_media_publication_audit_byte_size_check,
  drop constraint if exists kp_product_media_publication_audit_sha256_check;

alter table public.kp_product_media_publication_audit
  add constraint kp_product_media_publication_audit_metadata_check check (
    (outcome = 'failed')
    or (
      content_type in ('image/jpeg','image/png','image/webp','image/avif')
      and byte_size between 1 and 5242880
      and sha256 ~ '^[0-9a-f]{64}$'
    )
  );
