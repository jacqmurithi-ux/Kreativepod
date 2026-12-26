# KREATIVE POD — consolidated 44-table commerce schema baseline

**Status:** Authoritative consolidated 44-table review baseline; field definitions reconstructed where the earlier 37-table response was not fully recoverable. This file is the single source of truth for all 44 tables and the FK/index/RLS/lifecycle/test matrix.  
**Repository:** `jacqmurithi-ux/Kreativepod`; PR #14 merged at `8ed3bd1569ac711c8de601c35262824416b39fd5`. The 44-table reconciliation was merged by PR #15 at `036922de1fa9c09c36aa9f1722269e38e5bdba54`. This document is a review baseline, not an approved executable schema.  
**Scope:** Isolated KREATIVE POD project only.  
**Prohibited at this stage:** SQL migrations, hosted database writes, checkout/payment activation, fulfilment activation, earning postings, payout execution, merge, deployment or changes to Timau Union FC.

## 1. Provenance and confidence

The 37-table register below is recovered from the prior discussion. The earlier response beginning “Shared schema conventions” is not fully retrievable verbatim and later revisions contain conflicting fee and schema details. Accordingly:

- Table names and order are **recovered**.
- Field-level definitions below are **reconstructed proposals**, not quotations from the earlier response.
- Existing catalogue and identity integration is based on the inspected isolated-project migrations and catalog metadata.
- The seven later tables (38–44) are taken from the revenue/digital supplement, with corrections recorded below.
- Any unresolved cross-table business rule is explicitly marked as a review gate. No migration should be drafted until the baseline is approved.

## 2. Fixed architecture decisions

- One shared marketplace; creator products remain creator-owned.
- Guest checkout is supported. Guest credentials are cryptographically random; store only a hash. Collect full name, telephone, email and delivery location. Pickup does not require a delivery location.
- One customer order and one payment attempt for a mixed-creator cart; separate creator fulfilments.
- KES only initially; all amounts are integer minor units and currency is stored.
- Stock reservation is atomic for 20 minutes. Verified success consumes the reservation; failure/cancellation/expiry releases it. Late success requires a fresh stock check and controlled exception handling.
- Customer order total is merchandise subtotal less approved discount. Delivery charges are arranged outside the platform; no distance or delivery-fee calculation or delivery margin.
- Creators may apply discounts only within platform-approved limits. Applied price/discount/policy are snapshotted on the order item.
- Verified successful payment is the earning attribution trigger. The creator financial account is designed to reflect the credit after payment, but no earning posting is activated until earning/POD-cost policy and ledger controls are approved.
- POD production is quoted per job; creator approval is mandatory before production. Approved production cost is attributable to the relevant order item. MJ Tees Print Shop Timau is a potential production provider and pickup/fulfilment point; creators may also store goods at their own premises. Creator ownership is preserved; provider custody begins only on recorded receipt.
- Multiple provider staff accounts are individually authorized. Marketplace admins control invitations, activation, suspension, revocation and roles.
- Payouts are scheduled on the 15th and 30th in Africa/Nairobi time; February's second payout is on the last calendar day of February. Failed/held eligible amounts carry forward. Maker-checker approval; no creator approves their own payout.
- Commission is **disabled**; no separate commission is charged. The platform service charge is **5% of each creator's sale after the applicable approved POD production cost is deducted**. The base is the order-item sale after approved creator discount, less that item's approved POD cost (zero for non-POD items). Example: KSh 2,000 sale less KSh 800 approved POD cost = KSh 1,200 fee base; platform charge KSh 60. It is assessed once per paid order item, not at payout. No hidden second commission.
- Digital product fulfilment is included. Digital files are private; access is entitlement-checked and time-limited. Refund/dispute controls can suspend/revoke access.
- Subscriptions and paid promotion are future-only, not activated in this scope.
- Creators bear payment-processing and payout-transfer provider charges. Payment-processing charges are allocated across creator order items in proportion to each item's customer-paid merchandise amount after discounts, using deterministic largest-remainder rounding so allocations exactly equal the provider's actual charge. Record these charges separately from the 5% platform service charge and POD cost. Payout-transfer charges are separately itemized on payout items; no provider charge is hidden in the platform fee.

## 3. Existing schema integration — do not recreate

The isolated catalogue already has:

- `public.creator_memberships(user_id uuid primary key references auth.users on delete cascade, status text, approved_by uuid, approved_at, created_at)`; membership status is active/suspended and platform-controlled.
- `public.products(id uuid primary key, creator_id uuid not null references creator_memberships(user_id) on delete restrict, category_id uuid, slug, name, description, product_type, status, currency char(3), base_price_minor bigint, compare_at_price_minor bigint, is_featured, published_at, created_at, updated_at)`; unique (creator_id, slug). Product type physical/digital; status draft/pending_review/published/rejected/archived.
- `public.product_variants(id uuid primary key, product_id uuid not null references products(id) on delete cascade, sku, name, price_minor bigint, attributes jsonb, is_active, created_at)`; unique (product_id, sku).
- `public.inventory(variant_id uuid primary key references product_variants(id) on delete cascade, quantity_on_hand integer, quantity_reserved integer, updated_at)`; checks enforce on_hand >= 0 and 0 <= reserved <= on_hand.
- Existing RLS limits public product/variant visibility to published products of active creators. Creator catalogue management is owner/active-membership controlled and currently restricted by product lifecycle; creators cannot use ordinary client inventory policies to modify published-product inventory. Commerce stock operations must use narrowly privileged server transactions.
- Existing identity tables include `public.platform_admins`, `public.creator_profiles`, `public.creator_applications`, and `public.profiles`. Reuse them; do not duplicate identity or creator approval.
- Do not add cascade paths from products/variants into paid order, ledger, earning, refund or payout history. Commerce snapshots are authoritative for historical orders.

The catalogue foundation migration also defines categories and product_media. They are not included in the 43 commerce tables and remain outside this proposal.

## 4. Reconstructed base register (tables 1–37)

Conventions: UUID PKs default to `gen_random_uuid()`; timestamps are `timestamptz`; monetary fields are `bigint` minor units with explicit `char(3)` currency (initially KES); all tenant tables carry creator/account ownership directly or through a validated parent. RLS is enabled on every table. Browser clients receive read-only, row-scoped access where useful; writes occur only through narrow server-side functions/service-role transactions. Append-only financial/audit/event tables deny UPDATE/DELETE to application roles.

### 1. `kp_carts`
- Columns: `id uuid PK`, `customer_user_id uuid null FK auth.users ON DELETE SET NULL`, `guest_token_hash bytea null`, `currency char(3) not null default 'KES'`, `status text not null` (active, converted, abandoned, expired), `expires_at timestamptz`, `created_at`, `updated_at`.
- Invariant: exactly one cart identity mode (signed-in user OR guest hash); one active cart per user and one active guest cart per token hash (partial unique indexes).
- RLS: user reads own cart; guest has no direct table access; server validates guest token hash. No direct client writes.
- Lifecycle: active -> converted/abandoned/expired. Cart mutations and merge are server-validated.

### 2. `kp_cart_items`
- Columns: `id uuid PK`, `cart_id uuid FK kp_carts ON DELETE CASCADE`, `product_id uuid FK products ON DELETE RESTRICT`, `variant_id uuid FK product_variants ON DELETE RESTRICT`, `quantity integer > 0`, `created_at`, `updated_at`.
- Composite FK `(variant_id,product_id)` -> `public.product_variants(id,product_id) ON DELETE RESTRICT`, backed by candidate UNIQUE `(id,product_id)` on product_variants. Unique (cart_id, variant_id); index (product_id). Validate product remains purchasable.
- RLS: no direct guest access; signed-in owner may read; mutations through cart RPC. Lifecycle is cart-scoped; conversion snapshots items into order_items and never references cart rows as financial history.

### 3. `kp_orders`
- Columns: `id uuid PK`, `order_number text unique not null`, `customer_user_id uuid null FK auth.users SET NULL`, `guest_contact_name text`, `guest_email citext`, `guest_phone text`, `guest_access_secret_hash bytea`, `currency char(3) not null`, `merchandise_subtotal_minor bigint`, `discount_total_minor bigint`, `total_minor bigint`, `delivery_method text` (pickup/delivery), `delivery_location_snapshot jsonb null`, `status text`, `payment_status text`, `placed_at`, `created_at`, `updated_at`.
- Checks: KES only; all totals nonnegative; total = subtotal - discount; delivery location required only for delivery; one customer identity mode (user or verified guest contact/token).
- Indexes: unique order_number; (customer_user_id, created_at desc); (status, created_at).
- RLS: customer sees own order through safe view/RPC; guest via verified server flow; admins support access. No client writes.
- Lifecycle: pending_payment -> paid/failed/cancelled/expired; fulfilment status is tracked separately. One order can contain multiple creators.

### 4. `kp_order_items`
- Columns: `id uuid PK`, `order_id uuid FK kp_orders RESTRICT`, `creator_id uuid FK creator_memberships RESTRICT`, `product_id uuid not null`, `variant_id uuid null`, `product_name_snapshot text`, `product_type_snapshot text`, `sku_snapshot text null`, `variant_name_snapshot text`, `quantity integer > 0`, `unit_price_minor bigint`, `list_subtotal_minor bigint`, `discount_minor bigint`, `merchandise_total_minor bigint`, `currency char(3)`, `discount_policy_id uuid null FK kp_creator_discount_policies RESTRICT`, `created_at`.
- Required composite FKs: `(product_id,creator_id)` -> `public.products(id,creator_id) ON DELETE RESTRICT`; nullable `(variant_id,product_id)` -> `public.product_variants(id,product_id) ON DELETE RESTRICT` (MATCH SIMPLE; variant null only for a genuine product-level SKU); nullable `(discount_policy_id,creator_id)` -> `kp_creator_discount_policies(id,creator_id) ON DELETE RESTRICT` (MATCH SIMPLE). Add UNIQUE `(id,creator_id)`, `(id,order_id)`, `(id,variant_id)` and `(id,order_id,creator_id)` as supporting parent keys. `discount_policy_id` FK is deferred until Wave 8. Checks: monetary arithmetic reconciles; catalogue snapshots are immutable; never cascade-delete order history.
- Indexes: (order_id), (creator_id, created_at desc), (product_id).
- RLS: customer reads via own order; creator reads own item snapshots only; no direct writes.
- Immutable after order placement except audited correction/reversal records.

### 5. `kp_payment_attempts`
- Columns: `id uuid PK`, `order_id uuid FK kp_orders RESTRICT`, `provider text`, `provider_reference text null`, `idempotency_key text unique`, `amount_minor bigint`, `currency char(3)`, `status text` (created, pending, succeeded, failed, expired, reversed), `request_fingerprint text`, `provider_response jsonb` (redacted), `initiated_at`, `completed_at`, `created_at`.
- Unique provider/reference where non-null; index `(order_id,created_at desc)`, `(status,created_at)`; supporting UNIQUE `(id,order_id)` for composite order-consistency FKs.
- RLS: no direct client access; customer-safe status through order view/RPC; provider callbacks handled server-side.
- One active attempt per order unless an explicit retry policy allows a new attempt. Never trust client amount/currency.

### 6. `kp_payment_webhook_events`
- Columns: `id uuid PK`, `provider text`, `provider_event_id text`, `provider_reference text`, `event_type text`, `payload_hash text`, `signature_valid boolean`, `received_at`, `processed_at`, `processing_status text`, `failure_code text null`, `redacted_payload jsonb`.
- Unique (provider, provider_event_id); indexes (provider_reference), (processing_status, received_at).
- RLS: service/admin only; append-only payload evidence; secrets and sensitive payment credentials never stored.
- Verify signature, amount, currency, reference and order state before a single idempotent payment transition.

### 7. `kp_inventory_reservations`
- Columns: `id uuid PK`, `order_id uuid FK kp_orders RESTRICT`, `order_item_id uuid FK kp_order_items RESTRICT`, `variant_id uuid FK product_variants RESTRICT`, `quantity integer > 0`, `status text` (reserved, consumed, released, expired), `reserved_at`, `expires_at`, `consumed_at null`, `released_at null`, `release_reason text null`.
- Composite FKs `(order_item_id,order_id)` -> `kp_order_items(id,order_id) ON DELETE RESTRICT` and `(order_item_id,variant_id)` -> `kp_order_items(id,variant_id) ON DELETE RESTRICT`; both are non-null and must match the purchased item. Indexes (variant_id, status, expires_at), (order_id), unique active reservation per order item.
- RLS: no client writes; creator may see own stock movement through safe view; server only mutates.
- Reserve atomically against inventory in same transaction as order placement; 20-minute expiry; consume on verified success; release on failure/cancel/expiry. Late payment requires fresh stock validation and exception handling.

### 8. `kp_fulfilments`
- Columns: `id uuid PK`, `order_id uuid FK kp_orders RESTRICT`, `creator_id uuid FK creator_memberships RESTRICT`, `provider_id uuid null FK kp_fulfilment_providers RESTRICT`, `location_id uuid null FK kp_fulfilment_locations RESTRICT`, `delivery_method text` (pickup/delivery/digital), `status text`, `customer_location_snapshot jsonb null`, `customer_instructions text null`, `ready_at null`, `completed_at null`, `created_at`, `updated_at`.
- UNIQUE `(id,order_id,creator_id)` supports same-order/creator fulfilment-item FKs. Indexes (order_id), (creator_id, status, created_at), (provider_id, status).
- RLS: customer reads own fulfilment; creator reads own; assigned provider staff only assigned provider records; admin oversight. Writes via fulfilment functions.
- One order may have separate fulfilments per creator and delivery mode.

### 9. `kp_fulfilment_items`
- Columns: `id uuid PK`, `fulfilment_id uuid FK kp_fulfilments RESTRICT`, `order_item_id uuid FK kp_order_items RESTRICT`, `order_id uuid not null`, `creator_id uuid not null FK creator_memberships RESTRICT`, `quantity integer > 0`, `status text`, `created_at`, `updated_at`.
- Parent keys: `UNIQUE(id,order_id,creator_id)` on `kp_fulfilments` and `kp_order_items`; composite FKs `(fulfilment_id,order_id,creator_id)` -> fulfilments and `(order_item_id,order_id,creator_id)` -> order items, both ON DELETE RESTRICT. Unique (fulfilment_id, order_item_id); also UNIQUE `(id,fulfilment_id)` and `(id,order_item_id)` for typed handoff references; index (order_item_id).
- RLS inherited from parent fulfilment and creator ownership; no client writes.
- Supports partial quantity splits; item quantity cannot exceed unallocated order-item quantity across active fulfilments.

### 10. `kp_refunds`
- Columns: `id uuid PK`, `order_id uuid FK kp_orders RESTRICT`, `payment_attempt_id uuid FK kp_payment_attempts RESTRICT`, `provider_refund_reference text null`, `idempotency_key text unique`, `amount_minor bigint > 0`, `currency char(3)`, `reason_code text`, `status text` (requested, approved, processing, succeeded, failed, cancelled), `requested_by uuid not null FK auth.users ON DELETE RESTRICT`, `approved_by uuid null FK auth.users ON DELETE RESTRICT`, `created_at`, `completed_at null`.
- Composite FK `(payment_attempt_id,order_id)` -> `kp_payment_attempts(id,order_id) ON DELETE RESTRICT`; UNIQUE `(id,order_id)` supports refund-item consistency. Unique provider refund reference where present; indexes (order_id, created_at), (status, created_at).
- RLS: customer-safe refund status; creator only sees own item allocations; admin/finance controls approve; service executes provider call.
- Cumulative successful/pending refunds cannot exceed captured amount. Maker-checker for refund approval.

### 11. `kp_refund_items`
- Columns: `id uuid PK`, `refund_id uuid FK kp_refunds RESTRICT`, `order_item_id uuid FK kp_order_items RESTRICT`, `order_id uuid not null`, `quantity integer > 0`, `amount_minor bigint > 0`, `currency char(3)`, `created_at`.
- Composite FKs `(refund_id,order_id)` -> `kp_refunds(id,order_id)` and `(order_item_id,order_id)` -> `kp_order_items(id,order_id)`, both ON DELETE RESTRICT. Unique (refund_id, order_item_id); index (order_item_id).
- RLS inherited from refund/order ownership; no client writes.
- Allocation totals must equal refund amount and not exceed refundable balance for each item. Reversals use ledger entries, not deletion.

### 12. `kp_ledger_accounts`
- Columns: `id uuid PK`, `account_code text unique`, `name text`, `account_type text` (asset, liability, equity, revenue, expense), `currency char(3)`, `owner_creator_id uuid null FK creator_memberships RESTRICT`, `is_system boolean`, `status text`, `created_at`.
- Unique (owner_creator_id, account_code) with NULL-safe system-account strategy; index (account_type, currency).
- RLS: finance/admin read; creators see only account summaries for own account; no client writes.
- Chart of accounts is seeded/version-controlled only after finance approval. Accounts are never deleted once referenced.

### 13. `kp_ledger_transactions`
- Columns: `id uuid PK`, `transaction_type text`, `source_type text`, `source_id uuid`, `idempotency_key text unique`, `currency char(3)`, `status text` (posted, reversed), `effective_at timestamptz`, `posted_at timestamptz`, `reversal_of uuid null FK self RESTRICT`, `metadata jsonb`, `created_by uuid null FK auth.users ON DELETE SET NULL`, `created_at`.
- Indexes (source_type, source_id), (effective_at), (transaction_type, posted_at).
- RLS: finance/admin read; creators only safe own financial statements; insert via ledger posting function only.
- A transaction posts atomically with >=2 entries and balanced debits/credits per currency. Reversal is a new linked transaction.

### 14. `kp_ledger_entries`
- Columns: `id uuid PK`, `transaction_id uuid FK kp_ledger_transactions RESTRICT`, `account_id uuid FK kp_ledger_accounts RESTRICT`, `creator_id uuid null FK creator_memberships RESTRICT`, `side text` (debit/credit), `amount_minor bigint > 0`, `currency char(3)`, `memo text`, `created_at`.
- Indexes (transaction_id), (account_id, created_at), (creator_id, created_at).
- RLS: finance/admin read; creator sees own attributable entries; immutable; no client writes.
- Sum debits = sum credits per transaction and currency; ledger entries cannot be updated/deleted.

### 15. `kp_commission_policies`
- Columns: `id uuid PK`, `policy_key text`, `version integer`, `status text` (draft, approved, retired, disabled), `rate_basis_points integer`, `calculation_base text`, `currency char(3)`, `effective_from timestamptz`, `effective_to timestamptz null`, `created_by uuid not null FK auth.users ON DELETE RESTRICT`, `approved_by uuid null FK auth.users ON DELETE RESTRICT`, `approved_at null`, `created_at`.
- Unique (policy_key, version); prevent overlapping approved intervals.
- RLS: finance/admin only; creators may see explicit public summary if policy ever enabled; no client writes.
- Current decision: commission disabled. This table is retained for explicit future policy versioning; no commission row is active and no commission is charged; the 5% sales-based platform service charge is recorded separately.

### 16. `kp_commission_entries`
- Columns: `id uuid PK`, `order_item_id uuid FK kp_order_items RESTRICT`, `creator_id uuid FK creator_memberships RESTRICT`, `policy_id uuid FK kp_commission_policies RESTRICT`, `ledger_transaction_id uuid FK kp_ledger_transactions RESTRICT`, `base_minor bigint`, `rate_basis_points integer`, `commission_minor bigint`, `currency char(3)`, `status text` (pending, posted, reversed), `created_at`.
- Unique (order_item_id, policy_id); composite FK `(order_item_id,creator_id)` -> `kp_order_items(id,creator_id) ON DELETE RESTRICT`; indexes (creator_id, created_at), (ledger_transaction_id).
- RLS finance/admin only; append-only; no creator/client writes.
- Dormant while commission policy is disabled. Must not be used to implement the 5% sales-based platform service charge.

### 17. `kp_payout_destinations`
- Columns: `id uuid PK`, `creator_financial_account_id uuid FK kp_creator_financial_accounts RESTRICT`, `creator_id uuid not null FK creator_memberships RESTRICT`, `provider text`, `protected_destination_reference text`, `ownership_verified boolean`, `verified_at null`, `status text` (pending_verification, verified, suspended, retired), `is_default boolean`, `created_at`, `updated_at`.
- Composite FK `(creator_financial_account_id,creator_id)` -> `kp_creator_financial_accounts(id,creator_id) ON DELETE RESTRICT`; UNIQUE `(id,creator_financial_account_id,creator_id)` supports payout-item ownership. Unique (provider, protected_destination_reference); one default verified destination per creator account (partial unique index).
- RLS: creator can see masked destination metadata and request changes; only privileged provider verification functions set verified state; finance/admin oversight.
- Reverify destination changes; store provider reference only, never raw account credentials. A changed destination requires separate authorization.

### 18. `kp_payout_batches`
- Columns: `id uuid PK`, `schedule_date date`, `timezone text default 'Africa/Nairobi'`, `currency char(3)`, `status text` (scheduled, preparing, pending_approval, approved, processing, completed, failed, cancelled), `idempotency_key text unique`, `created_by uuid null FK auth.users ON DELETE RESTRICT`, `approved_by uuid null FK auth.users ON DELETE RESTRICT`, `approved_at null`, `started_at null`, `completed_at null`, `created_at`.
- Unique (schedule_date, currency); index (status, schedule_date).
- RLS finance/admin only; no creator writes.
- Batch snapshots eligible balances at schedule cutoff. 15th/30th schedule, February second date = last calendar day. Approval and execution separated.

### 19. `kp_payout_items`
- Columns: `id uuid PK`, `batch_id uuid FK kp_payout_batches RESTRICT`, `creator_financial_account_id uuid not null FK kp_creator_financial_accounts RESTRICT`, `creator_id uuid not null FK creator_memberships RESTRICT`, `destination_id uuid FK kp_payout_destinations RESTRICT`, `currency char(3)`, `eligible_payout_minor bigint`, `provider_transfer_charge_minor bigint default 0`, `creator_net_minor bigint`, `status text` (draft, pending_approval, approved, processing, paid, failed, held, cancelled, reversed), `provider_transfer_reference text null`, `idempotency_key text unique`, `ledger_transaction_id uuid null FK kp_ledger_transactions RESTRICT`, `created_at`, `paid_at null`.
- Composite FK `(creator_financial_account_id,creator_id)` -> `kp_creator_financial_accounts(id,creator_id) ON DELETE RESTRICT`; composite FK `(destination_id,creator_financial_account_id,creator_id)` -> `kp_payout_destinations(id,creator_financial_account_id,creator_id) ON DELETE RESTRICT` (destination_id is nullable only before destination selection; MATCH SIMPLE). Unique (batch_id, creator_financial_account_id); unique provider reference where non-null. Index (creator_id, status).
- RLS finance/admin; creator reads own payout statement; no client writes.
- The payout item snapshots eligible creator payable and any actual payout-transfer provider charge separately; enforce composite `(creator_financial_account_id,creator_id)` ownership. Creator net equals eligible_payout_minor minus provider_transfer_charge_minor. No 5% platform service fee is calculated at payout: the sales-based fee has already been assessed once per paid order item and is represented by kp_platform_fee_entries. Payout retries reuse the same transfer idempotency key and ledger posting.

### 20. `kp_idempotency_keys`
- Columns: `id uuid PK`, `scope text`, `key_hash text`, `actor_user_id uuid null FK auth.users ON DELETE SET NULL`, `request_hash text`, `resource_type text`, `resource_id uuid null`, `status text` (processing, completed, failed), `response_snapshot jsonb null`, `expires_at timestamptz`, `created_at`, `updated_at`.
- Unique (scope, key_hash); indexes (resource_type, resource_id), (expires_at).
- RLS service/admin only; raw idempotency secrets not stored. Mutations only in the transaction that owns the operation.
- Reuse with different request hash is rejected; retries return the recorded result.

### 21. `kp_outbox_events`
- Columns: `id uuid PK`, `aggregate_type text`, `aggregate_id uuid`, `event_type text`, `payload jsonb`, `status text` (pending, processing, delivered, failed, dead_letter), `attempt_count integer`, `available_at timestamptz`, `locked_at null`, `delivered_at null`, `last_error text null`, `created_at`.
- Index (status, available_at), (aggregate_type, aggregate_id); optional dedupe key unique.
- RLS service/admin only; append-only payload, status updates by worker function only.
- Insert in same transaction as business event; worker delivery is at-least-once and consumers idempotent.

### 22. `kp_commerce_audit_events`
- Columns: `id uuid PK`, `actor_user_id uuid null FK auth.users SET NULL`, `actor_type text`, `action text`, `resource_type text`, `resource_id uuid`, `creator_id uuid null FK creator_memberships RESTRICT`, `request_id uuid`, `before_snapshot jsonb null`, `after_snapshot jsonb null`, `reason text null`, `created_at`.
- Indexes (resource_type, resource_id, created_at), (creator_id, created_at), (actor_user_id, created_at).
- RLS finance/admin read; creator sees safe own events; insert only trusted functions; no update/delete.
- Every privileged state change, approval, hold, refund, payout and access change appends an event in the same transaction.

### 23. `kp_customer_addresses`
- Columns: `id uuid PK`, `customer_user_id uuid null FK auth.users SET NULL`, `guest_order_id uuid null FK kp_orders RESTRICT` (CHECK exactly one is non-null), `label text null`, `recipient_name text`, `phone text`, `address_text text`, `town text`, `county text`, `country_code char(2) default 'KE'`, `delivery_instructions text null`, `is_default boolean`, `created_at`, `updated_at`.
- Partial unique index on `customer_user_id` where `is_default` and `customer_user_id IS NOT NULL`; ordinary lookup index on `customer_user_id`. Guest rows must have `is_default=false`.
- RLS user reads/updates own saved addresses; guest address access through verified order; creators/providers receive only order-specific location snapshot needed for fulfilment.
- Address copied to order/fulfilment snapshot; later edits do not alter placed orders.

### 24. `kp_order_status_events`
- Columns: `id uuid PK`, `order_id uuid FK kp_orders RESTRICT`, `from_status text null`, `to_status text`, `actor_user_id uuid null FK auth.users SET NULL`, `source text`, `reason_code text null`, `request_id uuid`, `created_at`.
- Index (order_id, created_at); unique (request_id) for a single state-change command.
- RLS customer sees safe events for own order; creator sees relevant order items; admin full; append-only.
- Event inserted atomically with order state transition.

### 25. `kp_creator_financial_accounts`
- Columns: `id uuid PK`, `creator_id uuid FK creator_memberships RESTRICT`, `currency char(3) default 'KES'`, `status text` (inactive, active, suspended, closed), `opened_at`, `closed_at null`, `created_at`, `updated_at`.
- Unique (creator_id, currency) and supporting UNIQUE `(id,creator_id)` for tenant-consistent child FKs; index (status, creator_id).
- RLS creator reads own summary; finance/admin controls status; no client writes.
- Account is a financial identity, not the balance authority; balances reconcile to immutable ledger/earning entries.

### 26. `kp_creator_earning_entries`
- Columns: `id uuid PK`, `creator_financial_account_id uuid FK kp_creator_financial_accounts RESTRICT`, `creator_id uuid FK creator_memberships RESTRICT`, `order_item_id uuid null FK kp_order_items RESTRICT`, `ledger_transaction_id uuid not null FK kp_ledger_transactions RESTRICT`, `entry_type text`, `source_type text`, `source_id uuid`, `source_version integer default 1`, `reversal_of_entry_id uuid null FK kp_creator_earning_entries RESTRICT`, `currency char(3)`, `gross_merchandise_minor bigint`, `discount_minor bigint`, `approved_pod_cost_minor bigint default 0`, `platform_fee_minor bigint`, `payment_provider_charge_minor bigint`, `creator_entitlement_minor bigint`, `status text` (pending, held, available, paid, reversed), `eligible_at null`, `created_at`.
- UNIQUE(source_type,source_id,source_version,entry_type); composite FK `(creator_financial_account_id,creator_id)` -> `kp_creator_financial_accounts(id,creator_id) ON DELETE RESTRICT`; nullable composite FK `(order_item_id,creator_id)` -> `kp_order_items(id,creator_id) ON DELETE RESTRICT` using MATCH SIMPLE; indexes (creator_financial_account_id,created_at), (creator_id,status,created_at), (order_item_id). Reversal is a new entry linked by reversal_of_entry_id; original entry remains immutable.
- RLS creator reads own entries; no direct writes; finance/admin read. Immutable; adjustments/reversals are separate linked entries.
- Attribution trigger is verified payment. Arithmetic: creator entitlement before later refunds/holds = discounted paid merchandise less approved item-level POD cost, less the 5% platform fee on that post-POD base, less separately allocated actual payment-processing charge. If approved POD cost exceeds the sale, hold for finance/loss review and do not create a negative creator balance. If POD cost or actual provider charge is not final, keep the earning pending and finalize by append-only adjustment. The fee is assessed once per paid item, never at payout. Earning ledger posting and availability remain disabled until chart of accounts, posting map, hold timing and refund/chargeback policy are approved.

### 27. `kp_creator_balance_snapshots`
- Columns: `id uuid PK`, `creator_financial_account_id uuid FK kp_creator_financial_accounts RESTRICT`, `as_of timestamptz`, `pending_minor bigint`, `available_minor bigint`, `held_minor bigint`, `paid_minor bigint`, `currency char(3)`, `source_watermark jsonb`, `created_at`.
- Unique (creator_financial_account_id, as_of); index (creator_financial_account_id, created_at desc).
- RLS creator reads own snapshot; finance/admin read; generated by reconciliation job only.
- Projection only, never authoritative. Rebuild from ledger and immutable earning/payout entries.

### 28. `kp_creator_earning_events`
- Columns: `id uuid PK`, `earning_entry_id uuid FK kp_creator_earning_entries RESTRICT`, `from_status text null`, `to_status text`, `actor_user_id uuid null FK auth.users SET NULL`, `reason_code text null`, `request_id uuid`, `created_at`.
- Index (earning_entry_id, created_at); unique (request_id).
- RLS creator sees own safe events; finance/admin full; append-only.
- State event and earning state update occur in one privileged transaction.

### 29. `kp_payout_events`
- Columns: `id uuid PK`, `payout_item_id uuid FK kp_payout_items RESTRICT`, `event_type text`, `from_status text null`, `to_status text`, `actor_user_id uuid null FK auth.users SET NULL`, `provider_reference text null`, `reason_code text null`, `request_id uuid`, `created_at`.
- Index (payout_item_id, created_at); unique (request_id, event_type).
- RLS creator sees own safe events; finance/admin full; append-only.
- Record approvals, attempts, success, failure, holds, retries and reversals. Never infer payout completion from a request being sent.

### 30. `kp_fulfilment_providers`
- Columns: `id uuid PK`, `provider_name text`, `provider_type text` (production, storage, pickup, delivery, digital), `status text` (pending, active, suspended, retired), `approved_by uuid null FK auth.users ON DELETE RESTRICT`, `approved_at timestamptz null`, `contact_snapshot jsonb`, `created_at`, `updated_at`.
- Unique normalized provider name; index (provider_type, status).
- RLS public none; assigned provider staff see own provider profile; marketplace admins control all provider records.
- Provider activation is admin-approved; provider has no authority to invite its own staff.

### 31. `kp_fulfilment_locations`
- Columns: `id uuid PK`, `provider_id uuid null FK kp_fulfilment_providers RESTRICT`, `creator_id uuid null FK creator_memberships RESTRICT`, `label text`, `address_snapshot jsonb`, `location_type text` (provider_shop, creator_premises, pickup_point), `status text`, `created_at`, `updated_at`.
- Require exactly one owner mode (provider or creator); indexes (provider_id, status), (creator_id, status).
- RLS owner and assigned provider staff scoped to their location; marketplace admin full; customers receive only chosen pickup details after order placement.
- Location edits do not alter historical fulfilment snapshots.

### 32. `kp_provider_services`
- Columns: `id uuid PK`, `provider_id uuid FK kp_fulfilment_providers RESTRICT`, `service_code text`, `name text`, `service_type text` (print_on_demand, storage, pickup, packing, digital_support), `description text`, `status text`, `created_at`, `updated_at`.
- UNIQUE `(id,provider_id)` supports provider-consistent job and fulfilment-option references. Unique (provider_id, service_code); index (service_type, status).
- RLS provider staff read own services; only marketplace admins create/approve/change provider services.
- Changes version or retire services; existing jobs retain service snapshot.

### 33. `kp_product_fulfilment_options`
- Columns: `id uuid PK`, `product_id uuid`, `creator_id uuid FK creator_memberships RESTRICT`, `fulfilment_mode text` (creator_stock, provider_stock, made_to_order, digital, pickup, delivery), `provider_service_id uuid null FK kp_provider_services RESTRICT`, `location_id uuid null FK kp_fulfilment_locations RESTRICT`, `is_default boolean`, `status text`, `created_at`, `updated_at`.
- Composite FK `(product_id,creator_id)` -> `public.products(id,creator_id) ON DELETE RESTRICT`; requires candidate UNIQUE `(id,creator_id)` on products. `provider_service_id` and `location_id` must resolve to the same approved provider when both are non-null; enforce with a composite provider key/FK or a locked privileged validation function. Index (product_id, status), (creator_id, status); one active default per product. Validate product belongs to creator; digital mode only for digital product; physical options only for physical.
- RLS creator read/manage own options subject to product lifecycle; provider staff read assigned jobs only; admin controls provider linkage.
- Option snapshot copied to fulfilment at order time.

### 34. `kp_production_jobs`
- Columns: `id uuid PK`, `order_item_id uuid FK kp_order_items RESTRICT`, `creator_id uuid FK creator_memberships RESTRICT`, `provider_id uuid FK kp_fulfilment_providers RESTRICT`, `provider_service_id uuid FK kp_provider_services RESTRICT`, `job_sequence integer not null`, `quantity integer > 0`, `specification_snapshot jsonb`, `status text` (requested, quoted, awaiting_creator_approval, approved, in_production, quality_check, completed, cancelled, disputed), `accepted_quote_id uuid null`, `received_at null`, `started_at null`, `completed_at null`, `created_at`, `updated_at`.
- Composite FK `(order_item_id,creator_id)` -> `kp_order_items(id,creator_id) ON DELETE RESTRICT`; composite FK `(provider_service_id,provider_id)` -> `kp_provider_services(id,provider_id) ON DELETE RESTRICT`. Add UNIQUE `(id,order_item_id)` for handoff references. UNIQUE `(order_item_id,job_sequence)`; indexes `(order_item_id)`, `(creator_id,status)`, `(provider_id,status)`. Add deferred composite FK `(id,accepted_quote_id)` -> `kp_production_quotes(production_job_id,id)` after both tables exist; quote-side UNIQUE `(production_job_id,id)`. Split jobs are accepted: locked privileged allocator validates aggregate non-cancelled quantity <= item quantity.
- RLS creator sees own jobs and approves own quote; provider staff see assigned provider jobs and update operational stages only; admin oversight. No provider can approve creator quotation.
- Creator approval is required before production. Provider custody of creator-owned stock begins only after recorded handoff/receipt. Multiple split jobs are supported; a locked privileged allocator enforces aggregate non-cancelled quantity <= order-item quantity.

### 35. `kp_fulfilment_handoffs`
- Columns: `id uuid PK`, `fulfilment_id uuid FK kp_fulfilments RESTRICT`, `fulfilment_item_id uuid null FK kp_fulfilment_items RESTRICT`, `production_job_id uuid null FK kp_production_jobs RESTRICT`, `order_item_id uuid not null FK kp_order_items RESTRICT`, `order_id uuid not null FK kp_orders RESTRICT`, `creator_id uuid not null FK creator_memberships RESTRICT`, typed from-party refs (`from_creator_id uuid null FK creator_memberships ON DELETE RESTRICT`, `from_provider_id uuid null FK kp_fulfilment_providers ON DELETE RESTRICT`, `from_location_id uuid null FK kp_fulfilment_locations ON DELETE RESTRICT`, `from_customer_user_id uuid null FK auth.users ON DELETE RESTRICT`) with exactly one populated, typed to-party refs (`to_creator_id uuid null FK creator_memberships ON DELETE RESTRICT`, `to_provider_id uuid null FK kp_fulfilment_providers ON DELETE RESTRICT`, `to_location_id uuid null FK kp_fulfilment_locations ON DELETE RESTRICT`, `to_customer_user_id uuid null FK auth.users ON DELETE RESTRICT`) with exactly one populated, `from_party_snapshot jsonb`, `to_party_snapshot jsonb`, `quantity integer > 0`, `handoff_type text` (custody_in, custody_out, pickup, dispatch, delivery), `status text`, `proof_reference text null`, `confirmed_by uuid null FK auth.users ON DELETE SET NULL`, `confirmed_at null`, `created_at`.
- Require `UNIQUE(id,fulfilment_id)` and `UNIQUE(id,order_item_id)` on `kp_fulfilment_items`, and `UNIQUE(id,order_item_id)` on `kp_production_jobs`. Composite FKs `(fulfilment_id,order_id,creator_id)` -> `kp_fulfilments(id,order_id,creator_id) ON DELETE RESTRICT` and `(order_item_id,order_id,creator_id)` -> `kp_order_items(id,order_id,creator_id) ON DELETE RESTRICT` enforce same-order/creator ownership; `(fulfilment_item_id,fulfilment_id)` -> `kp_fulfilment_items(id,fulfilment_id) ON DELETE RESTRICT` and `(production_job_id,order_item_id)` -> `kp_production_jobs(id,order_item_id) ON DELETE RESTRICT` enforce the referenced work item. CHECK at least one of `fulfilment_item_id` or `production_job_id` is non-null. If both references are populated, they must point to the same order item; enforce in the locked handoff function. Indexes `(fulfilment_id,created_at)`, `(production_job_id)`, and separate partial indexes for typed destination refs (`to_creator_id`, `to_provider_id`, `to_location_id`, `to_customer_user_id`) where each is non-null. Source party references also receive partial indexes where operational lookups require them. No polymorphic party type/id columns exist.
- RLS creator and assigned provider staff see relevant handoffs; customer sees customer-safe completion status; append-only confirmations.
- Custody changes only on bilateral/authorized confirmation; append correction event rather than rewrite proof.

### 36. `kp_provider_staff_memberships`
- Columns: `id uuid PK`, `provider_id uuid FK kp_fulfilment_providers RESTRICT`, `user_id uuid FK auth.users RESTRICT`, `role text` (provider_manager, production_operator, fulfilment_operator, read_only), `status text` (invited, active, suspended, revoked), `invited_by uuid not null FK auth.users ON DELETE RESTRICT`, `activated_by uuid null FK auth.users ON DELETE SET NULL`, `created_at`, `updated_at`, `revoked_at null`.
- Unique (provider_id, user_id); indexes (user_id, status), (provider_id, status).
- RLS staff can read own membership and assigned provider work; only marketplace admins can invite, activate, suspend, revoke or change role. Provider managers cannot self-manage membership.
- Each staff identity is an individual auth user; never share credentials. Revocation immediately removes provider-scoped access.

### 37. `kp_production_quotes`
- Columns: `id uuid PK`, `production_job_id uuid FK kp_production_jobs RESTRICT`, `quote_version integer > 0`, `currency char(3) default 'KES'`, `production_cost_minor bigint >= 0`, `provider_margin_minor bigint >= 0`, `total_quote_minor bigint >= 0`, `line_items jsonb`, `valid_until timestamptz`, `status text` (draft, submitted, accepted, rejected, expired, superseded), `submitted_by uuid not null FK auth.users ON DELETE RESTRICT`, `creator_decision_by uuid null FK auth.users ON DELETE SET NULL`, `creator_decision_at null`, `created_at`.
- UNIQUE `(production_job_id,id)` is the referenced key for `kp_production_jobs(id,accepted_quote_id)`; unique (production_job_id, quote_version); index (production_job_id, status). Check total = production cost + disclosed provider margin; quote line items must be validated structured data, not arbitrary executable content.
- RLS assigned provider staff may submit quotes; only owning creator may accept/reject; marketplace admin can inspect. No creator can accept another creator's quote.
- Quotes are immutable versions. Job's accepted_quote_id must use the deferred composite FK `(id,accepted_quote_id)` -> `kp_production_quotes(production_job_id,id) ON DELETE RESTRICT`, backed by UNIQUE `(production_job_id,id)`. Production job cannot enter `in_production` without an accepted quote belonging to that job.

## 5. Additional tables 38–44 — full authoritative definitions

The following six definitions are now incorporated into this file. This file is the sole source of truth; the former supplement is retained only as a historical pointer.

### 38. `kp_digital_assets`

**Purpose:** Metadata for creator-owned digital product files. File bytes remain in a private Supabase Storage bucket; this table stores no public URL or permanent signed URL.

**Columns**
- `id uuid primary key default gen_random_uuid()`
- `product_id uuid not null`
- `variant_id uuid null`
- `creator_id uuid not null references public.creator_memberships(user_id) on delete restrict`
- Required composite keys/FKs: `UNIQUE(id,creator_id)` on `public.products`; `UNIQUE(id,product_id)` on `public.product_variants`; `UNIQUE(id,creator_id)` on `kp_digital_assets`; FK `(product_id,creator_id)` to `public.products(id,creator_id) ON DELETE RESTRICT`; nullable FK `(variant_id,product_id)` to `public.product_variants(id,product_id) ON DELETE RESTRICT` (MATCH SIMPLE; null variant means product-level asset).
- `storage_bucket text not null` (must be the designated private digital-assets bucket)
- `storage_object_path text not null` (opaque object key; never a public URL)
- `asset_version integer not null check (asset_version > 0)`
- `sha256 text not null` (64 lowercase hexadecimal characters)
- `content_type text not null`
- `byte_size bigint not null check (byte_size > 0)`
- `status text not null check (status in ('draft','active','superseded','quarantined','deleted'))`
- `uploaded_by uuid not null references auth.users(id) on delete restrict`
- `created_at timestamptz not null default now()`, `updated_at timestamptz not null default now()`

**Keys and indexes**
- Unique `(storage_bucket, storage_object_path)`.
- Unique `(product_id, variant_id, asset_version, id)` as a version lookup aid; enforce one active version per product/variant with a partial unique index using a normalized variant key or a separate product-level/variant-level uniqueness rule.
- Index `(creator_id, product_id, status)`.
- Product and variant references restrict deletion to preserve entitlement history.

**RLS and access**
- RLS enabled; no anonymous or public SELECT.
- Active owning creator may read/manage draft asset metadata for their own eligible digital product, subject to product status and upload limits.
- Marketplace admins may inspect metadata and quarantine assets.
- Storage upload/download is separately restricted to private paths owned by the active creator or authorized service role.
- Customers never read this table directly; entitlement-checked server code resolves assets.

**Lifecycle**
- `draft -> active -> superseded`; `draft/active -> quarantined`; deletion is a controlled tombstone, not a cascade.
- Replacing a file creates a new immutable version and object path. Never overwrite bytes behind an existing version/checksum.
- Reject assets whose product is not `product_type='digital'`, whose creator does not own the product, or whose variant does not belong to that product.

### 39. `kp_digital_entitlements`

**Purpose:** One customer's grant to access one digital asset as a result of one paid order item.

**Columns**
- `id uuid primary key default gen_random_uuid()`
- `order_item_id uuid not null`
- `digital_asset_id uuid not null`
- `creator_id uuid not null references public.creator_memberships(user_id) on delete restrict`
- Required composite FKs: `(order_item_id,creator_id)` to `kp_order_items(id,creator_id) ON DELETE RESTRICT`; `(digital_asset_id,creator_id)` to `kp_digital_assets(id,creator_id) ON DELETE RESTRICT`.
- `customer_user_id uuid null references auth.users(id) on delete set null`
- `guest_access_secret_hash bytea null` (hash only; never raw guest token)
- `status text not null check (status in ('pending','active','suspended','revoked','expired'))`
- `granted_at timestamptz null`, `expires_at timestamptz null`, `suspended_at timestamptz null`, `revoked_at timestamptz null`
- `created_at timestamptz not null default now()`, `updated_at timestamptz not null default now()`

**Keys and indexes**
- Unique `(order_item_id, digital_asset_id)` to make grant creation idempotent.
- Index `(customer_user_id, status, created_at desc)`; index `(creator_id, status)`; index `(expires_at)` for expiry processing.
- Require exactly one valid customer identity mode with CHECK `((customer_user_id IS NOT NULL AND guest_access_secret_hash IS NULL) OR (customer_user_id IS NULL AND guest_access_secret_hash IS NOT NULL))`: signed-in customer ID, or guest secret hash associated with the verified guest-order access flow. Never store raw guest credentials. Any account-linking transition is a separate audited operation that changes identity mode atomically.
- Order-item/creator and asset/creator consistency is enforced by the required composite FKs above; the privileged grant function additionally checks paid state, product type, asset active status and entitlement idempotency.

**RLS and access**
- RLS enabled; customers can read only their own active entitlements through a safe view/RPC, not arbitrary asset paths.
- Guest access is only through a server-side verification flow using the hashed secret and order contact verification.
- Creators may see entitlement counts/status needed for support, not customer secrets or download credentials.
- Marketplace admins and service role have narrowly scoped support/reconciliation access.
- No direct client INSERT/UPDATE/DELETE. Grant/revoke/suspend operations are privileged functions with audit events.

**Lifecycle**
- `pending -> active` only after verified successful payment and matching digital order item.
- `active -> suspended` for refund/dispute/security review; `active -> revoked` for completed refund/chargeback or authorized revocation; `active -> expired` at expiry.
- Reinstatement requires a new audited transition; never silently erase a revocation.
- A download URL is short-lived and issued only after a fresh entitlement check. No signed URL is stored as a durable credential.

### 40. `kp_digital_access_events`

**Purpose:** Append-only evidence of digital entitlement and download access activity.

**Columns**
- `id uuid primary key default gen_random_uuid()`
- `entitlement_id uuid not null references kp_digital_entitlements(id) on delete restrict`
- `event_type text not null check (event_type in ('granted','download_authorized','download_denied','suspended','revoked','expired','restored'))`
- `actor_user_id uuid null references auth.users(id) on delete set null`
- `request_id uuid not null`
- `result text not null check (result in ('success','denied','error'))`
- `signed_url_expires_at timestamptz null` (expiry metadata only; never the URL)
- `reason_code text null`
- `created_at timestamptz not null default now()`

**Keys and indexes**
- Unique `(request_id, event_type)` for retry-safe event recording.
- Index `(entitlement_id, created_at desc)`; index `(event_type, created_at desc)`.
- No update/delete grants to application roles. Retention and privacy policy must be defined before activation.

**RLS and access**
- RLS enabled; customer sees only a privacy-safe subset of their own access history.
- Creator sees aggregate/support-safe events for their own assets, not guest secrets or security metadata.
- Marketplace admins can investigate; inserts occur only through trusted service functions.

**Lifecycle and transaction**
- Append an event in the same transaction as each entitlement state change.
- Download authorization records the decision and expiry, then returns a short-lived URL only if the transaction confirms the entitlement remains active.
- Failed/denied attempts are recorded without exposing whether another customer's entitlement exists.

### 41. `kp_creator_discount_policies`

**Purpose:** Platform-controlled discount caps and price floors that creators may use only within an approved agreement.

**Columns**
- `id uuid primary key default gen_random_uuid()`
- `creator_id uuid not null references public.creator_memberships(user_id) on delete restrict`
- `product_id uuid null` (NULL means creator-wide policy; non-NULL means product override)
- For non-null product scope, composite FK `(product_id,creator_id)` to `public.products(id,creator_id) ON DELETE RESTRICT`; nullable product_id uses MATCH SIMPLE. UNIQUE `(id,creator_id)` is the referenced key for order-item discount-policy ownership.
- `currency char(3) not null check (currency = 'KES')`
- `max_discount_basis_points integer not null check (max_discount_basis_points between 0 and 10000)`
- `minimum_price_minor bigint null check (minimum_price_minor >= 0)`
- `effective_from timestamptz not null`, `effective_to timestamptz null`
- `status text not null check (status in ('draft','approved','suspended','expired'))`
- `created_by uuid not null references auth.users(id) on delete restrict`
- `approved_by uuid null references auth.users(id) on delete restrict`, `approved_at timestamptz null`
- `created_at timestamptz not null default now()`

**Keys and indexes**
- Unique policy version identity (creator, optional product scope, effective_from).
- Partial indexes for current approved creator-wide and product-specific policies.
- Check `effective_to is null or effective_to > effective_from`; approved policies require approver and approval timestamp.
- Final migration must prevent overlapping approved effective periods for the same creator/scope (exclusion constraint or serialized approval function).

**RLS and access**
- RLS enabled; creators can read their own approved policies but cannot create, approve or modify limits.
- Only marketplace admins can create/approve/suspend policies.
- Server-side checkout validation reads the most specific active policy (product override, then creator-wide) and rejects out-of-policy discounts.
- Public catalogue may expose the resulting sale price, never internal approval notes.

**Lifecycle and transaction**
- `draft -> approved -> suspended/expired`; changes create a new version, not edits to an approved historical policy.
- Applied discount amount, list price, discounted price and policy ID/version are snapshotted to the order item in the same order-creation transaction.
- A stale or missing policy means no creator discount is accepted.

### 42. `kp_platform_fee_policies`

**Purpose:** Immutable, versioned policy for the platform's 5% service charge on each creator order-item sale after applicable approved POD production cost is deducted.

**Columns**
- `id uuid primary key default gen_random_uuid()`
- `policy_key text not null` (initial key: `creator_sales_service_fee`)
- `version integer not null check (version > 0)`
- `fee_basis_points integer not null check (fee_basis_points between 0 and 10000)` (proposed initial value: 500)
- `fee_base text not null check (fee_base = 'creator_order_item_sale_less_approved_pod_cost')`
- `rounding_rule text not null check (rounding_rule = 'half_up_minor_unit')`
- `currency char(3) not null check (currency = 'KES')`
- `effective_from timestamptz not null`, `effective_to timestamptz null`
- `status text not null check (status in ('draft','approved','retired'))`
- `created_by uuid not null references auth.users(id) on delete restrict`
- `approved_by uuid null references auth.users(id) on delete restrict`, `approved_at timestamptz null`
- `created_at timestamptz not null default now()`

**Keys and indexes**
- Unique `(policy_key, version)`.
- Index `(policy_key, status, effective_from desc)`.
- Approved rows require approver, approval timestamp and a valid effective interval.
- Prevent overlapping approved intervals per policy key/currency. Approval is serialized by a privileged function; approved rows are immutable.
- Initial 500-basis-point policy remains proposed until explicit financial-policy approval. Do not seed an active policy as a side effect of a migration.

**RLS and access**
- RLS enabled. Marketplace admins can read policy history; only a designated financial-policy administrator can draft/approve versions through privileged functions.
- Creators can read the applicable creator-sales fee policy summary, not draft policies or internal approval metadata.
- No client-side writes. The server snapshots the exact policy row onto each order-item platform-fee entry.

**Lifecycle**
- `draft -> approved -> retired`. A rate change creates a new version and effective interval.
- Never update a historical rate or recalculate a completed order-item fee using a later policy.
- If no approved effective policy exists, sales-fee calculation is blocked for review; it must not silently fall back to a hard-coded 5%.

### 43. `kp_platform_fee_entries`

**Purpose:** Immutable record of the 5% platform service charge applied once to one paid creator order item.

**Columns**
- `id uuid primary key default gen_random_uuid()`
- `order_item_id uuid not null`
- `creator_id uuid not null references public.creator_memberships(user_id) on delete restrict`
- `creator_financial_account_id uuid not null`
- Required composite FKs: `(order_item_id,creator_id)` to `kp_order_items(id,creator_id) ON DELETE RESTRICT`; `(creator_financial_account_id,creator_id)` to `kp_creator_financial_accounts(id,creator_id) ON DELETE RESTRICT`.
- `policy_id uuid not null references kp_platform_fee_policies(id) on delete restrict`
- `currency char(3) not null check (currency = 'KES')`
- `creator_sales_minor bigint not null check (creator_sales_minor >= 0)` (must equal the order item's discounted paid merchandise total), `approved_pod_cost_minor bigint not null check (approved_pod_cost_minor >= 0)`, `fee_base_minor bigint not null check (fee_base_minor >= 0)`
- `fee_basis_points integer not null check (fee_basis_points between 0 and 10000)` (snapshot)
- `fee_minor bigint not null check (fee_minor >= 0)`
- `ledger_transaction_id uuid not null references kp_ledger_transactions(id) on delete restrict`
- `created_at timestamptz not null default now()`

**Keys and indexes**
- Unique `order_item_id`: at most one platform service-fee assessment per paid order item. The approved POD cost snapshot equals the creator-approved quote total (`production_cost_minor + disclosed provider_margin_minor`) for the relevant production jobs; any split jobs are summed once by order item.
- Index `(creator_id, created_at desc)`; index `(policy_id)`; unique `ledger_transaction_id` if each fee has its own posting transaction.
- Enforce `creator_sales_minor = kp_order_items.merchandise_total_minor` and `fee_base_minor = creator_sales_minor - approved_pod_cost_minor`; if approved POD cost exceeds the paid item sale, block posting and route the item to a loss-review hold. Calculate `fee_minor = round_half_up(fee_base_minor * fee_basis_points / 10000)` in a trusted posting function using PostgreSQL numeric arithmetic, never floating point. Verify order item, creator, account, currency, approved POD cost and policy effective date.

**RLS and access**
- RLS enabled. Creators can read only their own fee statements through a safe view; cannot insert, update or delete.
- Marketplace finance admins can read all entries; no user-facing role can write.
- Insert only inside the privileged, idempotent order-item sales-fee posting transaction after verified payment and finalized approved POD cost; never during payout posting.

**Lifecycle**
- Append-only; corrections use linked reversal/adjustment ledger transactions and a new adjustment record, never update/delete the original fee.
- A payout failure or cancellation does not reverse the order-item sales fee. If a payout is cancelled and funds return to creator payable, reverse only the payout settlement/transfer posting; reverse the sales fee only when the underlying order-item sale is refunded or otherwise reversed.
- Fee is assessed once when the paid order item's post-POD-cost base is finalized; payout batches and later transfers never reassess it. Example: KSh 2,000 paid sale less KSh 800 approved POD cost = KSh 1,200 fee base; 5% charge = KSh 60. Payment-provider charges are a separate creator-borne allocation, not part of this fee base.



### 44. `kp_provider_charge_allocations`

**Purpose:** Immutable allocation of actual payment-processing provider charges to creator order items. This implements the creator-bears-provider-charges decision without mixing those costs into the 5% platform service charge.

**Columns**
- `id uuid primary key default gen_random_uuid()`
- `payment_attempt_id uuid not null`
- `order_id uuid not null references kp_orders(id) on delete restrict` (required allocation order snapshot)
- `order_item_id uuid not null`
- `creator_id uuid not null references public.creator_memberships(user_id) on delete restrict`
- Required composite FKs: `(payment_attempt_id,order_id)` to `kp_payment_attempts(id,order_id) ON DELETE RESTRICT`; `(order_item_id,creator_id)` to `kp_order_items(id,creator_id) ON DELETE RESTRICT`.
- `currency char(3) not null check (currency = 'KES')`
- `allocation_base_minor bigint not null check (allocation_base_minor >= 0)` (actual customer-paid merchandise amount after discount)
- `provider_charge_total_minor bigint not null check (provider_charge_total_minor >= 0)` (actual provider charge for the payment attempt, repeated as a verified snapshot)
- `allocated_charge_minor bigint not null check (allocated_charge_minor >= 0)`
- `allocation_method text not null check (allocation_method = 'pro_rata_largest_remainder')`
- `provider_charge_reference text null`
- `ledger_transaction_id uuid not null references kp_ledger_transactions(id) on delete restrict`
- `created_at timestamptz not null default now()`

**Keys and indexes**
- Unique `(payment_attempt_id, order_item_id)`; indexes `(creator_id, created_at desc)` and `(payment_attempt_id)`.
- Composite FKs `(order_item_id,creator_id)` -> `kp_order_items(id,creator_id) ON DELETE RESTRICT` and `(payment_attempt_id,order_id)` -> `kp_payment_attempts(id,order_id) ON DELETE RESTRICT` prove creator and order consistency. `order_id` is a required allocation snapshot FK to `kp_orders`; the referenced payment attempt's order must equal this order. For each payment attempt, sum of `allocated_charge_minor` must equal the actual provider charge exactly, enforced in the posting transaction. Use deterministic largest-remainder allocation weighted by allocation_base_minor; zero-base edge cases are held for finance review.
- Provider charge snapshots are immutable; later adjustments/refunds create linked reversal/adjustment entries.

**RLS and access**
- RLS enabled. Creator reads only own allocations through a safe financial statement view; finance/admin read all; service-only insert; no client writes.
- Allocation is made in a privileged idempotent transaction after the provider's actual charge is known and reconciled. It is a separate ledger line from the 5% platform fee.

**Lifecycle**
- Append-only; allocated -> reversed/adjusted through linked ledger transactions. The creator bears the payment-processing charge pro rata to their actual paid item sales; the platform adds no margin.
- Payout-transfer provider charges are separately snapshotted on `kp_payout_items` and deducted from the creator's transfer, never combined with this payment-processing allocation or the 5% sales fee.

## 6. Cross-table integrity corrections required before schema freeze

1. **Paid order history:** `kp_order_items`, refunds, ledger, earnings and payout records must not be cascade-deleted from catalogue/product changes. Use RESTRICT or nullable archival references with complete snapshots.
2. **Composite ownership:** add candidate parent keys `products(id,creator_id)`, `product_variants(id,product_id)`, `kp_order_items(id,creator_id)`, `kp_creator_financial_accounts(id,creator_id)`, `kp_payment_attempts(id,order_id)` and `kp_production_quotes(production_job_id,id)` after read-only duplicate/dependency checks. Enforce composite FKs from every tenant-scoped child to prove creator and order consistency.
3. **Quote/job cycle:** create jobs and quotes first, then add nullable composite FK `(job.id,job.accepted_quote_id)` to quote `(production_job_id,id) ON DELETE RESTRICT`, backed by UNIQUE `(production_job_id,id)`. The job cannot enter production until an accepted quote belonging to that job is set.
4. **Digital asset active version:** use two partial unique indexes: one on product_id where variant_id IS NULL and status='active'; another on (product_id, variant_id) where variant_id IS NOT NULL and status='active'. Do not use a colliding COALESCE UUID sentinel.
5. **Digital entitlement identity:** enforce exactly one of customer_user_id and guest_access_secret_hash, unless a deliberately designed account-linking transition explicitly supports both. Guest secret hashes must be high entropy and verified server-side.
6. **Discount policy scope:** product-specific policy proves product.creator_id = policy.creator_id through the composite FK `(product_id,creator_id)` to products; order items prove the policy creator matches the order-item creator through `(discount_policy_id,creator_id)` to discount policies. Prevent overlapping approved effective periods for the same creator and scope.
7. **Creator sales service charge:** one fee per paid order item, 500 basis points on discounted paid merchandise less that item's approved POD cost. Use PostgreSQL numeric arithmetic and explicit half-up minor-unit rounding; never float. Fee = round_half_up((paid_item_sale - approved_pod_cost) * 500 / 10000). If POD cost exceeds the sale, hold for finance/loss review; never create negative creator payable.
8. **Sales-fee policy reference:** the policy snapshot is required when the order-item fee is posted; UNIQUE(`kp_platform_fee_entries.order_item_id`) is authoritative. Fee posting occurs on finalized paid order items, never in a payout transaction. Payout items do not reference the sales-fee policy and never recalculate the 5% fee.
9. **Earning attribution:** verified payment is the intended credit trigger. Deduct the approved POD production cost, 5% sales charge on the post-POD base, and separately allocated creator-borne payment-provider cost. Pending amounts are finalized with append-only adjustments when actual costs are confirmed; do not charge the 5% again at payout.
10. **Inventory concurrency:** reservation, inventory quantity_reserved update, order placement and expiry must serialize per variant and be idempotent. Never let ordinary creator RLS update published inventory.
11. **Provider custody:** creator retains ownership. Custody changes only on confirmed handoff. Provider staff access is scoped to provider and assigned work; all membership administration is marketplace-admin only.
12. **Delivery:** no platform shipping calculation, distance estimate, delivery charge collection or delivery margin. Delivery arrangement and payment occur outside KREATIVE POD.
13. **Ledger:** each posted transaction balances by currency. No direct mutation/deletion; corrections are compensating transactions. Creator balance snapshots are projections, not financial authority.
14. **Refunds/digital access:** refund/dispute state, ledger reversal, earning hold/reversal and digital entitlement suspension/revocation must be coordinated in one idempotent workflow, with provider refund execution separately confirmed.
15. **Guest cart merge:** verify both guest token and authenticated user, merge quantities under stock/availability constraints, and rotate/revoke guest token. Never transfer a guest order based only on email address.

## 7. RLS and privilege matrix

- **Anonymous:** public published catalogue only; no cart/order/payment/financial/digital asset tables.
- **Authenticated customer:** own cart and order-safe views; own saved addresses; own digital entitlements through safe RPC; no direct payment, ledger, payout or asset storage access.
- **Active creator:** own catalogue and creator-safe order/fulfilment/earning/payout views; own discount-policy read-only approved terms; may accept own production quote; cannot alter financial ledger, provider memberships or platform policy.
- **Provider staff:** only provider membership and assigned provider jobs/locations/handoffs; no customer account, unrelated creator, payment credential, earning or payout access. Membership administration is marketplace-admin only.
- **Marketplace admin:** operational moderation and provider membership management; finance-sensitive operations require separately scoped finance permissions and maker-checker controls.
- **Finance administrator:** fee/earning/payout policy administration and financial reconciliation; cannot approve own payout execution.
- **Service role / narrowly privileged functions:** transactional writes only; explicit search_path, authorization checks, idempotency, audit and minimal grants. Do not expose SECURITY DEFINER functions to anon/authenticated unless narrowly safe.

RLS is necessary but not sufficient: every privileged function must validate tenant ownership, lifecycle state, amount/currency, provider assignment and idempotency. Revoke default table privileges before granting minimum required access.

## 8. Transaction boundaries

A. **Cart/order placement:** validate cart ownership, active creator/product/variant, current price, discount policy, currency and stock; create order and immutable item snapshots; reserve inventory for 20 minutes; write idempotency, audit and outbox records atomically.

B. **Payment callback:** verify provider signature and authoritative reference/amount/currency; deduplicate webhook; transition payment/order once; consume reservation or run late-payment stock exception; create ledger transaction and earning attribution only when financial policy is approved; grant digital entitlement only after verified payment; append audit/outbox events atomically.

C. **Reservation expiry/release:** lock reservation and inventory row; release quantity exactly once; update reservation and order state; append event/outbox in same transaction.

D. **POD quotation:** provider submits immutable quote version; creator explicitly accepts; accepted quote and audit event commit atomically. Production start requires accepted quote. Provider margin and production cost are separately snapshotted.

E. **Custody handoff:** confirm source/destination, quantity and proof; record immutable handoff and update current custody projection atomically. Do not transfer ownership.

F. **Refund:** validate captured/refundable amount and item allocation; reserve refund idempotency; provider refund call is external; only authoritative provider result posts ledger reversal and updates earning/entitlement state. Use outbox/reconciliation for timeout ambiguity.

G. **Payout preparation:** snapshot eligible available creator balance at cutoff; exclude held amounts; create one item per creator account and scheduled batch; reserve payable amount atomically. The 5% sales fee is already recorded per paid order item and is not recalculated in the payout batch.

H. **Payout approval/execution:** maker-checker approval; verify destination ownership/status; snapshot any payout-transfer provider charge separately; create balanced ledger posting idempotently; execute provider transfer; reconcile authoritative transfer result. Failure/retry must not double debit or reassess the order-item sales fee.

I. **Digital download:** verify user or guest entitlement, order payment and asset state; create access event; issue short-lived signed URL; never persist URL or expose private storage path. Suspension/revocation is immediate at the entitlement check boundary.

## 9. Remaining approval gates — block schema freeze

Accepted decisions (not open approval questions): 5% platform sales fee per paid creator order item after approved POD cost; creator-borne payment-processing and payout-transfer charges separately itemized; commission disabled; multiple sequenced production jobs per order item with locked aggregate quantity allocation; creator approval before POD production; payouts on the 15th and 30th in Africa/Nairobi with February's second payout on month-end; creator-authorized discounts within platform caps; digital entitlement after verified payment using private time-limited access.

Remaining approval gates:
1. Approve chart of accounts and balanced posting maps.
2. Approve earning availability/hold timing and refund/chargeback loss allocation; earning posting remains disabled.
3. Approve guest digital entitlement recovery and audited account linking.
4. Approve retention/privacy schedule for webhook, address, audit and digital-access data.
5. Approve fulfilment grouping for mixed pickup/delivery/digital items.
6. Complete read-only duplicate/dependency checks for candidate composite parent keys before any separately approved migration.
7. Approve provider-margin disclosure and recipient treatment in production quotes.

## 10. Release boundary

This is a review-only architecture baseline, not an executable migration. PR #14 merged at `8ed3bd1569ac711c8de601c35262824416b39fd5`; PR #15 merged this 44-table reconciliation at `036922de1fa9c09c36aa9f1722269e38e5bdba54`. The original pre-merge status wording in earlier revisions is historical and superseded by this provenance record. The baseline remains subject to review and schema-freeze blockers; it is not authorization to create/apply SQL. No policy is seeded; checkout, payment, fulfilment, earning posting, digital grants and payout execution remain disabled. Timau Union FC and its existing shop remain untouched. Isolated KREATIVE POD only.

## 6.1 Consolidated binding rules — authoritative across definitions and matrix

- **Historical ownership:** commerce, ledger, earning, refund and payout history is never cascade-deleted by catalogue or identity changes. Use RESTRICT and immutable order snapshots. Auth/creator deactivation does not erase financial history.
- **Composite tenant integrity:** candidate parent keys include `products(id,creator_id)`, `product_variants(id,product_id)`, `kp_order_items(id,creator_id)`, `kp_creator_financial_accounts(id,creator_id)`, `kp_payment_attempts(id,order_id)` and `kp_production_quotes(production_job_id,id)`. Add them only after read-only duplicate/dependency checks and separate migration approval. Child FKs must enforce creator and order consistency, not merely independent existence.
- **Creator earnings:** verified payment is the attribution trigger. Entitlement arithmetic is discounted paid merchandise less approved POD cost, the 5% post-POD sales fee, and separately allocated actual payment-processing charges. Pending cost evidence is finalized by append-only adjustment. Hold timing, loss allocation, ledger posting and availability remain disabled pending finance approval.
- **Platform fee:** exactly one immutable 5% fee entry per paid order item, calculated on discounted paid merchandise less approved POD cost using half-up minor-unit rounding. No payout-time assessment. A sale/refund reversal uses linked ledger/fee reversal records.
- **Provider charges:** creator bears actual payment-processing and payout-transfer charges. Payment charge allocation uses deterministic pro-rata largest remainder by discounted paid item amount and reconciles exactly to provider evidence. Transfer charge is separately stored on payout item. No platform margin is added.
- **Production jobs:** multiple split jobs per order item are accepted. `job_sequence` is mandatory and unique per order item; privileged locked allocator enforces total non-cancelled quantity <= order-item quantity. A quote must belong to the job and be accepted by the owning creator before production.
- **Typed custody:** each handoff has exactly one typed source and exactly one typed destination FK; no polymorphic type/id columns or indexes. Custody changes only after authorized confirmation; creator retains ownership.
- **Digital and discounts:** digital assets remain private; entitlements use exactly one identity mode and audited guest-to-account linking; access events are idempotent and append-only. Creator-wide and product-scoped discount versions use distinct partial unique indexes; product scope is creator-validated.
- **RLS/lifecycle:** all 44 tables enable RLS. Browser writes to financial, payment, fulfilment custody, audit, webhook, outbox and access-event tables are denied; narrow privileged functions enforce roles, fixed search_path, ownership, row locks, idempotency, audit and outbox atomically. Provider staff membership is marketplace-admin managed only.


## 7. Explicit FK / index / RLS / lifecycle / test matrix

The matrix below is normative for review. Test IDs are required future acceptance tests, not claims that tests have been implemented or passed. Every invariant requires positive and negative cases.

| # | Table | Critical FK and delete rule | Unique / lookup index | RLS decision | Lifecycle invariant | Required tests |
|---:|---|---|---|---|---|---|
| 1 | kp_carts | auth user SET NULL | partial one-active-cart per user; partial guest hash | owner read; guest server-only; RPC writes | active→converted/abandoned/expired | CART-01..04 |
| 2 | kp_cart_items | cart CASCADE; product/variant RESTRICT; variant belongs to product | UNIQUE(cart_id,variant_id) | owner read; RPC writes | active cart only; conversion snapshots | CART-05..07 |
| 3 | kp_orders | auth user SET NULL; address/contact snapshots | UNIQUE(order_number); customer/date; status/date | own safe view; guest verified RPC; admin support | pending_payment→paid/failed/cancelled/expired | ORD-01..08 |
| 4 | kp_order_items | order/creator/product/variant RESTRICT; composite product+creator and variant+product FKs | order; creator/date; product; UNIQUE(id,creator_id) supporting key | customer own order; creator own items; no direct writes | immutable after placement; historical snapshot preserved | ORD-09..14 |
| 5 | kp_payment_attempts | order RESTRICT | UNIQUE(idempotency_key); partial UNIQUE(provider,reference); UNIQUE(id,order_id) supporting key | service-only; customer safe status view | created/pending→succeeded/failed/expired/reversed | PAY-01..08 |
| 6 | kp_payment_webhook_events | no cascade into payment history | UNIQUE(provider,event_id); status/date; provider ref | service insert; admin/service read; immutable | received→verified→processed/failed; dedupe | PAY-09..14 |
| 7 | kp_inventory_reservations | order/item/variant RESTRICT | partial UNIQUE active per order item; variant/status/expiry | service writes; creator safe view | reserved→consumed/released/expired exactly once | INV-01..09 |
| 8 | kp_fulfilments | order/creator/provider/location RESTRICT | order; creator/status/date; provider/status | customer/creator own; assigned provider; admin | requested→preparing→ready→completed/cancelled/disputed | FUL-01..07 |
| 9 | kp_fulfilment_items | fulfilment/order item RESTRICT; same-creator/order consistency FKs | UNIQUE(fulfilment_id,order_item_id); order item | parent-scoped read; privileged writes | aggregate allocated quantity <= ordered quantity across active fulfilments | FUL-08..11 |
| 10 | kp_refunds | order/payment RESTRICT; actor auth RESTRICT | idempotency; partial provider refund ref; order/date; status/date | customer-safe read; creator allocation view; finance/service write | requested→approved→processing→succeeded/failed/cancelled | REF-01..08 |
| 11 | kp_refund_items | refund/order item RESTRICT | UNIQUE(refund_id,order_item_id); order item | parent-scoped read; no client writes | allocation equals refund; no over-refund | REF-09..12 |
| 12 | kp_ledger_accounts | creator RESTRICT | account_code unique; NULL-safe system account key; type/currency | finance/admin; creator safe summary | seeded/versioned; never delete if referenced | LED-01..04 |
| 13 | kp_ledger_transactions | reversal self-FK RESTRICT | UNIQUE(idempotency_key); source; effective date | finance/admin read; posting function writes | posted immutable; reversal is new transaction | LED-05..09 |
| 14 | kp_ledger_entries | transaction/account/creator RESTRICT | transaction; account/date; creator/date | finance/admin; creator attributable entries | immutable; balanced per transaction/currency | LED-10..14 |
| 15 | kp_commission_policies | actor auth RESTRICT | UNIQUE(policy_key,version); effective interval | finance/admin only | disabled/dormant; no second commission | COM-01..03 |
| 16 | kp_commission_entries | item/policy/ledger/creator RESTRICT | UNIQUE(order_item_id,policy_id); creator/date | finance-only; append-only | dormant while commission disabled | COM-04..06 |
| 17 | kp_payout_destinations | creator financial account RESTRICT | provider/ref; partial one verified default/account | creator masked own read; finance/admin; verification RPC | pending_verification→verified/suspended/retired | PDEST-01..05 |
| 18 | kp_payout_batches | actor auth RESTRICT | UNIQUE(schedule_date,currency); status/date | finance/admin only | Africa/Nairobi 15th and 30th; February second date is month-end; maker/checker before processing | PO-01..06 |
| 19 | kp_payout_items | batch/account/creator/destination RESTRICT | UNIQUE(batch,creator_account); provider idempotency/ref | creator own safe read; finance/service write | payout amount and transfer-provider charge snapshotted before approval; no 5% fee at payout | PO-07..14 |
| 20 | kp_idempotency_keys | optional actor auth SET NULL | UNIQUE(scope,key); expiry | service-only | claimed→completed/failed; safe retry | IDEM-01..05 |
| 21 | kp_outbox_events | logical source ref; no FK for polymorphic source | UNIQUE(event_key); pending/created | worker/service-only; mutable retry metadata only | pending→processing→delivered/dead_letter | OUT-01..05 |
| 22 | kp_commerce_audit_events | actor auth SET NULL; logical target ref | target/date; actor/date; event/date | service insert; admin/subject safe view | append-only | AUD-01..04 |
| 23 | kp_customer_addresses | customer auth SET NULL; guest order RESTRICT; XOR owner CHECK | partial one-default-per-customer; customer lookup | customer own CRUD; guest verified-order access; no creator/provider | signed-in reusable or guest order-scoped; guest is_default=false; order snapshot immutable | ADDR-01..04 |
| 24 | kp_order_status_events | order RESTRICT; actor SET NULL | order/date; UNIQUE(order_id,event_sequence) | own safe history; service append only | append-only monotonic sequence | ORD-15..17 |
| 25 | kp_creator_financial_accounts | creator membership RESTRICT | UNIQUE(creator_id,currency) | creator masked own summary; finance/admin | inactive→active/suspended/closed; no direct writes | EARN-01..04 |
| 26 | kp_creator_earning_entries | account/creator/item/ledger RESTRICT; composite account+creator and item+creator FKs | UNIQUE(source_type,source_id,source_version,entry_type) | creator own statement view; finance/service write | verified-payment attribution; pending until cost/policy final; append-only adjustments; posting disabled pending approval | EARN-05..11 |
| 27 | kp_creator_balance_snapshots | account RESTRICT | UNIQUE(account_id,as_of); account/date | creator own projection; finance/admin | rebuildable projection, not financial authority | EARN-12..14 |
| 28 | kp_creator_earning_events | earning entry RESTRICT; actor SET NULL | entry/date; event idempotency | creator safe own history; service insert | append-only transition evidence | EARN-15..17 |
| 29 | kp_payout_events | batch/item RESTRICT; actor SET NULL | payout item/date; event idempotency | finance/admin; creator safe own events | append-only maker/checker/transfer history | PO-15..18 |
| 30 | kp_fulfilment_providers | admin actor auth RESTRICT | UNIQUE(provider_code); status/type | public safe provider summary; admin writes | pending→approved→suspended/retired | PROV-01..04 |
| 31 | kp_fulfilment_locations | provider RESTRICT; creator owner RESTRICT if creator-owned | provider/name; creator/status | assigned provider staff; owner creator; admin | active/inactive; historical snapshot | PROV-05..08 |
| 32 | kp_provider_services | provider RESTRICT | UNIQUE(provider,service_code); type/status | assigned provider read; admin writes | draft→active→suspended/retired; job snapshot | PROV-09..12 |
| 33 | kp_product_fulfilment_options | product/creator/service/location RESTRICT; product-creator composite FK | product/status; one active default/product | creator own draft read/manage; admin provider linkage | draft→active→retired; snapshot at order | FUL-12..16 |
| 34 | kp_production_jobs | item/creator/provider/service RESTRICT; item+creator composite FK; accepted quote composite FK | UNIQUE(order_item_id,job_sequence); creator/status; provider/status | creator own; assigned provider staff; admin | mandatory sequence; locked allocator enforces total non-cancelled quantity <= item quantity; accepted quote before production | PROD-01..09, PROD-16 |
| 35 | kp_fulfilment_handoffs | typed party FKs RESTRICT; exactly one typed source and destination; fulfilment/item/job RESTRICT | fulfilment/date; job; partial typed-destination indexes | creator/assigned provider; customer-safe status; admin | append-only custody evidence; no ownership transfer; no polymorphic party index | HAND-01..07 |
| 36 | kp_provider_staff_memberships | provider/user/inviter/activator RESTRICT | UNIQUE(provider_id,user_id); user/status | own membership read; admin-only mutations | invited→active→suspended/revoked | STAFF-01..06 |
| 37 | kp_production_quotes | job RESTRICT; UNIQUE(production_job_id,id) target for job(id,accepted_quote_id) | UNIQUE(job,quote_version); job/status | assigned provider submit; owning creator accept; admin read | immutable versions; revision invalidates acceptance | PROD-10..15 |
| 38 | kp_digital_assets | product/creator/variant composite FKs RESTRICT | unique object path; two partial active indexes; version scope | creator own metadata; admin quarantine; no anon/customer reads | draft→active→superseded/quarantined/tombstone | DIG-01..06 |
| 39 | kp_digital_entitlements | item/asset/creator composite FKs RESTRICT; audited guest link | UNIQUE(item,asset); customer/status; expiry | customer safe view; guest verified RPC; creator aggregate only | pending→active→suspended/revoked/expired | DIG-07..12 |
| 40 | kp_digital_access_events | entitlement RESTRICT; actor SET NULL | UNIQUE(entitlement,request,event_type) | safe customer history; creator aggregate; service insert | append-only; same transaction as transition | DIG-13..16 |
| 41 | kp_creator_discount_policies | creator/product composite FK RESTRICT; actors auth RESTRICT | partial unique creator-wide/product scope | creator read approved own; admin mutations | draft→approved→suspended/expired; approved immutable | DISC-01..07 |
| 42 | kp_platform_fee_policies | actor auth RESTRICT | UNIQUE(policy_key,version); no overlapping approved intervals | finance policy admin; creator applicable summary | draft→approved→retired; approved immutable | FEE-01..05 |
| 43 | kp_platform_fee_entries | item/policy/account/ledger RESTRICT; composite item+creator and account+creator FKs | UNIQUE(order_item_id); ledger transaction | creator own safe statement; finance read; service insert | one 5% assessment per paid item after approved POD cost; order-item fee posting only, never payout-time | FEE-06..15 |
| 44 | kp_provider_charge_allocations | payment attempt/order item/creator/ledger/order RESTRICT; composite item+creator and attempt+order FKs | UNIQUE(payment_attempt,order_item); creator/date | creator own safe statement; finance read; service insert | append-only largest-remainder allocation; sum reconciles exactly to actual provider charge; reversals by adjustment | PCOST-01..08 |

### 6.9 Existing catalogue prerequisites for composite ownership

The following are required candidate unique keys on the already-existing catalogue tables. They are **design prerequisites only**; do not apply them until the isolated database is checked for duplicates and the migration is separately approved.

| Existing table | Required candidate key | Why it is needed | Required child FK |
|---|---|---|---|
| `public.products` | UNIQUE (`id`, `creator_id`) | PostgreSQL needs a matching unique referenced key to enforce product and creator ownership together. | `kp_order_items(product_id, creator_id)`; also digital assets and creator discount policy scopes where applicable. |
| `public.product_variants` | UNIQUE (`id`, `product_id`) | Enforces that the chosen variant belongs to the selected product. | `kp_order_items(variant_id, product_id)`; cart items and digital assets where variant-scoped. |
| `kp_order_items` | UNIQUE (`id`, `creator_id`) | Carries the order item's creator boundary into dependent fulfilment, earnings, provider-cost and fee rows. | `kp_production_jobs(order_item_id,creator_id)`, `kp_creator_earning_entries(order_item_id,creator_id)`, `kp_platform_fee_entries(order_item_id,creator_id)`, and `kp_provider_charge_allocations(order_item_id,creator_id)`. |
| `kp_production_quotes` | UNIQUE (`production_job_id`, `id`) | Ensures the accepted quote belongs to the same production job. | `kp_production_jobs(id, accepted_quote_id)` to quote `(production_job_id, id)`. |

For `kp_order_items`, require non-null `creator_id` and `product_id` for catalogue-backed rows. Require `variant_id` when the order was for a variant; allow `variant_id IS NULL` only for a product model that genuinely has no variant. The composite product FK is `(product_id, creator_id) REFERENCES public.products(id, creator_id) ON DELETE RESTRICT`. The variant FK is `(variant_id, product_id) REFERENCES public.product_variants(id, product_id) ON DELETE RESTRICT`. Avoid overlapping constraints with contradictory NULL semantics.

The existing catalogue currently exposes unique `products(creator_id, slug)`, `product_variants(product_id, sku)`, and primary keys on `id`; those do **not** satisfy the composite referenced-key requirement. Add the required candidate keys before commerce FKs are installed. Check duplicates and existing FK dependencies in a read-only preflight first.

### 6.10 Independent structural review — resolved integrity rules

A fresh cross-pass compared all 44 table definitions, the 44-row matrix, the dependency waves, the candidate-key register and the actual catalogue preflight. These corrections are now normative:

1. **Actor deletion rules:** required actor/provenance references use ON DELETE RESTRICT. Nullable event/audit actor references use ON DELETE SET NULL so evidence survives account deletion. Explicit mappings: refunds requested/approved, commission and fee policy creators/approvers, payout batch creators/approvers, provider staff inviters, quote submitters and provider approvals = RESTRICT; ledger transaction created_by, idempotency actor, handoff confirmer, staff activator, quote decision actor and event actors = SET NULL. No FK is allowed to omit an explicit action.
2. **Order-item ownership keys:** `kp_order_items` exposes UNIQUE `(id,creator_id)`, `(id,order_id)` and `(id,variant_id)`. Product/creator and variant/product references are composite RESTRICT FKs. Nullable variant uses MATCH SIMPLE; a reservation cannot reference a product-level item without a variant.
3. **Cart and reservation integrity:** cart items use `(variant_id,product_id)` → product_variants `(id,product_id)`; reservations use `(order_item_id,order_id)` and `(order_item_id,variant_id)` → matching order-item keys.
4. **Fulfilment integrity:** fulfilment items carry order_id and creator_id and reference both fulfilment and order item using matching `(id,order_id,creator_id)` keys. Partial splits are allowed, but a locked allocator enforces aggregate active quantity not exceeding purchased quantity.
5. **Refund integrity:** refunds reference the same order as their payment attempt using `(payment_attempt_id,order_id)`; refund items carry order_id and reference both their refund and order item in that same order.
6. **Payout integrity:** payout destinations carry creator_id and composite-reference their creator financial account. Payout items composite-reference the same account/creator and destination/account/creator tuple.
7. **Provider integrity:** provider services expose UNIQUE `(id,provider_id)`; production jobs composite-reference the service and provider. A fulfilment option's service and location must resolve to the same approved provider, or to a creator-owned location, enforced in a locked privileged function.
8. **Quote integrity:** the sole quote parent key is UNIQUE `(production_job_id,id)`; the deferred job FK is `(id,accepted_quote_id)` → `(production_job_id,id)`. The former alternative ordering in the candidate-key note is superseded.
9. **Handoff integrity:** every typed source and destination party column has its own RESTRICT FK; exactly one source and one destination are populated. Handoffs carry order_item_id and composite-reference the fulfilment item and production job. If both are supplied, a locked function verifies both identify the same order item.
10. **Digital and fee integrity:** digital asset product/creator and nullable variant/product FKs are composite; digital assets expose UNIQUE `(id,creator_id)`; entitlements composite-reference item/creator and asset/creator. Fee entries composite-reference item/creator and financial-account/creator. Provider charge allocations composite-reference payment-attempt/order and item/creator.
11. **Nullable composite semantics:** MATCH SIMPLE is explicit whenever any child FK component may be NULL. Mandatory ownership tuples are NOT NULL. No partial null tuple may bypass a required tenant check.
12. **No undeclared polymorphic FK:** audit/outbox logical resource references remain deliberately non-FK and must be treated as opaque typed references; all typed ownership and party columns are real FKs.

### 6.11 Business-rule resolutions for schema freeze

These are the proposed implementation rules that close the previous design ambiguities. They do not activate any financial or operational feature.

**Chart of accounts and posting map**
- Use a versioned, finance-approved chart with separate accounts for processor clearing, bank cash, unallocated customer funds, creator payable, provider payable, platform service-fee revenue, provider-processing-charge clearing and refund/chargeback suspense. Do not seed accounts in the migration.
- On verified capture, debit processor clearing and credit unallocated customer funds for the gross captured amount.
- On item allocation, debit unallocated customer funds and credit creator payable before the separately allocated actual provider-processing charge, approved provider payable and platform service-fee revenue. The provider payable equals the creator-approved quote total; the platform fee is 5% of discounted paid merchandise less that same approved quote total. Once the actual provider charge is known, a separate balanced entry debits creator payable and credits processor clearing for the creator's allocated charge.
- The provider-charge entry is posted exactly once when the provider's actual charge is reconciled; if it was already included in the creator-payable allocation, do not post the separate debit again. When processor settlement arrives, debit bank cash and credit processor clearing. Payout and provider settlement debit the respective payable and credit bank cash. Refunds/chargebacks use linked reversing transactions and suspense; no posted entry is edited.
- Every posting map must balance per currency and reconcile to processor settlement and bank evidence. Exact account codes, tax treatment and finance sign-off are a pre-activation control, not a schema blocker.

**Creator earning timing, availability and loss**
- Verified payment immediately creates a pending creator earning/account event so the creator account updates after payment; it does not imply immediate payout.
- An item becomes payout-eligible only after all its fulfilment quantity is completed (digital entitlement active counts as completed), approved POD quote cost and actual payment-provider charges are final, and no refund/dispute/chargeback hold is open. It then enters the next 15th/30th Africa/Nairobi batch; February's second batch is the last calendar day. No arbitrary extra post-delivery hold is added.
- Refund/dispute/chargeback immediately places the affected item balance on hold. Confirmed refunds reverse the related fee and creator earning proportionally using compensating entries. Approved POD cost already incurred after creator approval remains a separately evidenced provider obligation; provider-caused rework is not charged to the creator.
- Never create a negative creator balance or automatically debit a creator's unrelated funds. Any unrecovered cost or disputed allocation goes to finance suspense and requires an audited human decision under the creator/provider terms. Failed/held amounts carry forward.

**Guest digital entitlement recovery**
- A guest grant uses the order's high-entropy secret hash plus a one-time verification challenge sent to the order's verified email or telephone; email address alone is never sufficient to claim or download.
- Challenge codes are single-use, expire after 10 minutes, are rate-limited (maximum five failed attempts per challenge and bounded resend), and are never stored in plaintext. Use the verified Supabase Auth OTP flow or an equivalent protected challenge service; do not create a new public table for OTPs.
- Linking a guest entitlement to a signed-in account requires proof of the guest secret and a fresh verified challenge, then an atomic audited identity transition. Preserve the original order/entitlement evidence; no direct client update.

**Retention and privacy schedule**
- Tax/accounting source records and supporting transaction evidence: retain at least five years from the end of the relevant reporting period where required by Tax Procedures Act section 23; extend for amended assessments, open proceedings, legal holds or other applicable law. Keep only minimum identity data required to support the record.
- Delivery addresses and operational contact details: retain while fulfilment/dispute handling requires them; review 90 days after order closure, then delete or irreversibly anonymise unless a documented legal, tax or dispute hold applies. Historical order snapshots must not be retained with unnecessary personal detail.
- Raw payment webhook payloads and temporary provider diagnostics: retain 90 days after successful reconciliation, then delete/redact; retain event IDs, hashes, status and non-sensitive reconciliation evidence with accounting records as required.
- Digital access/security events: retain 12 months for abuse investigation, then aggregate or pseudonymise; extend only for a documented incident/legal hold.
- Privileged commerce audit events: retain with the associated financial/tax record for the applicable statutory period where they evidence that record; other security/admin events receive an annual necessity review and a 24-month default before anonymisation.
- Apply a documented legal-hold override, quarterly disposal review, access logging and secure deletion. The schedule is a design default and must be checked by the appointed Kenyan privacy/tax adviser before activation.

**Mixed fulfilment grouping**
- Create separate fulfilments per order, creator, fulfilment mode and provider/location combination. Never mix digital with physical, pickup with delivery, or different creators in one fulfilment.
- One order item may be split across fulfilments and production jobs; quantity allocation is serialized and the sum of active allocations cannot exceed the purchased quantity. Each fulfilment item snapshots creator, order, provider/service/location and customer delivery choice.
- Delivery arrangements and charges remain outside the platform; no platform distance calculation, shipping fee or delivery margin.

**Provider quote and margin treatment**
- Every quote visibly separates production cost, provider margin and total quote. The creator explicitly accepts the complete total before production; quote revisions supersede prior acceptance.
- The approved POD cost deducted from creator sale proceeds is the full accepted quote total, including the separately disclosed provider margin. The 5% platform charge is calculated only after this full approved cost is removed. The platform does not add or retain provider margin.
- Provider margin is owed to the provider under the accepted quote; it is not a second platform fee. No production begins without a current accepted quote and a matching job.

### 7.1 Global security and lifecycle tests

| Test ID | Invariant | Expected result |
|---|---|---|
| SEC-01 | Anonymous cannot read carts, orders, payments, refunds, ledger, earnings, payouts, entitlements or asset metadata | No rows / permission denied |
| SEC-02 | Customer A cannot read or mutate customer B records | Denied |
| SEC-03 | Creator A cannot read creator B order items, inventory movements, earnings or fulfilments | Denied |
| SEC-04 | Provider staff cannot access another provider or unassigned work | Denied |
| SEC-05 | Provider staff cannot invite, change, suspend or revoke memberships | Denied |
| SEC-06 | Only marketplace admins manage provider memberships and platform policies | Admin only |
| SEC-07 | Creator cannot approve own payout, discount policy, fee policy or production quote | Denied |
| SEC-08 | Browser roles cannot write ledger, payout, fee, payment webhook or audit tables | Denied |
| SEC-09 | Privileged functions enforce caller role, fixed search_path, ownership and idempotency | Unauthorized call has no side effect |
| SEC-10 | Least-privilege grants remain after clean migration/reset | Exact grants only |
| LIF-01 | Every transition follows its declared state graph | Invalid transition rejected |
| LIF-02 | Terminal states cannot be reopened by client mutation | Denied |
| LIF-03 | Duplicate command/event does not repeat a transition | Original result returned |
| LIF-04 | Append-only ledger and event records cannot be updated/deleted | Denied |
| LIF-05 | State, ledger, audit and outbox writes commit or roll back together | Atomic rollback |
| LIF-06 | Payout calendar uses Africa/Nairobi, 15th/30th and February month-end | Date fixtures pass |

### 7.2 Domain test coverage
- Cart/order: CART-01..07 and ORD-01..17 — identity XOR, guest hash, ownership/merge, active published product, price/discount snapshots, KES arithmetic, pickup/delivery location, mixed-creator order, composite ownership, immutable history.
- Payment/inventory: PAY-01..14 and INV-01..09 — signature/reference/amount/currency, duplicate webhook, replay, unknown reference, 20-minute reservation, last-unit race, exactly-once consume/release, late-payment stock exception.
- Fulfilment/refunds: FUL-01..16, REF-01..12, HAND-01..07 — creator separation, partial allocation, provider assignment, quote approval, typed custody parties, refund cap/allocation and provider reconciliation.
- Ledger/earnings/payout: LED-01..14, EARN-01..17, PO-01..18, FEE-01..15 and PCOST-01..08 — balanced ledger, immutable reversal, earning trigger (posting disabled until approved), commission disabled; 5% once on paid creator sales after approved POD cost, half-up rounding; actual provider charges separately allocated, held carry-forward, maker-checker, February date, destination verification, idempotent retries.
- Digital/discount: DIG-01..16, DISC-01..07 — private storage, asset ownership/version, identity XOR, verified payment grant, duplicate webhook, guest verification/link audit, refund revocation, no public URL, admin-only discount approval, cap/floor/expiry/overlap.
- Provider/security: PROV-01..12, STAFF-01..06, PCOST-01..08, SEC-01..10, LIF-01..06 — provider assignment, staff access, admin membership control, RLS matrix, least privilege, append-only events and state transitions.

### 7.3 Remaining release authorizations (not unresolved design blockers)

The design questions above are now specified in sections 6.10–6.11. The following controls remain mandatory before feature activation or hosted application; they do not require changing the schema design again:
1. Finance owner signs the versioned chart of accounts, tax treatment and journal posting map before any earning/fee/ledger posting is enabled.
2. Kenyan privacy/tax adviser or designated compliance owner approves the retention schedule and lawful-basis mapping before personal data is processed in commerce.
3. Provider and creator commercial terms incorporate the disclosed production-cost/provider-margin split and refund/chargeback handling before quotes or production jobs are enabled.
4. A disposable PostgreSQL 17 test clone repeats the candidate-key duplicate/orphan/dependency preflight before any migration SQL is applied.
5. The user explicitly approves migration authoring and, separately, any hosted isolated-project application. No approval is implied by this review.

