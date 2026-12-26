-- KREATIVE POD commerce wave 9: payout records and actual processor-charge allocations.
-- Records only. No destination verification, payout transfer, charge allocation posting or ledger workflow.

begin;

create table public.kp_payout_destinations (
  id uuid primary key default gen_random_uuid(),
  creator_financial_account_id uuid not null,
  creator_id uuid not null references public.creator_memberships(user_id) on delete restrict,
  provider text not null check (provider in ('paystack','mobile_money','bank_transfer')),
  protected_destination_reference text not null
    check (char_length(protected_destination_reference) between 8 and 240),
  ownership_verified boolean not null default false,
  verified_at timestamptz null,
  status text not null default 'pending_verification'
    check (status in ('pending_verification','verified','suspended','retired')),
  is_default boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint kp_payout_destinations_account_creator_fk
    foreign key (creator_financial_account_id, creator_id)
    references public.kp_creator_financial_accounts(id, creator_id) on delete restrict,
  constraint kp_payout_destinations_id_account_creator_uq
    unique(id, creator_financial_account_id, creator_id),
  constraint kp_payout_destinations_verification_check check (
    (status = 'verified' and ownership_verified and verified_at is not null)
    or (status <> 'verified' and (not ownership_verified or verified_at is not null))
  ),
  constraint kp_payout_destinations_default_check check (
    not is_default or status = 'verified'
  ),
  constraint kp_payout_destinations_provider_ref_uq
    unique(provider, protected_destination_reference)
);
create unique index kp_payout_destinations_one_default_uq
  on public.kp_payout_destinations(creator_financial_account_id)
  where is_default and status = 'verified';
create index kp_payout_destinations_creator_status_idx
  on public.kp_payout_destinations(creator_id, status);

create table public.kp_payout_batches (
  id uuid primary key default gen_random_uuid(),
  schedule_date date not null,
  timezone text not null default 'Africa/Nairobi'
    check (timezone = 'Africa/Nairobi'),
  currency char(3) not null default 'KES' check (currency = 'KES'),
  status text not null default 'scheduled'
    check (status in ('scheduled','preparing','pending_approval','approved','processing','completed','failed','cancelled')),
  idempotency_key text not null unique,
  created_by uuid null references auth.users(id) on delete restrict,
  approved_by uuid null references auth.users(id) on delete restrict,
  approved_at timestamptz null,
  started_at timestamptz null,
  completed_at timestamptz null,
  created_at timestamptz not null default now(),
  constraint kp_payout_batches_schedule_currency_uq unique(schedule_date, currency),
  constraint kp_payout_batches_maker_checker check (
    approved_by is null or approved_by <> created_by
  ),
  constraint kp_payout_batches_approval_timestamp check (
    (status in ('approved','processing','completed') and approved_by is not null and approved_at is not null)
    or status not in ('approved','processing','completed')
  ),
  constraint kp_payout_batches_completion_timestamp check (
    (status = 'completed' and completed_at is not null)
    or (status <> 'completed' and completed_at is null)
  )
);
create index kp_payout_batches_status_schedule_idx
  on public.kp_payout_batches(status, schedule_date);

create table public.kp_payout_items (
  id uuid primary key default gen_random_uuid(),
  batch_id uuid not null references public.kp_payout_batches(id) on delete restrict,
  creator_financial_account_id uuid not null,
  creator_id uuid not null references public.creator_memberships(user_id) on delete restrict,
  destination_id uuid null,
  currency char(3) not null default 'KES' check (currency = 'KES'),
  eligible_payout_minor bigint not null check (eligible_payout_minor >= 0),
  provider_transfer_charge_minor bigint not null default 0 check (provider_transfer_charge_minor >= 0),
  creator_net_minor bigint generated always as
    (eligible_payout_minor - provider_transfer_charge_minor) stored,
  status text not null default 'draft'
    check (status in ('draft','pending_approval','approved','processing','paid','failed','held','cancelled','reversed')),
  provider_transfer_reference text null,
  idempotency_key text not null unique,
  ledger_transaction_id uuid null references public.kp_ledger_transactions(id) on delete restrict,
  created_at timestamptz not null default now(),
  paid_at timestamptz null,
  constraint kp_payout_items_account_creator_fk
    foreign key (creator_financial_account_id, creator_id)
    references public.kp_creator_financial_accounts(id, creator_id) on delete restrict,
  constraint kp_payout_items_destination_owner_fk
    foreign key (destination_id, creator_financial_account_id, creator_id)
    references public.kp_payout_destinations(id, creator_financial_account_id, creator_id) on delete restrict,
  constraint kp_payout_items_batch_account_uq unique(batch_id, creator_financial_account_id),
  constraint kp_payout_items_net_nonnegative check (
    provider_transfer_charge_minor <= eligible_payout_minor
  ),
  constraint kp_payout_items_paid_timestamp check (
    (status = 'paid' and paid_at is not null)
    or (status <> 'paid' and paid_at is null)
  )
);
create unique index kp_payout_items_provider_reference_uq
  on public.kp_payout_items(provider_transfer_reference)
  where provider_transfer_reference is not null;
create index kp_payout_items_creator_status_idx
  on public.kp_payout_items(creator_id, status);
create index kp_payout_items_batch_idx on public.kp_payout_items(batch_id);

create table public.kp_payout_events (
  id uuid primary key default gen_random_uuid(),
  payout_item_id uuid not null references public.kp_payout_items(id) on delete restrict,
  event_type text not null
    check (event_type in ('created','submitted','approved','attempted','succeeded','failed','held','retried','reversed','cancelled')),
  from_status text null,
  to_status text not null,
  actor_user_id uuid null references auth.users(id) on delete set null,
  provider_reference text null,
  reason_code text null,
  request_id uuid not null,
  created_at timestamptz not null default now(),
  constraint kp_payout_events_request_type_uq unique(request_id, event_type)
);
create index kp_payout_events_item_created_idx
  on public.kp_payout_events(payout_item_id, created_at);

create table public.kp_provider_charge_allocations (
  id uuid primary key default gen_random_uuid(),
  payment_attempt_id uuid not null,
  order_id uuid not null references public.kp_orders(id) on delete restrict,
  order_item_id uuid not null,
  creator_id uuid not null references public.creator_memberships(user_id) on delete restrict,
  currency char(3) not null default 'KES' check (currency = 'KES'),
  allocation_base_minor bigint not null check (allocation_base_minor >= 0),
  provider_charge_total_minor bigint not null check (provider_charge_total_minor >= 0),
  allocated_charge_minor bigint not null check (allocated_charge_minor >= 0),
  allocation_method text not null check (allocation_method = 'pro_rata_largest_remainder'),
  provider_charge_reference text null,
  ledger_transaction_id uuid not null references public.kp_ledger_transactions(id) on delete restrict,
  created_at timestamptz not null default now(),
  constraint kp_provider_charge_payment_order_fk
    foreign key (payment_attempt_id, order_id)
    references public.kp_payment_attempts(id, order_id) on delete restrict,
  constraint kp_provider_charge_item_order_creator_fk
    foreign key (order_item_id, order_id, creator_id)
    references public.kp_order_items(id, order_id, creator_id) on delete restrict,
  constraint kp_provider_charge_payment_item_uq unique(payment_attempt_id, order_item_id)
);
create index kp_provider_charge_creator_created_idx
  on public.kp_provider_charge_allocations(creator_id, created_at desc);
create index kp_provider_charge_payment_idx
  on public.kp_provider_charge_allocations(payment_attempt_id);

alter table public.kp_payout_destinations enable row level security;
alter table public.kp_payout_batches enable row level security;
alter table public.kp_payout_items enable row level security;
alter table public.kp_payout_events enable row level security;
alter table public.kp_provider_charge_allocations enable row level security;

create policy kp_payout_destinations_creator_read on public.kp_payout_destinations
  for select to authenticated using (creator_id = (select auth.uid()));
create policy kp_payout_batches_admin_read on public.kp_payout_batches
  for select to authenticated using ((select private.is_platform_admin()));
create policy kp_payout_items_creator_read on public.kp_payout_items
  for select to authenticated using (creator_id = (select auth.uid()));
create policy kp_payout_items_admin_read on public.kp_payout_items
  for select to authenticated using ((select private.is_platform_admin()));
create policy kp_payout_events_creator_read on public.kp_payout_events
  for select to authenticated using (exists (
    select 1 from public.kp_payout_items p
    where p.id = payout_item_id and p.creator_id = (select auth.uid())
  ));
create policy kp_payout_events_admin_read on public.kp_payout_events
  for select to authenticated using ((select private.is_platform_admin()));

revoke all on public.kp_payout_destinations, public.kp_payout_batches,
  public.kp_payout_items, public.kp_payout_events,
  public.kp_provider_charge_allocations from anon, authenticated;
grant select on public.kp_payout_batches, public.kp_payout_items,
  public.kp_payout_events to authenticated;
-- Payout destination references are protected credentials; expose masked metadata
-- only through a separately reviewed safe view, never through direct table SELECT.

comment on table public.kp_payout_destinations is
  'Protected payout destination references only; verification is performed by a privileged provider workflow.';
comment on table public.kp_payout_batches is
  'Africa/Nairobi scheduled payout batch records; maker-checker approval and transfer execution remain disabled.';
comment on table public.kp_payout_items is
  'Payout snapshots deduct only the separately recorded actual transfer charge; no 5% sales fee is recalculated here.';
comment on table public.kp_provider_charge_allocations is
  'Immutable pro-rata largest-remainder allocation of actual payment-processing charges; exact batch reconciliation is a privileged transaction invariant.';

commit;
