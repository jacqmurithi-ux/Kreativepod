-- KREATIVE POD commerce wave 6: private digital asset and entitlement custody.
-- No public bucket, entitlement grant RPC or signed-URL issuer is created here.

begin;

create table public.kp_digital_assets (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null,
  variant_id uuid null,
  creator_id uuid not null references public.creator_memberships(user_id) on delete restrict,
  storage_bucket text not null check (storage_bucket = 'kp-digital-assets-private'),
  storage_object_path text not null check (
    storage_object_path !~* '^https?://' and storage_object_path !~ '(^/|\\.\\.)'
  ),
  asset_version integer not null check (asset_version > 0),
  sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  content_type text not null check (char_length(content_type) between 1 and 160),
  byte_size bigint not null check (byte_size > 0),
  status text not null check (status in ('draft','active','superseded','quarantined','deleted')),
  uploaded_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint kp_digital_assets_product_creator_fk
    foreign key (product_id, creator_id)
    references public.products(id, creator_id) on delete restrict,
  constraint kp_digital_assets_variant_product_fk
    foreign key (variant_id, product_id)
    references public.product_variants(id, product_id) on delete restrict,
  constraint kp_digital_assets_bucket_path_uq unique(storage_bucket, storage_object_path),
  constraint kp_digital_assets_id_creator_uq unique(id, creator_id),
  constraint kp_digital_assets_product_variant_version_uq
    unique(product_id, variant_id, asset_version, id)
);
create index kp_digital_assets_creator_product_status_idx
  on public.kp_digital_assets(creator_id, product_id, status);
create unique index kp_digital_assets_one_active_product_level_uq
  on public.kp_digital_assets(product_id, asset_version)
  where variant_id is null and status = 'active';
create unique index kp_digital_assets_one_active_variant_uq
  on public.kp_digital_assets(variant_id, asset_version)
  where variant_id is not null and status = 'active';

create table public.kp_digital_entitlements (
  id uuid primary key default gen_random_uuid(),
  order_item_id uuid not null,
  digital_asset_id uuid not null,
  creator_id uuid not null references public.creator_memberships(user_id) on delete restrict,
  customer_user_id uuid null references auth.users(id) on delete set null,
  guest_access_secret_hash bytea null,
  status text not null check (status in ('pending','active','suspended','revoked','expired')),
  granted_at timestamptz null,
  expires_at timestamptz null,
  suspended_at timestamptz null,
  revoked_at timestamptz null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint kp_digital_entitlements_order_creator_fk
    foreign key (order_item_id, creator_id)
    references public.kp_order_items(id, creator_id) on delete restrict,
  constraint kp_digital_entitlements_asset_creator_fk
    foreign key (digital_asset_id, creator_id)
    references public.kp_digital_assets(id, creator_id) on delete restrict,
  constraint kp_digital_entitlements_identity_xor check (
    (customer_user_id is not null and guest_access_secret_hash is null)
    or (customer_user_id is null and guest_access_secret_hash is not null
        and octet_length(guest_access_secret_hash) = 32)
  ),
  constraint kp_digital_entitlements_order_asset_uq unique(order_item_id, digital_asset_id),
  constraint kp_digital_entitlements_active_timestamp check (
    status <> 'active' or granted_at is not null
  )
);
create index kp_digital_entitlements_customer_status_idx
  on public.kp_digital_entitlements(customer_user_id, status, created_at desc)
  where customer_user_id is not null;
create index kp_digital_entitlements_creator_status_idx
  on public.kp_digital_entitlements(creator_id, status);
create index kp_digital_entitlements_expiry_idx
  on public.kp_digital_entitlements(expires_at) where expires_at is not null;

create table public.kp_digital_access_events (
  id uuid primary key default gen_random_uuid(),
  entitlement_id uuid not null references public.kp_digital_entitlements(id) on delete restrict,
  event_type text not null
    check (event_type in ('granted','download_authorized','download_denied','suspended','revoked','expired','restored')),
  actor_user_id uuid null references auth.users(id) on delete set null,
  request_id uuid not null,
  result text not null check (result in ('success','denied','error')),
  signed_url_expires_at timestamptz null,
  reason_code text null,
  created_at timestamptz not null default now(),
  constraint kp_digital_access_request_event_uq unique(request_id, event_type)
);
create index kp_digital_access_entitlement_created_idx
  on public.kp_digital_access_events(entitlement_id, created_at desc);
create index kp_digital_access_type_created_idx
  on public.kp_digital_access_events(event_type, created_at desc);

alter table public.kp_digital_assets enable row level security;
alter table public.kp_digital_entitlements enable row level security;
alter table public.kp_digital_access_events enable row level security;

create policy kp_digital_assets_creator_read on public.kp_digital_assets
  for select to authenticated using (
    creator_id = (select auth.uid())
    and exists (
      select 1 from public.products p
      where p.id = product_id and p.creator_id = (select auth.uid())
        and p.product_type = 'digital'
    )
  );
create policy kp_digital_assets_admin_read on public.kp_digital_assets
  for select to authenticated using ((select private.is_platform_admin()));

-- Entitlement rows contain guest credential hashes. No direct table SELECT is granted.
-- Access events are similarly restricted to trusted service workflows.

revoke all on public.kp_digital_assets, public.kp_digital_entitlements,
  public.kp_digital_access_events from anon, authenticated;
grant select on public.kp_digital_assets to authenticated;

comment on table public.kp_digital_assets is
  'Private digital asset metadata only; bytes belong in a private bucket and access is entitlement checked.';
comment on table public.kp_digital_entitlements is
  'Digital access grants. Guest credentials are hash-only; grants and transitions require trusted audited functions.';
comment on table public.kp_digital_access_events is
  'Append-only digital access evidence; never stores signed URLs or permanent download credentials.';

commit;
