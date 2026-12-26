-- KREATIVE POD commerce wave 3: payment evidence and idempotency custody.
-- These are dormant records only. No provider calls, webhook endpoint, checkout RPC,
-- payment status transition, or ledger posting is enabled by this migration.

begin;

create table public.kp_payment_attempts (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.kp_orders(id) on delete restrict,
  provider text not null check (provider in ('paystack','manual')),
  provider_reference text null,
  idempotency_key text not null unique,
  amount_minor bigint not null check (amount_minor > 0),
  currency char(3) not null check (currency = 'KES'),
  status text not null default 'created'
    check (status in ('created','pending','succeeded','failed','expired','reversed')),
  request_fingerprint text not null,
  provider_response jsonb not null default '{}'::jsonb
    check (jsonb_typeof(provider_response) = 'object'),
  initiated_at timestamptz not null default now(),
  completed_at timestamptz null,
  created_at timestamptz not null default now(),
  constraint kp_payment_attempts_id_order_uq unique(id, order_id),
  constraint kp_payment_attempts_completed_check check (
    (status in ('succeeded','failed','expired','reversed') and completed_at is not null)
    or (status in ('created','pending') and completed_at is null)
  )
);
create unique index kp_payment_attempts_provider_reference_uq
  on public.kp_payment_attempts(provider, provider_reference)
  where provider_reference is not null;
create unique index kp_payment_attempts_one_active_order_uq
  on public.kp_payment_attempts(order_id)
  where status in ('created','pending');
create index kp_payment_attempts_order_created_idx
  on public.kp_payment_attempts(order_id, created_at desc);
create index kp_payment_attempts_status_created_idx
  on public.kp_payment_attempts(status, created_at);

create table public.kp_payment_webhook_events (
  id uuid primary key default gen_random_uuid(),
  provider text not null,
  provider_event_id text not null,
  provider_reference text null,
  event_type text not null,
  payload_hash text not null check (payload_hash ~ '^[0-9a-f]{64}$'),
  signature_valid boolean not null,
  received_at timestamptz not null default now(),
  processed_at timestamptz null,
  processing_status text not null default 'received'
    check (processing_status in ('received','processing','processed','failed','ignored')),
  failure_code text null,
  redacted_payload jsonb not null default '{}'::jsonb
    check (jsonb_typeof(redacted_payload) = 'object'),
  constraint kp_payment_webhook_provider_event_uq unique(provider, provider_event_id)
);
create index kp_payment_webhook_reference_idx
  on public.kp_payment_webhook_events(provider_reference)
  where provider_reference is not null;
create index kp_payment_webhook_status_received_idx
  on public.kp_payment_webhook_events(processing_status, received_at);

create table public.kp_idempotency_keys (
  id uuid primary key default gen_random_uuid(),
  scope text not null,
  key_hash text not null check (key_hash ~ '^[0-9a-f]{64}$'),
  actor_user_id uuid null references auth.users(id) on delete set null,
  request_hash text not null check (request_hash ~ '^[0-9a-f]{64}$'),
  resource_type text not null,
  resource_id uuid null,
  status text not null default 'processing'
    check (status in ('processing','completed','failed')),
  response_snapshot jsonb null
    check (response_snapshot is null or jsonb_typeof(response_snapshot) = 'object'),
  expires_at timestamptz not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint kp_idempotency_scope_key_uq unique(scope, key_hash),
  constraint kp_idempotency_completed_response_check check (
    status <> 'completed' or response_snapshot is not null
  )
);
create index kp_idempotency_resource_idx
  on public.kp_idempotency_keys(resource_type, resource_id);
create index kp_idempotency_expiry_idx
  on public.kp_idempotency_keys(expires_at);

alter table public.kp_payment_attempts enable row level security;
alter table public.kp_payment_webhook_events enable row level security;
alter table public.kp_idempotency_keys enable row level security;

revoke all on public.kp_payment_attempts, public.kp_payment_webhook_events,
  public.kp_idempotency_keys from anon, authenticated;

comment on table public.kp_payment_attempts is
  'Dormant payment-attempt evidence. No browser access or payment-provider workflow is enabled.';
comment on table public.kp_payment_webhook_events is
  'Append-only provider callback evidence; raw secrets must be redacted and payload hash retained.';
comment on table public.kp_idempotency_keys is
  'Hash-only idempotency registry for future trusted transactional commands; raw keys are never stored.';

commit;
