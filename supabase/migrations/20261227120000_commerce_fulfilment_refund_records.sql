-- KREATIVE POD commerce wave 5: fulfilment grouping and refund allocation records.
-- These are custody records only. No dispatch, handoff or provider refund execution is enabled.

begin;

create table public.kp_fulfilments (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.kp_orders(id) on delete restrict,
  creator_id uuid not null references public.creator_memberships(user_id) on delete restrict,
  provider_id uuid null references public.kp_fulfilment_providers(id) on delete restrict,
  location_id uuid null references public.kp_fulfilment_locations(id) on delete restrict,
  delivery_method text not null check (delivery_method in ('pickup','delivery','digital')),
  status text not null default 'pending'
    check (status in ('pending','preparing','ready','dispatched','completed','cancelled','held')),
  customer_location_snapshot jsonb null
    check (customer_location_snapshot is null or jsonb_typeof(customer_location_snapshot) = 'object'),
  customer_instructions text null check (customer_instructions is null or char_length(customer_instructions) <= 2000),
  ready_at timestamptz null,
  completed_at timestamptz null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint kp_fulfilments_delivery_snapshot_check check (
    (delivery_method = 'delivery' and customer_location_snapshot is not null)
    or delivery_method <> 'delivery'
  ),
  constraint kp_fulfilments_id_order_creator_uq unique(id, order_id, creator_id)
);
create index kp_fulfilments_order_idx on public.kp_fulfilments(order_id);
create index kp_fulfilments_creator_status_idx
  on public.kp_fulfilments(creator_id, status, created_at desc);
create index kp_fulfilments_provider_status_idx
  on public.kp_fulfilments(provider_id, status) where provider_id is not null;

create table public.kp_fulfilment_items (
  id uuid primary key default gen_random_uuid(),
  fulfilment_id uuid not null,
  order_item_id uuid not null,
  order_id uuid not null,
  creator_id uuid not null references public.creator_memberships(user_id) on delete restrict,
  quantity integer not null check (quantity > 0),
  status text not null default 'pending'
    check (status in ('pending','preparing','ready','dispatched','completed','cancelled','held')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint kp_fulfilment_items_fulfilment_owner_fk
    foreign key (fulfilment_id, order_id, creator_id)
    references public.kp_fulfilments(id, order_id, creator_id) on delete restrict,
  constraint kp_fulfilment_items_order_item_owner_fk
    foreign key (order_item_id, order_id, creator_id)
    references public.kp_order_items(id, order_id, creator_id) on delete restrict,
  constraint kp_fulfilment_items_fulfilment_order_item_uq unique(fulfilment_id, order_item_id),
  constraint kp_fulfilment_items_id_fulfilment_uq unique(id, fulfilment_id),
  constraint kp_fulfilment_items_id_order_item_uq unique(id, order_item_id),
  constraint kp_fulfilment_items_id_order_creator_uq unique(id, order_id, creator_id)
);
create index kp_fulfilment_items_order_item_idx on public.kp_fulfilment_items(order_item_id);

create table public.kp_refunds (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.kp_orders(id) on delete restrict,
  payment_attempt_id uuid not null,
  provider_refund_reference text null,
  idempotency_key text not null unique,
  amount_minor bigint not null check (amount_minor > 0),
  currency char(3) not null check (currency = 'KES'),
  reason_code text not null check (char_length(reason_code) between 1 and 80),
  status text not null default 'requested'
    check (status in ('requested','approved','processing','succeeded','failed','cancelled')),
  requested_by uuid not null references auth.users(id) on delete restrict,
  approved_by uuid null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  completed_at timestamptz null,
  constraint kp_refunds_payment_order_fk
    foreign key (payment_attempt_id, order_id)
    references public.kp_payment_attempts(id, order_id) on delete restrict,
  constraint kp_refunds_id_order_uq unique(id, order_id),
  constraint kp_refunds_completed_check check (
    (status in ('succeeded','failed','cancelled') and completed_at is not null)
    or (status in ('requested','approved','processing') and completed_at is null)
  ),
  constraint kp_refunds_approval_separation check (
    approved_by is null or approved_by <> requested_by
  )
);
create unique index kp_refunds_provider_reference_uq
  on public.kp_refunds(provider_refund_reference)
  where provider_refund_reference is not null;
create index kp_refunds_order_created_idx on public.kp_refunds(order_id, created_at desc);
create index kp_refunds_status_created_idx on public.kp_refunds(status, created_at);

create table public.kp_refund_items (
  id uuid primary key default gen_random_uuid(),
  refund_id uuid not null,
  order_item_id uuid not null,
  order_id uuid not null,
  quantity integer not null check (quantity > 0),
  amount_minor bigint not null check (amount_minor > 0),
  currency char(3) not null check (currency = 'KES'),
  created_at timestamptz not null default now(),
  constraint kp_refund_items_refund_order_fk
    foreign key (refund_id, order_id)
    references public.kp_refunds(id, order_id) on delete restrict,
  constraint kp_refund_items_order_item_order_fk
    foreign key (order_item_id, order_id)
    references public.kp_order_items(id, order_id) on delete restrict,
  constraint kp_refund_items_refund_item_uq unique(refund_id, order_item_id)
);
create index kp_refund_items_order_item_idx on public.kp_refund_items(order_item_id);

alter table public.kp_fulfilments enable row level security;
alter table public.kp_fulfilment_items enable row level security;
alter table public.kp_refunds enable row level security;
alter table public.kp_refund_items enable row level security;

create policy kp_fulfilments_customer_read on public.kp_fulfilments
  for select to authenticated using (exists (
    select 1 from public.kp_orders o
    where o.id = order_id and o.customer_user_id = (select auth.uid())
  ));
create policy kp_fulfilments_creator_read on public.kp_fulfilments
  for select to authenticated using (creator_id = (select auth.uid()));
create policy kp_fulfilments_admin_read on public.kp_fulfilments
  for select to authenticated using ((select private.is_platform_admin()));
create policy kp_fulfilments_provider_staff_read on public.kp_fulfilments
  for select to authenticated using (exists (
    select 1 from public.kp_provider_staff_memberships m
    where m.provider_id = kp_fulfilments.provider_id
      and m.user_id = (select auth.uid()) and m.status = 'active'
  ));
create policy kp_fulfilment_items_customer_read on public.kp_fulfilment_items
  for select to authenticated using (exists (
    select 1 from public.kp_orders o
    where o.id = order_id and o.customer_user_id = (select auth.uid())
  ));
create policy kp_fulfilment_items_creator_read on public.kp_fulfilment_items
  for select to authenticated using (creator_id = (select auth.uid()));
create policy kp_fulfilment_items_provider_staff_read on public.kp_fulfilment_items
  for select to authenticated using (exists (
    select 1 from public.kp_fulfilments f
    join public.kp_provider_staff_memberships m on m.provider_id = f.provider_id
    where f.id = kp_fulfilment_items.fulfilment_id
      and m.user_id = (select auth.uid()) and m.status = 'active'
  ));
create policy kp_refunds_admin_read on public.kp_refunds
  for select to authenticated using ((select private.is_platform_admin()));
create policy kp_refund_items_admin_read on public.kp_refund_items
  for select to authenticated using ((select private.is_platform_admin()));
create policy kp_refund_items_creator_read on public.kp_refund_items
  for select to authenticated using (exists (
    select 1 from public.kp_order_items oi
    where oi.id = kp_refund_items.order_item_id and oi.creator_id = (select auth.uid())
  ));

revoke all on public.kp_fulfilments, public.kp_fulfilment_items,
  public.kp_refunds, public.kp_refund_items from anon, authenticated;
grant select on public.kp_fulfilments, public.kp_fulfilment_items,
  public.kp_refunds, public.kp_refund_items to authenticated;

comment on table public.kp_fulfilments is
  'Per-creator and delivery-mode fulfilment group; state changes are reserved for trusted workflow functions.';
comment on table public.kp_refunds is
  'Refund request and approval custody only. Cumulative refund validation and provider execution are not enabled.';
comment on table public.kp_refund_items is
  'Order-item refund allocations; allocation sums and refundable balance are validated by the future refund transaction.';

commit;
