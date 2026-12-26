-- Audited, narrowly scoped publication of existing primary product media.
-- Source objects remain in the private bucket; this table records only publication copies.
create table if not exists public.kp_product_media_publication_audit (
  id bigint generated always as identity primary key,
  actor_user_id uuid not null references auth.users(id),
  product_id uuid not null references public.products(id),
  source_bucket text not null check (source_bucket = 'kp-product-media'),
  source_path text not null,
  destination_bucket text not null check (destination_bucket = 'kp-product-media-public'),
  destination_path text not null,
  content_type text not null check (content_type in ('image/jpeg','image/png','image/webp','image/avif')),
  byte_size bigint not null check (byte_size between 1 and 5242880),
  sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  outcome text not null check (outcome in ('copied','already_present','failed')),
  error_code text,
  created_at timestamptz not null default now()
);

create index if not exists kp_product_media_publication_audit_product_idx
  on public.kp_product_media_publication_audit(product_id, created_at desc);

alter table public.kp_product_media_publication_audit enable row level security;
revoke all on public.kp_product_media_publication_audit from public, anon, authenticated;
grant all on public.kp_product_media_publication_audit to service_role;

comment on table public.kp_product_media_publication_audit is
  'Service-role-only audit trail for admin-authorized copies from private product media into the public publication bucket. Private originals are never moved or deleted.';
