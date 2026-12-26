-- KREATIVE POD commerce wave 2: order-item snapshots and reservation records.
-- No stock is reserved or consumed by this migration; all reservation writes remain
-- unavailable to browser roles until the separately reviewed transactional workflow.

begin;

create table public.kp_order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.kp_orders(id) on delete restrict,
  creator_id uuid not null references public.creator_memberships(user_id) on delete restrict,
  product_id uuid not null,
  variant_id uuid null,
  product_name_snapshot text not null check (char_length(product_name_snapshot) between 1 and 160),
  product_type_snapshot text not null check (product_type_snapshot in ('physical','digital')),
  sku_snapshot text null,
  variant_name_snapshot text not null,
  quantity integer not null check (quantity between 1 and 100),
  unit_price_minor bigint not null check (unit_price_minor >= 0),
  list_subtotal_minor bigint not null check (list_subtotal_minor >= 0),
  discount_minor bigint not null default 0 check (discount_minor >= 0),
  merchandise_total_minor bigint generated always as
    (list_subtotal_minor - discount_minor) stored,
  currency char(3) not null check (currency = 'KES'),
  discount_policy_id uuid null,
  created_at timestamptz not null default now(),
  constraint kp_order_items_product_creator_fk
    foreign key (product_id, creator_id)
    references public.products(id, creator_id) on delete restrict,
  constraint kp_order_items_variant_product_fk
    foreign key (variant_id, product_id)
    references public.product_variants(id, product_id) on delete restrict,
  constraint kp_order_items_snapshot_arithmetic check (
    list_subtotal_minor = unit_price_minor * quantity
    and discount_minor <= list_subtotal_minor
  ),
  constraint kp_order_items_id_creator_uq unique(id, creator_id),
  constraint kp_order_items_id_order_uq unique(id, order_id),
  constraint kp_order_items_id_variant_uq unique(id, variant_id),
  constraint kp_order_items_id_order_creator_uq unique(id, order_id, creator_id)
);
create index kp_order_items_order_idx on public.kp_order_items(order_id);
create index kp_order_items_creator_created_idx
  on public.kp_order_items(creator_id, created_at desc);
create index kp_order_items_product_idx on public.kp_order_items(product_id);

create table public.kp_inventory_reservations (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.kp_orders(id) on delete restrict,
  order_item_id uuid not null,
  variant_id uuid not null references public.product_variants(id) on delete restrict,
  quantity integer not null check (quantity > 0),
  status text not null default 'reserved'
    check (status in ('reserved','consumed','released','expired')),
  reserved_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '20 minutes'),
  consumed_at timestamptz null,
  released_at timestamptz null,
  release_reason text null,
  constraint kp_inventory_reservations_item_order_fk
    foreign key (order_item_id, order_id)
    references public.kp_order_items(id, order_id) on delete restrict,
  constraint kp_inventory_reservations_item_variant_fk
    foreign key (order_item_id, variant_id)
    references public.kp_order_items(id, variant_id) on delete restrict,
  constraint kp_inventory_reservations_expiry_check
    check (expires_at > reserved_at),
  constraint kp_inventory_reservations_terminal_timestamps check (
    (status <> 'consumed' or consumed_at is not null)
    and (status not in ('released','expired') or released_at is not null)
  )
);
create index kp_inventory_reservations_variant_status_expiry_idx
  on public.kp_inventory_reservations(variant_id, status, expires_at);
create index kp_inventory_reservations_order_idx
  on public.kp_inventory_reservations(order_id);
create unique index kp_inventory_reservations_one_live_item_uq
  on public.kp_inventory_reservations(order_item_id)
  where status = 'reserved';

alter table public.kp_order_items enable row level security;
alter table public.kp_inventory_reservations enable row level security;

create policy kp_order_items_customer_read
  on public.kp_order_items for select to authenticated
  using (exists (
    select 1 from public.kp_orders o
    where o.id = order_id and o.customer_user_id = (select auth.uid())
  ));
create policy kp_order_items_creator_read
  on public.kp_order_items for select to authenticated
  using (creator_id = (select auth.uid()));

-- Reservations are deliberately not directly readable or writable by customer,
-- creator, provider or anonymous roles. Safe summaries will be exposed later.
revoke all on public.kp_order_items, public.kp_inventory_reservations
  from anon, authenticated;
grant select on public.kp_order_items to authenticated;

comment on table public.kp_order_items is
  'Immutable paid-order product and price snapshots; composite FKs enforce creator and variant ownership.';
comment on table public.kp_inventory_reservations is
  'Twenty-minute reservation records. Mutation is reserved for a future locked server transaction; no client grants.';

commit;
