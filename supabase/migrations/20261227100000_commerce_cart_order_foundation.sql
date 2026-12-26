-- KREATIVE POD commerce wave 1: customer carts and immutable order headers.
-- This migration creates no payment, fulfilment, ledger, earning or payout capability.
-- Guest credentials are represented only by a hash; guest access is server-mediated.

begin;

-- Candidate keys required by later tenant-consistent composite foreign keys.
-- The leading id is already a primary key; these indexes make the referenced
-- composite identities explicit without changing existing catalogue rows.
create unique index if not exists product_variants_id_product_id_uq
  on public.product_variants (id, product_id);
create unique index if not exists products_id_creator_id_uq
  on public.products (id, creator_id);

create table public.kp_carts (
  id uuid primary key default gen_random_uuid(),
  customer_user_id uuid null references auth.users(id) on delete set null,
  guest_token_hash bytea null,
  currency char(3) not null default 'KES' check (currency = 'KES'),
  status text not null default 'active'
    check (status in ('active','converted','abandoned','expired')),
  expires_at timestamptz not null default (now() + interval '30 days'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint kp_carts_identity_xor check (
    (customer_user_id is not null and guest_token_hash is null)
    or (customer_user_id is null and guest_token_hash is not null
        and octet_length(guest_token_hash) = 32)
  )
);
create unique index kp_carts_one_active_user_uq
  on public.kp_carts(customer_user_id)
  where customer_user_id is not null and status = 'active';
create unique index kp_carts_one_active_guest_uq
  on public.kp_carts(guest_token_hash)
  where guest_token_hash is not null and status = 'active';
create index kp_carts_expiry_idx on public.kp_carts(status, expires_at);

create table public.kp_cart_items (
  id uuid primary key default gen_random_uuid(),
  cart_id uuid not null references public.kp_carts(id) on delete cascade,
  product_id uuid not null,
  variant_id uuid not null,
  quantity integer not null check (quantity between 1 and 100),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint kp_cart_items_variant_product_fk
    foreign key (variant_id, product_id)
    references public.product_variants(id, product_id) on delete restrict,
  constraint kp_cart_items_cart_variant_uq unique(cart_id, variant_id)
);
create index kp_cart_items_product_idx on public.kp_cart_items(product_id);

create table public.kp_orders (
  id uuid primary key default gen_random_uuid(),
  order_number text not null unique,
  customer_user_id uuid null references auth.users(id) on delete set null,
  guest_contact_name text null,
  guest_email text null,
  guest_phone text null,
  guest_access_secret_hash bytea null,
  currency char(3) not null check (currency = 'KES'),
  merchandise_subtotal_minor bigint not null check (merchandise_subtotal_minor >= 0),
  discount_total_minor bigint not null default 0 check (discount_total_minor >= 0),
  total_minor bigint generated always as
    (merchandise_subtotal_minor - discount_total_minor) stored,
  delivery_method text not null check (delivery_method in ('pickup','delivery')),
  delivery_location_snapshot jsonb null,
  status text not null default 'pending_payment'
    check (status in ('pending_payment','paid','failed','cancelled','expired')),
  payment_status text not null default 'unpaid'
    check (payment_status in ('unpaid','pending','paid','failed','reversed')),
  placed_at timestamptz null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint kp_orders_identity_xor check (
    (customer_user_id is not null
      and guest_contact_name is null and guest_email is null
      and guest_phone is null and guest_access_secret_hash is null)
    or
    (customer_user_id is null
      and guest_contact_name is not null
      and guest_email is not null
      and guest_access_secret_hash is not null
      and octet_length(guest_access_secret_hash) = 32)
  ),
  constraint kp_orders_total_nonnegative check (
    discount_total_minor <= merchandise_subtotal_minor
  ),
  constraint kp_orders_delivery_snapshot check (
    (delivery_method = 'delivery' and delivery_location_snapshot is not null
      and jsonb_typeof(delivery_location_snapshot) = 'object')
    or (delivery_method = 'pickup' and delivery_location_snapshot is null)
  )
);
create index kp_orders_customer_created_idx
  on public.kp_orders(customer_user_id, created_at desc)
  where customer_user_id is not null;
create index kp_orders_status_created_idx
  on public.kp_orders(status, created_at);

alter table public.kp_carts enable row level security;
alter table public.kp_cart_items enable row level security;
alter table public.kp_orders enable row level security;

create policy kp_carts_customer_read
  on public.kp_carts for select to authenticated
  using (customer_user_id = (select auth.uid()));
create policy kp_cart_items_customer_read
  on public.kp_cart_items for select to authenticated
  using (exists (
    select 1 from public.kp_carts c
    where c.id = cart_id and c.customer_user_id = (select auth.uid())
  ));
create policy kp_orders_customer_read
  on public.kp_orders for select to authenticated
  using (customer_user_id = (select auth.uid()));

revoke all on public.kp_carts, public.kp_cart_items, public.kp_orders
  from anon, authenticated;
grant select on public.kp_carts, public.kp_cart_items, public.kp_orders
  to authenticated;

comment on table public.kp_carts is
  'KREATIVE POD cart headers. Guest carts are accessed only through trusted server functions.';
comment on table public.kp_cart_items is
  'Cart selections only; checkout must revalidate catalogue status, variant, price and stock.';
comment on table public.kp_orders is
  'Order header snapshots. Client roles have read-only access; order creation is server-mediated.';

commit;
