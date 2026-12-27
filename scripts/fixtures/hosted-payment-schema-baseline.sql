-- Focused synthetic schema baseline reconstructed from the repository's
-- commerce foundation migrations and read-only hosted catalog metadata.
-- No production rows, secrets, or hosted connections are used here.
\set ON_ERROR_STOP on

create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;
create schema auth;
create schema extensions;
create schema private;
create extension if not exists pgcrypto with schema extensions;

create table auth.users(id uuid primary key);
create or replace function auth.uid() returns uuid
language sql stable as $$ select null::uuid $$;

create table public.creator_memberships(user_id uuid primary key);
create table public.products(
  id uuid primary key,
  creator_id uuid not null references public.creator_memberships(user_id),
  status text not null default 'draft',
  unique(id,creator_id)
);
create table public.product_variants(
  id uuid primary key,
  product_id uuid not null references public.products(id),
  unique(id,product_id)
);

create or replace function private.is_platform_admin()
returns boolean language sql stable as $$ select false $$;
create or replace function private.is_active_creator(p_user_id uuid)
returns boolean language sql stable as $$ select exists (
  select 1 from public.creator_memberships where user_id=p_user_id
) $$;

-- Existing catalogue inventory table, matching the hosted catalog definition.
create table public.inventory(
  variant_id uuid primary key references public.product_variants(id) on delete cascade,
  quantity_on_hand integer not null default 0 check(quantity_on_hand>=0),
  quantity_reserved integer not null default 0,
  updated_at timestamptz not null default now(),
  constraint inventory_check check(quantity_reserved>=0 and quantity_reserved<=quantity_on_hand)
);
alter table public.inventory enable row level security;
create policy inventory_creator_manage on public.inventory
  for all to authenticated
  using (exists (
    select 1 from public.product_variants v join public.products p on p.id=v.product_id
    where v.id=inventory.variant_id and p.creator_id=auth.uid()
      and private.is_active_creator(p.creator_id) and p.status in ('draft','rejected')
  ))
  with check (exists (
    select 1 from public.product_variants v join public.products p on p.id=v.product_id
    where v.id=inventory.variant_id and p.creator_id=auth.uid()
      and private.is_active_creator(p.creator_id) and p.status in ('draft','rejected')
  ));
create policy inventory_read_with_product on public.inventory
  for select to anon,authenticated
  using (exists (
    select 1 from public.product_variants v join public.products p on p.id=v.product_id
    where v.id=inventory.variant_id and (
      (p.status='published' and private.is_active_creator(p.creator_id))
      or p.creator_id=auth.uid() or private.is_platform_admin()
    )
  ));

-- Reuse the same migration DDL that defines the hosted commerce tables.
\ir ../../supabase/migrations/20261227100000_commerce_cart_order_foundation.sql
\ir ../../supabase/migrations/20261227103000_commerce_order_items_reservations.sql
\ir ../../supabase/migrations/20261227110000_commerce_payment_evidence.sql
\ir ../../supabase/migrations/20261227113000_commerce_event_provider_roots.sql

-- The hosted order-item schema also has this later-added composite FK.
create table public.kp_creator_discount_policies(
  id uuid primary key,
  creator_id uuid not null references public.creator_memberships(user_id),
  unique(id,creator_id)
);
alter table public.kp_order_items
  add constraint kp_order_items_discount_policy_creator_fk
  foreign key(discount_policy_id,creator_id)
  references public.kp_creator_discount_policies(id,creator_id) on delete restrict;

-- Hosted audit visibility is administrator-only; no payment browser policies.
create policy kp_audit_admin_read on public.kp_commerce_audit_events
  for select to authenticated using ((select private.is_platform_admin()));
