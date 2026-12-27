-- Focused, synthetic structural baseline derived from the read-only hosted
-- PostgreSQL 17.12 catalog inspection. No production data or secrets are included.
\set ON_ERROR_STOP on
create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;
create schema auth;
create schema extensions;
create extension if not exists pgcrypto with schema extensions;
create table auth.users(id uuid primary key);

create table public.kp_orders (
  id uuid primary key, order_number text not null unique,
  customer_user_id uuid null, guest_email text null,
  guest_access_secret_hash bytea null, currency char(3) not null,
  merchandise_subtotal_minor bigint not null default 0,
  discount_total_minor bigint not null default 0, delivery_fee_minor bigint not null default 0,
  total_minor bigint not null default 0, delivery_method text not null,
  delivery_location_snapshot jsonb null, status text not null,
  payment_status text not null, updated_at timestamptz not null default now()
);
create table public.kp_payment_attempts (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.kp_orders(id) on delete restrict,
  provider text not null check (provider in ('paystack','manual')),
  provider_reference text null,
  idempotency_key text not null unique,
  amount_minor bigint not null check (amount_minor > 0),
  currency char(3) not null check (currency='KES'),
  status text not null default 'created'
    check (status in ('created','pending','succeeded','failed','expired','reversed')),
  request_fingerprint text not null,
  provider_response jsonb not null default '{}'::jsonb,
  initiated_at timestamptz not null default now(),
  completed_at timestamptz null, created_at timestamptz not null default now(),
  constraint kp_payment_attempts_id_order_uq unique(id,order_id),
  constraint kp_payment_attempts_completed_check check (
    (status in ('succeeded','failed','expired','reversed') and completed_at is not null)
    or (status in ('created','pending') and completed_at is null))
);
create unique index kp_payment_attempts_provider_reference_uq
  on public.kp_payment_attempts(provider,provider_reference) where provider_reference is not null;
create unique index kp_payment_attempts_one_active_order_uq
  on public.kp_payment_attempts(order_id) where status in ('created','pending');
create index kp_payment_attempts_order_created_idx
  on public.kp_payment_attempts(order_id,created_at desc);
create index kp_payment_attempts_status_created_idx
  on public.kp_payment_attempts(status,created_at);
alter table public.kp_payment_attempts enable row level security;

create table public.kp_payment_webhook_events (
  id uuid primary key default gen_random_uuid(), provider text not null,
  provider_event_id text not null, provider_reference text null, event_type text not null,
  payload_hash text not null check(payload_hash ~ '^[0-9a-f]{64}$'),
  signature_valid boolean not null, received_at timestamptz not null default now(),
  processed_at timestamptz null,
  processing_status text not null default 'received'
    check(processing_status in ('received','processing','processed','failed','ignored')),
  failure_code text null, redacted_payload jsonb not null default '{}'::jsonb,
  constraint kp_payment_webhook_provider_event_uq unique(provider,provider_event_id)
);
create index kp_payment_webhook_reference_idx
  on public.kp_payment_webhook_events(provider_reference) where provider_reference is not null;
create index kp_payment_webhook_status_received_idx
  on public.kp_payment_webhook_events(processing_status,received_at);
alter table public.kp_payment_webhook_events enable row level security;

create table public.kp_inventory_reservations (
  id uuid primary key default gen_random_uuid(), order_id uuid not null references public.kp_orders(id),
  order_item_id uuid not null, variant_id uuid not null, quantity integer not null,
  status text not null default 'reserved', reserved_at timestamptz not null default now(),
  expires_at timestamptz not null default now()+interval '20 minutes',
  consumed_at timestamptz null, released_at timestamptz null, release_reason text null
);
create table public.inventory (
  variant_id uuid primary key, quantity_on_hand integer not null default 0,
  quantity_reserved integer not null default 0, updated_at timestamptz not null default now()
);
create table public.kp_commerce_audit_events (
  id uuid primary key default gen_random_uuid(), actor_user_id uuid null,
  actor_type text not null, action text not null, resource_type text not null,
  resource_id uuid not null, creator_id uuid null, request_id uuid not null,
  before_snapshot jsonb null, after_snapshot jsonb null, reason text null,
  created_at timestamptz not null default now()
);
create table public.kp_outbox_events (
  id uuid primary key default gen_random_uuid(), aggregate_type text not null,
  aggregate_id uuid not null, event_type text not null, payload jsonb not null,
  dedupe_key text null unique, status text not null default 'pending',
  attempt_count integer not null default 0, available_at timestamptz not null default now(),
  locked_at timestamptz null, delivered_at timestamptz null,
  last_error text null, created_at timestamptz not null default now()
);
