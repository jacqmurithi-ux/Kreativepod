# KREATIVE POD — consolidated 43-table commerce schema baseline

**Status:** Reconstructed review draft; not an authoritative transcription of the earlier 37-table response.  
**Repository:** `jacqmurithi-ux/Kreativepod`, branch `feat/creator-revenue-model`, draft PR #14.  
**Scope:** Isolated KREATIVE POD project only.  
**Prohibited at this stage:** SQL migrations, hosted database writes, checkout/payment activation, fulfilment activation, earning postings, payout execution, merge, deployment or changes to Timau Union FC.

## 1. Provenance and confidence

The 37-table register below is recovered from the prior discussion. The earlier response beginning “Shared schema conventions” is not fully retrievable verbatim and later revisions contain conflicting fee and schema details. Accordingly:

- Table names and order are **recovered**.
- Field-level definitions below are **reconstructed proposals**, not quotations from the earlier response.
- Existing catalogue and identity integration is based on the inspected isolated-project migrations and catalog metadata.
- The six later tables (38–43) are taken from the revenue/digital supplement, with corrections recorded below.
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
- The latest approved platform payout service fee is **5%**, deducted once from eligible creator payout at payout time, not at checkout. KSh 2,000 eligible payout -> KSh 100 fee -> KSh 1,900 creator net before any separately authorized provider charge. Held/ineligible amounts carry forward. No hidden second commission.
- Digital product fulfilment is included. Digital files are private; access is entitlement-checked and time-limited. Refund/dispute controls can suspend/revoke access.
- Subscriptions and paid promotion are future-only, not activated in this scope.
- Provider charges must be separately disclosed and their payer remains a review gate; do not silently deduct them from creator proceeds.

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
- Unique (cart_id, variant_id); index (product_id). Validate variant belongs to product and product remains purchasable.
- RLS: no direct guest access; signed-in owner may read; mutations through cart RPC. Lifecycle is cart-scoped; conversion snapshots items into order_items and never references cart rows as financial history.

### 3. `kp_orders`
- Columns: `id uuid PK`, `order_number text unique not null`, `customer_user_id uuid null FK auth.users SET NULL`, `guest_contact_name text`, `guest_email citext`, `guest_phone text`, `guest_access_secret_hash bytea`, `currency char(3) not null`, `merchandise_subtotal_minor bigint`, `discount_total_minor bigint`, `total_minor bigint`, `delivery_method text` (pickup/delivery), `delivery_location_snapshot jsonb null`, `status text`, `payment_status text`, `placed_at`, `created_at`, `updated_at`.
- Checks: KES only; all totals nonnegative; total = subtotal - discount; delivery location required only for delivery; one customer identity mode (user or verified guest contact/token).
- Indexes: unique order_number; (customer_user_id, created_at desc); (status, created_at).
- RLS: customer sees own order through safe view/RPC; guest via verified server flow; admins support access. No client writes.
- Lifecycle: pending_payment -> paid/failed/cancelled/expired; fulfilment status is tracked separately. One order can contain multiple creators.

### 4. `kp_order_items`
- Columns: `id uuid PK`, `order_id uuid FK kp_orders RESTRICT`, `creator_id uuid FK creator_memberships RESTRICT`, `product_id uuid null FK products RESTRICT`, `variant_id uuid null FK product_variants RESTRICT`, `product_name_snapshot text`, `product_type_snapshot text`, `sku_snapshot text null`, `variant_name_snapshot text`, `quantity integer > 0`, `unit_price_minor bigint`, `list_subtotal_minor bigint`, `discount_minor bigint`, `merchandise_total_minor bigint`, `currency char(3)`, `discount_policy_id uuid null FK kp_creator_discount_policies RESTRICT`, `created_at`.
- Checks: monetary arithmetic reconciles; product/variant snapshot required even if catalogue references later become null under an approved archival policy. Prefer RESTRICT FKs; never cascade-delete order history.
- Indexes: (order_id), (creator_id, created_at desc), (product_id).
- RLS: customer reads via own order; creator reads own item snapshots only; no direct writes.
- Immutable after order placement except audited correction/reversal records.

### 5. `kp_payment_attempts`
- Columns: `id uuid PK`, `order_id uuid FK kp_orders RESTRICT`, `provider text`, `provider_reference text null`, `idempotency_key text unique`, `amount_minor bigint`, `currency char(3)`, `status text` (created, pending, succeeded, failed, expired, reversed), `request_fingerprint text`, `provider_response jsonb` (redacted), `initiated_at`, `completed_at`, `created_at`.
- Unique provider/reference where non-null; index (order_id, created_at desc), (status, created_at).
- RLS: no direct client access; customer-safe status through order view/RPC; provider callbacks handled server-side.
- One active attempt per order unless an explicit retry policy allows a new attempt. Never trust client amount/currency.

### 6. `kp_payment_webhook_events`
- Columns: `id uuid PK`, `provider text`, `provider_event_id text`, `provider_reference text`, `event_type text`, `payload_hash text`, `signature_valid boolean`, `received_at`, `processed_at`, `processing_status text`, `failure_code text null`, `redacted_payload jsonb`.
- Unique (provider, provider_event_id); indexes (provider_reference), (processing_status, received_at).
- RLS: service/admin only; append-only payload evidence; secrets and sensitive payment credentials never stored.
- Verify signature, amount, currency, reference and order state before a single idempotent payment transition.

### 7. `kp_inventory_reservations`
- Columns: `id uuid PK`, `order_id uuid FK kp_orders RESTRICT`, `order_item_id uuid FK kp_order_items RESTRICT`, `variant_id uuid FK product_variants RESTRICT`, `quantity integer > 0`, `status text` (reserved, consumed, released, expired), `reserved_at`, `expires_at`, `consumed_at null`, `released_at null`, `release_reason text null`.
- Indexes (variant_id, status, expires_at), (order_id), unique active reservation per order item.
- RLS: no client writes; creator may see own stock movement through safe view; server only mutates.
- Reserve atomically against inventory in same transaction as order placement; 20-minute expiry; consume on verified success; release on failure/cancel/expiry. Late payment requires fresh stock validation and exception handling.

### 8. `kp_fulfilments`
- Columns: `id uuid PK`, `order_id uuid FK kp_orders RESTRICT`, `creator_id uuid FK creator_memberships RESTRICT`, `provider_id uuid null FK kp_fulfilment_providers RESTRICT`, `location_id uuid null FK kp_fulfilment_locations RESTRICT`, `delivery_method text` (pickup/delivery/digital), `status text`, `customer_location_snapshot jsonb null`, `customer_instructions text null`, `ready_at null`, `completed_at null`, `created_at`, `updated_at`.
- Indexes (order_id), (creator_id, status, created_at), (provider_id, status).
- RLS: customer reads own fulfilment; creator reads own; assigned provider staff only assigned provider records; admin oversight. Writes via fulfilment functions.
- One order may have separate fulfilments per creator and delivery mode.

### 9. `kp_fulfilment_items`
- Columns: `id uuid PK`, `fulfilment_id uuid FK kp_fulfilments RESTRICT`, `order_item_id uuid FK kp_order_items RESTRICT`, `quantity integer > 0`, `status text`, `created_at`, `updated_at`.
- Unique (fulfilment_id, order_item_id); index (order_item_id).
- RLS inherited from parent fulfilment and creator ownership; no client writes.
- Supports partial quantity splits; item quantity cannot exceed unallocated order-item quantity across active fulfilments.

### 10. `kp_refunds`
- Columns: `id uuid PK`, `order_id uuid FK kp_orders RESTRICT`, `payment_attempt_id uuid FK kp_payment_attempts RESTRICT`, `provider_refund_reference text null`, `idempotency_key text unique`, `amount_minor bigint > 0`, `currency char(3)`, `reason_code text`, `status text` (requested, approved, processing, succeeded, failed, cancelled), `requested_by uuid FK auth.users`, `approved_by uuid null FK auth.users`, `created_at`, `completed_at null`.
- Unique provider refund reference where present; indexes (order_id, created_at), (status, created_at).
- RLS: customer-safe refund status; creator only sees own item allocations; admin/finance controls approve; service executes provider call.
- Cumulative successful/pending refunds cannot exceed captured amount. Maker-checker for refund approval.

### 11. `kp_refund_items`
- Columns: `id uuid PK`, `refund_id uuid FK kp_refunds RESTRICT`, `order_item_id uuid FK kp_order_items RESTRICT`, `quantity integer > 0`, `amount_minor bigint > 0`, `currency char(3)`, `created_at`.
- Unique (refund_id, order_item_id); index (order_item_id).
- RLS inherited from refund/order ownership; no client writes.
- Allocation totals must equal refund amount and not exceed refundable balance for each item. Reversals use ledger entries, not deletion.

### 12. `kp_ledger_accounts`
- Columns: `id uuid PK`, `account_code text unique`, `name text`, `account_type text` (asset, liability, equity, revenue, expense), `currency char(3)`, `owner_creator_id uuid null FK creator_memberships RESTRICT`, `is_system boolean`, `status text`, `created_at`.
- Unique (owner_creator_id, account_code) with NULL-safe system-account strategy; index (account_type, currency).
- RLS: finance/admin read; creators see only account summaries for own account; no client writes.
- Chart of accounts is seeded/version-controlled only after finance approval. Accounts are never deleted once referenced.

### 13. `kp_ledger_transactions`
- Columns: `id uuid PK`, `transaction_type text`, `source_type text`, `source_id uuid`, `idempotency_key text unique`, `currency char(3)`, `status text` (posted, reversed), `effective_at timestamptz`, `posted_at timestamptz`, `reversal_of uuid null FK self RESTRICT`, `metadata jsonb`, `created_by uuid null FK auth.users`, `created_at`.
- Indexes (source_type, source_id), (effective_at), (transaction_type, posted_at).
- RLS: finance/admin read; creators only safe own financial statements; insert via ledger posting function only.
- A transaction posts atomically with >=2 entries and balanced debits/credits per currency. Reversal is a new linked transaction.

### 14. `kp_ledger_entries`
- Columns: `id uuid PK`, `transaction_id uuid FK kp_ledger_transactions RESTRICT`, `account_id uuid FK kp_ledger_accounts RESTRICT`, `creator_id uuid null FK creator_memberships RESTRICT`, `side text` (debit/credit), `amount_minor bigint > 0`, `currency char(3)`, `memo text`, `created_at`.
- Indexes (transaction_id), (account_id, created_at), (creator_id, created_at).
- RLS: finance/admin read; creator sees own attributable entries; immutable; no client writes.
- Sum debits = sum credits per transaction and currency; ledger entries cannot be updated/deleted.

### 15. `kp_commission_policies`
- Columns: `id uuid PK`, `policy_key text`, `version integer`, `status text` (draft, approved, retired, disabled), `rate_basis_points integer`, `calculation_base text`, `currency char(3)`, `effective_from timestamptz`, `effective_to timestamptz null`, `created_by uuid FK auth.users`, `approved_by uuid null FK auth.users`, `approved_at null`, `created_at`.
- Unique (policy_key, version); prevent overlapping approved intervals.
- RLS: finance/admin only; creators may see explicit public summary if policy ever enabled; no client writes.
- Current decision: commission disabled. This table is retained for explicit future policy versioning; no commission row is active and no commission is deducted in addition to the 5% payout fee.

### 16. `kp_commission_entries`
- Columns: `id uuid PK`, `order_item_id uuid FK kp_order_items RESTRICT`, `creator_id uuid FK creator_memberships RESTRICT`, `policy_id uuid FK kp_commission_policies RESTRICT`, `ledger_transaction_id uuid FK kp_ledger_transactions RESTRICT`, `base_minor bigint`, `rate_basis_points integer`, `commission_minor bigint`, `currency char(3)`, `status text` (pending, posted, reversed), `created_at`.
- Unique (order_item_id, policy_id); indexes (creator_id, created_at), (ledger_transaction_id).
- RLS finance/admin only; append-only; no creator/client writes.
- Dormant while commission policy is disabled. Must not be used to implement the 5% payout service fee.

### 17. `kp_payout_destinations`
- Columns: `id uuid PK`, `creator_financial_account_id uuid FK kp_creator_financial_accounts RESTRICT`, `provider text`, `protected_destination_reference text`, `ownership_verified boolean`, `verified_at null`, `status text` (pending_verification, verified, suspended, retired), `is_default boolean`, `created_at`, `updated_at`.
- Unique (provider, protected_destination_reference); one default verified destination per creator account (partial unique index).
- RLS: creator can see masked destination metadata and request changes; only privileged provider verification functions set verified state; finance/admin oversight.
- Reverify destination changes; store provider reference only, never raw account credentials. A changed destination requires separate authorization.

### 18. `kp_payout_batches`
- Columns: `id uuid PK`, `schedule_date date`, `timezone text default 'Africa/Nairobi'`, `currency char(3)`, `status text` (scheduled, preparing, pending_approval, approved, processing, completed, failed, cancelled), `idempotency_key text unique`, `created_by uuid null FK auth.users`, `approved_by uuid null FK auth.users`, `approved_at null`, `started_at null`, `completed_at null`, `created_at`.
- Unique (schedule_date, currency); index (status, schedule_date).
- RLS finance/admin only; no creator writes.
- Batch snapshots eligible balances at schedule cutoff. 15th/30th schedule, February second date = last calendar day. Approval and execution separated.

### 19. `kp_payout_items`
- Columns: `id uuid PK`, `batch_id uuid FK kp_payout_batches RESTRICT`, `creator_financial_account_id uuid FK kp_creator_financial_accounts RESTRICT`, `creator_id uuid FK creator_memberships RESTRICT`, `destination_id uuid FK kp_payout_destinations RESTRICT`, `currency char(3)`, `eligible_base_minor bigint`, `fee_policy_id uuid FK kp_platform_fee_policies RESTRICT`, `fee_basis_points integer`, `platform_fee_minor bigint`, `provider_charge_minor bigint default 0`, `creator_net_minor bigint`, `status text`, `provider_transfer_reference text null`, `idempotency_key text unique`, `ledger_transaction_id uuid null FK kp_ledger_transactions RESTRICT`, `created_at`, `paid_at null`.
- Unique (batch_id, creator_financial_account_id); unique provider reference where non-null. Index (creator_id, status).
- RLS finance/admin; creator reads own payout statement; no client writes.
- Snapshot policy/rate/base and net once; no duplicate transfer. Held/failed amounts carry forward. Fee entry is linked by its own unique payout_item_id; avoid circular mandatory FK.

### 20. `kp_idempotency_keys`
- Columns: `id uuid PK`, `scope text`, `key_hash text`, `actor_user_id uuid null FK auth.users`, `request_hash text`, `resource_type text`, `resource_id uuid null`, `status text` (processing, completed, failed), `response_snapshot jsonb null`, `expires_at timestamptz`, `created_at`, `updated_at`.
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
- Columns: `id uuid PK`, `customer_user_id uuid null FK auth.users SET NULL`, `guest_order_id uuid null FK kp_orders RESTRICT`, `label text null`, `recipient_name text`, `phone text`, `address_text text`, `town text`, `county text`, `country_code char(2) default 'KE'`, `delivery_instructions text null`, `is_default boolean`, `created_at`, `updated_at`.
- Index (customer_user_id); enforce one default per signed-in customer. Guest addresses are order-scoped, not reusable.
- RLS user reads/updates own saved addresses; guest address access through verified order; creators/providers receive only order-specific location snapshot needed for fulfilment.
- Address copied to order/fulfilment snapshot; later edits do not alter placed orders.

### 24. `kp_order_status_events`
- Columns: `id uuid PK`, `order_id uuid FK kp_orders RESTRICT`, `from_status text null`, `to_status text`, `actor_user_id uuid null FK auth.users SET NULL`, `source text`, `reason_code text null`, `request_id uuid`, `created_at`.
- Index (order_id, created_at); unique (request_id) for a single state-change command.
- RLS customer sees safe events for own order; creator sees relevant order items; admin full; append-only.
- Event inserted atomically with order state transition.

### 25. `kp_creator_financial_accounts`
- Columns: `id uuid PK`, `creator_id uuid FK creator_memberships RESTRICT`, `currency char(3) default 'KES'`, `status text` (inactive, active, suspended, closed), `opened_at`, `closed_at null`, `created_at`, `updated_at`.
- Unique (creator_id, currency); index (status, creator_id).
- RLS creator reads own summary; finance/admin controls status; no client writes.
- Account is a financial identity, not the balance authority; balances reconcile to immutable ledger/earning entries.

### 26. `kp_creator_earning_entries`
- Columns: `id uuid PK`, `creator_financial_account_id uuid FK kp_creator_financial_accounts RESTRICT`, `creator_id uuid FK creator_memberships RESTRICT`, `order_item_id uuid FK kp_order_items RESTRICT`, `source_ledger_transaction_id uuid FK kp_ledger_transactions RESTRICT`, `currency char(3)`, `gross_merchandise_minor bigint`, `discount_minor bigint`, `approved_pod_cost_minor bigint default 0`, `creator_entitlement_minor bigint`, `status text` (pending, held, available, paid, reversed), `eligible_at null`, `created_at`.
- Unique (order_item_id, entry_type/source version) to prevent duplicate credit; index (creator_id, status, created_at).
- RLS creator reads own entries; no direct writes; finance/admin read. Immutable; adjustments/reversals are separate linked entries.
- Attribution after verified payment; deduct only the relevant approved POD production cost before determining creator entitlement. The 5% payout fee is not deducted here. Exact gross/discount allocation, earning hold timing and POD accounting require approval before posting is activated.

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
- Columns: `id uuid PK`, `provider_name text`, `provider_type text` (production, storage, pickup, delivery, digital), `status text` (pending, active, suspended, retired), `contact_snapshot jsonb`, `created_at`, `updated_at`.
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
- Unique (provider_id, service_code); index (service_type, status).
- RLS provider staff read own services; only marketplace admins create/approve/change provider services.
- Changes version or retire services; existing jobs retain service snapshot.

### 33. `kp_product_fulfilment_options`
- Columns: `id uuid PK`, `product_id uuid FK products RESTRICT`, `creator_id uuid FK creator_memberships RESTRICT`, `fulfilment_mode text` (creator_stock, provider_stock, made_to_order, digital, pickup, delivery), `provider_service_id uuid null FK kp_provider_services RESTRICT`, `location_id uuid null FK kp_fulfilment_locations RESTRICT`, `is_default boolean`, `status text`, `created_at`, `updated_at`.
- Index (product_id, status), (creator_id, status); one active default per product. Validate product belongs to creator; digital mode only for digital product; physical options only for physical.
- RLS creator read/manage own options subject to product lifecycle; provider staff read assigned jobs only; admin controls provider linkage.
- Option snapshot copied to fulfilment at order time.

### 34. `kp_production_jobs`
- Columns: `id uuid PK`, `order_item_id uuid FK kp_order_items RESTRICT`, `creator_id uuid FK creator_memberships RESTRICT`, `provider_id uuid FK kp_fulfilment_providers RESTRICT`, `provider_service_id uuid FK kp_provider_services RESTRICT`, `quantity integer > 0`, `specification_snapshot jsonb`, `status text` (requested, quoted, awaiting_creator_approval, approved, in_production, quality_check, completed, cancelled, disputed), `accepted_quote_id uuid null`, `received_at null`, `started_at null`, `completed_at null`, `created_at`, `updated_at`.
- Indexes (order_item_id), (creator_id, status), (provider_id, status). Add composite unique (id, accepted_quote_id) support key only if required by final FK design.
- RLS creator sees own jobs and approves own quote; provider staff see assigned provider jobs and update operational stages only; admin oversight. No provider can approve creator quotation.
- Creator approval is required before production. Provider custody of creator-owned stock begins only after recorded handoff/receipt. Split jobs allowed only if allocated quantities never exceed order item quantity (business confirmation remains required).

### 35. `kp_fulfilment_handoffs`
- Columns: `id uuid PK`, `fulfilment_id uuid FK kp_fulfilments RESTRICT`, `fulfilment_item_id uuid null FK kp_fulfilment_items RESTRICT`, `production_job_id uuid null FK kp_production_jobs RESTRICT`, `from_party_type text`, `from_party_id uuid`, `to_party_type text`, `to_party_id uuid`, `quantity integer > 0`, `handoff_type text` (custody_in, custody_out, pickup, dispatch, delivery), `status text`, `proof_reference text null`, `confirmed_by uuid null FK auth.users`, `confirmed_at null`, `created_at`.
- Indexes (fulfilment_id, created_at), (production_job_id), (to_party_type, to_party_id).
- RLS creator and assigned provider staff see relevant handoffs; customer sees customer-safe completion status; append-only confirmations.
- Custody changes only on bilateral/authorized confirmation; append correction event rather than rewrite proof.

### 36. `kp_provider_staff_memberships`
- Columns: `id uuid PK`, `provider_id uuid FK kp_fulfilment_providers RESTRICT`, `user_id uuid FK auth.users RESTRICT`, `role text` (provider_manager, production_operator, fulfilment_operator, read_only), `status text` (invited, active, suspended, revoked), `invited_by uuid FK auth.users`, `activated_by uuid null FK auth.users`, `created_at`, `updated_at`, `revoked_at null`.
- Unique (provider_id, user_id); indexes (user_id, status), (provider_id, status).
- RLS staff can read own membership and assigned provider work; only marketplace admins can invite, activate, suspend, revoke or change role. Provider managers cannot self-manage membership.
- Each staff identity is an individual auth user; never share credentials. Revocation immediately removes provider-scoped access.

### 37. `kp_production_quotes`
- Columns: `id uuid PK`, `production_job_id uuid FK kp_production_jobs RESTRICT`, `quote_version integer > 0`, `currency char(3) default 'KES'`, `production_cost_minor bigint >= 0`, `provider_margin_minor bigint >= 0`, `total_quote_minor bigint >= 0`, `line_items jsonb`, `valid_until timestamptz`, `status text` (draft, submitted, accepted, rejected, expired, superseded), `submitted_by uuid FK auth.users`, `creator_decision_by uuid null FK auth.users`, `creator_decision_at null`, `created_at`.
- Unique (production_job_id, quote_version); index (production_job_id, status). Check total = production cost + disclosed provider margin; quote line items must be validated structured data, not arbitrary executable content.
- RLS assigned provider staff may submit quotes; only owning creator may accept/reject; marketplace admin can inspect. No creator can accept another creator's quote.
- Quotes are immutable versions. Job's accepted_quote_id must use a composite FK proving quote belongs to that job; add it after both tables exist. Production job cannot enter in_production without accepted quote.

## 5. Additional tables 38–43

The six additions are specified in `revenue-digital-schema-supplement.md` and form part of this baseline:

38. `kp_digital_assets`
39. `kp_digital_entitlements`
40. `kp_digital_access_events`
41. `kp_creator_discount_policies`
42. `kp_platform_fee_policies`
43. `kp_platform_fee_entries`

Their field-level specification is incorporated by reference, subject to the corrections and unresolved gates below. The supplement is not to be treated as an independently approved migration specification.

## 6. Cross-table integrity corrections required before schema freeze

1. **Paid order history:** `kp_order_items`, refunds, ledger, earnings and payout records must not be cascade-deleted from catalogue/product changes. Use RESTRICT or nullable archival references with complete snapshots.
2. **Composite ownership:** add candidate unique keys such as `products(id, creator_id)`, `product_variants(id, product_id)`, `kp_order_items(id, creator_id)`, and `kp_production_quotes(id, production_job_id)` where needed, then composite FKs to enforce parent/child tenant consistency. Do not rely only on application checks.
3. **Quote/job cycle:** create jobs and quotes first, then add nullable composite FK from (job.id, job.accepted_quote_id) to quote (production_job_id, id), with a unique matching key. The job cannot enter production until accepted quote is set and belongs to that job.
4. **Digital asset active version:** use two partial unique indexes: one on product_id where variant_id IS NULL and status='active'; another on (product_id, variant_id) where variant_id IS NOT NULL and status='active'. Do not use a colliding COALESCE UUID sentinel.
5. **Digital entitlement identity:** enforce exactly one of customer_user_id and guest_access_secret_hash, unless a deliberately designed account-linking transition explicitly supports both. Guest secret hashes must be high entropy and verified server-side.
6. **Discount policy scope:** product-specific policy must prove product.creator_id = policy.creator_id via composite FK or serialized privileged approval function. Prevent overlapping approved effective periods for the same creator and scope.
7. **Payout fee:** one fee per payout item, 500 basis points only when an approved policy is effective. Use PostgreSQL numeric arithmetic and explicit half-up minor-unit rounding; never float. Fee = round_half_up(eligible_base * basis_points / 10000); net = base - fee - separately approved provider charge. If no approved policy exists, block payout calculation.
8. **Payout item policy reference:** a draft payout item may be assembled before fee assessment; require the policy snapshot before approval/processing, not at initial row creation. Fee-entry unique payout_item_id is authoritative; avoid circular mandatory references.
9. **Earning attribution:** verified payment is the intended credit trigger; deduct only the approved POD production cost attributable to that item. Do not deduct the 5% payout fee until payout. Exact earnings base, hold timing and loss allocation need signed policy before enabling postings.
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

G. **Payout preparation:** snapshot eligible available creator balance at cutoff; exclude held amounts; create one item per creator account and scheduled batch; reserve payable amount atomically. Fee policy and exact fee snapshot required before approval.

H. **Payout approval/execution:** maker-checker approval; verify destination ownership/status; calculate 5% fee once using integer numeric half-up rounding; create balanced ledger posting and fee entry idempotently; execute provider transfer; reconcile authoritative transfer result. Failure/retry must not double debit or double assess fee.

I. **Digital download:** verify user or guest entitlement, order payment and asset state; create access event; issue short-lived signed URL; never persist URL or expose private storage path. Suspension/revocation is immediate at the entitlement check boundary.

## 9. Unresolved approval gates — block schema freeze

1. Confirm whether one order item can produce multiple production jobs/split quantities or exactly one.
2. Confirm who bears payment-provider charges; no default is assumed.
3. Approve exact chart of accounts and ledger posting map for payment capture, POD cost, creator payable, platform fee, refunds, provider charges and payout clearing.
4. Approve exact creator earning formula and hold/availability timing, including refund/chargeback loss allocation. The design trigger remains verified payment; actual posting stays disabled until approval.
5. Confirm whether POD provider margin is a separately disclosed production quote component and who receives it.
6. Confirm guest digital entitlement recovery and account-linking process.
7. Confirm retention/privacy schedule for webhook payloads, addresses, audit records and digital access events.
8. Confirm provider service/location ownership and whether a fulfilment can mix pickup and delivery items.
9. Review all candidate composite FK parent keys and partial unique indexes against actual live catalogue constraints.
10. Confirm that the 5% payout fee policy is approved for this release and that provider charges are not silently netted from creators.

## 10. Release boundary

This document is a reconstructed design baseline only. It does not create or apply SQL, seed policies, enable checkout, initiate payment requests, accept provider callbacks, post earnings, create digital grants, fulfil orders, calculate production charges for live jobs, or execute payouts. PR #14 remains draft/unmerged. Isolated KREATIVE POD only; Timau Union FC production and its existing shop remain untouched.
