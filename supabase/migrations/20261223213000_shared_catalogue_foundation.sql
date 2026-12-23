-- KREATIVE POD shared catalogue foundation.
-- Every creator's products live in the same public catalogue.

create table public.categories (
  id uuid primary key default gen_random_uuid(),
  parent_id uuid references public.categories (id) on delete set null,
  name text not null check (char_length(name) between 1 and 80),
  slug text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  sort_order integer not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.products (
  id uuid primary key default gen_random_uuid(),
  creator_id uuid not null references public.creator_memberships (user_id) on delete restrict,
  category_id uuid references public.categories (id) on delete set null,
  slug text not null check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  name text not null check (char_length(name) between 1 and 160),
  description text not null default '' check (char_length(description) <= 10000),
  product_type text not null check (product_type in ('physical', 'digital')),
  status text not null default 'draft' check (status in ('draft', 'pending_review', 'published', 'rejected', 'archived')),
  currency char(3) not null default 'KES' check (currency ~ '^[A-Z]{3}$'),
  base_price_minor bigint not null check (base_price_minor >= 0),
  compare_at_price_minor bigint check (compare_at_price_minor is null or compare_at_price_minor >= base_price_minor),
  is_featured boolean not null default false,
  published_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (creator_id, slug),
  constraint products_published_timestamp_check check (status <> 'published' or published_at is not null)
);

create index products_public_catalogue_idx
  on public.products (category_id, published_at desc)
  where status = 'published';
create index products_creator_management_idx
  on public.products (creator_id, status, updated_at desc);

create table public.product_variants (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products (id) on delete cascade,
  sku text,
  name text not null default 'Default' check (char_length(name) between 1 and 100),
  price_minor bigint not null check (price_minor >= 0),
  attributes jsonb not null default '{}'::jsonb check (jsonb_typeof(attributes) = 'object'),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (product_id, sku)
);
create index product_variants_product_idx on public.product_variants (product_id);

create table public.inventory (
  variant_id uuid primary key references public.product_variants (id) on delete cascade,
  quantity_on_hand integer not null default 0 check (quantity_on_hand >= 0),
  quantity_reserved integer not null default 0 check (quantity_reserved >= 0 and quantity_reserved <= quantity_on_hand),
  updated_at timestamptz not null default now()
);

create table public.product_media (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products (id) on delete cascade,
  storage_path text not null unique,
  alt_text text not null default '' check (char_length(alt_text) <= 250),
  sort_order integer not null default 0,
  is_primary boolean not null default false,
  created_at timestamptz not null default now()
);
create unique index product_media_one_primary_per_product
  on public.product_media (product_id) where is_primary;
create index product_media_product_order_idx on public.product_media (product_id, sort_order);

alter table public.categories enable row level security;
alter table public.products enable row level security;
alter table public.product_variants enable row level security;
alter table public.inventory enable row level security;
alter table public.product_media enable row level security;

create policy categories_public_read_active
  on public.categories for select to anon, authenticated
  using (is_active or (select private.is_platform_admin()));

create policy products_public_read_published
  on public.products for select to anon, authenticated
  using (
    (status = 'published' and (select private.is_active_creator(creator_id)))
    or (select auth.uid()) = creator_id
    or (select private.is_platform_admin())
  );
create policy products_creator_insert
  on public.products for insert to authenticated
  with check (
    (select auth.uid()) = creator_id
    and (select private.is_active_creator(creator_id))
    and status in ('draft', 'pending_review')
    and is_featured = false
  );
create policy products_creator_update
  on public.products for update to authenticated
  using ((select auth.uid()) = creator_id and (select private.is_active_creator(creator_id)))
  with check (
    (select auth.uid()) = creator_id
    and (select private.is_active_creator(creator_id))
    and is_featured = false
  );

create policy product_variants_read_with_product
  on public.product_variants for select to anon, authenticated
  using (exists (
    select 1 from public.products p
    where p.id = product_id
      and ((p.status = 'published' and (select private.is_active_creator(p.creator_id))) or p.creator_id = (select auth.uid()) or (select private.is_platform_admin()))
  ));
create policy product_variants_creator_insert
  on public.product_variants for insert to authenticated
  with check (exists (
    select 1 from public.products p
    where p.id = product_id and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id)) and p.status in ('draft', 'pending_review')
  ));
create policy product_variants_creator_update
  on public.product_variants for update to authenticated
  using (exists (
    select 1 from public.products p
    where p.id = product_id and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id)) and p.status in ('draft', 'pending_review')
  ))
  with check (exists (
    select 1 from public.products p
    where p.id = product_id and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id)) and p.status in ('draft', 'pending_review')
  ));

create policy inventory_read_with_product
  on public.inventory for select to anon, authenticated
  using (exists (
    select 1 from public.product_variants v join public.products p on p.id = v.product_id
    where v.id = variant_id and ((p.status = 'published' and (select private.is_active_creator(p.creator_id))) or p.creator_id = (select auth.uid()) or (select private.is_platform_admin()))
  ));
create policy inventory_creator_manage
  on public.inventory for all to authenticated
  using (exists (
    select 1 from public.product_variants v join public.products p on p.id = v.product_id
    where v.id = variant_id and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id)) and p.status in ('draft', 'pending_review')
  ))
  with check (exists (
    select 1 from public.product_variants v join public.products p on p.id = v.product_id
    where v.id = variant_id and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id)) and p.status in ('draft', 'pending_review')
  ));

create policy product_media_read_with_product
  on public.product_media for select to anon, authenticated
  using (exists (
    select 1 from public.products p
    where p.id = product_id and ((p.status = 'published' and (select private.is_active_creator(p.creator_id))) or p.creator_id = (select auth.uid()) or (select private.is_platform_admin()))
  ));
create policy product_media_creator_insert
  on public.product_media for insert to authenticated
  with check (exists (
    select 1 from public.products p
    where p.id = product_id and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id)) and p.status in ('draft', 'pending_review')
  ));
create policy product_media_creator_update
  on public.product_media for update to authenticated
  using (exists (
    select 1 from public.products p
    where p.id = product_id and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
  ))
  with check (exists (
    select 1 from public.products p
    where p.id = product_id and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
  ));

revoke all on public.categories, public.products, public.product_variants, public.inventory, public.product_media from anon, authenticated;
grant select on public.categories, public.products, public.product_variants, public.inventory, public.product_media to anon, authenticated;
grant insert (creator_id, category_id, slug, name, description, product_type, currency, base_price_minor, compare_at_price_minor)
  on public.products to authenticated;
grant update (category_id, slug, name, description, product_type, currency, base_price_minor, compare_at_price_minor)
  on public.products to authenticated;
grant insert (product_id, sku, name, price_minor, attributes, is_active)
  on public.product_variants to authenticated;
grant update (sku, name, price_minor, attributes, is_active)
  on public.product_variants to authenticated;
grant insert (variant_id, quantity_on_hand)
  on public.inventory to authenticated;
grant update (quantity_on_hand)
  on public.inventory to authenticated;
grant insert (product_id, storage_path, alt_text, sort_order, is_primary)
  on public.product_media to authenticated;
grant update (alt_text, sort_order, is_primary)
  on public.product_media to authenticated;

comment on table public.products is
  'Shared marketplace catalogue: products from all approved creators are listed in one KREATIVE POD storefront.';
comment on column public.products.base_price_minor is
  'Price in the smallest currency unit; authoritative checkout prices must be re-read and validated server-side.';
comment on table public.inventory is
  'Creator-managed stock only for draft and pending-review products; order reservation/release will be server-side.';
