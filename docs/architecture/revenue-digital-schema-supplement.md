# KREATIVE POD revenue and digital fulfilment schema supplement

**Status:** Review specification only, attached to draft PR #14.  
**Target:** Isolated KREATIVE POD project only.  
**Not authorized:** Migration creation/application, hosted database writes, checkout, payment processing, production, fulfilment, earning posting, payout execution, subscriptions, or paid promotion.

This supplement extends the previously discussed 37-table commerce register. It does not silently alter the existing catalogue tables or deploy any schema. The register becomes **43 logical tables** if all six additions below are approved: three digital-fulfilment tables, one discount-policy table, and two payout-fee tables. Existing catalogue tables remain the source of product, variant and stock truth.

## 1. Existing catalogue integration (read-only baseline)

The isolated catalogue currently uses:

- `public.products(id, creator_id, category_id, slug, name, description, product_type, status, currency, base_price_minor, compare_at_price_minor, published_at, created_at, updated_at)`.
- `public.product_variants(id, product_id, sku, name, price_minor, attributes, is_active, created_at)`.
- `public.inventory(variant_id, quantity_on_hand, quantity_reserved, updated_at)`.
- `public.creator_memberships(user_id, status, approved_by, ...)`.

Commerce records must snapshot product/variant identity, title, SKU, product type, creator, currency and price at order time. They must not rely on mutable catalogue rows to reconstruct a paid order. Historical order-item references to products and variants must use deletion-restricting references (or nullable references plus complete snapshots); never cascade-delete paid order history. Product/variant deletion and inventory changes must not erase financial history.

No assumption is made that creators can edit inventory for published products. Reservation and stock consumption must run through a narrowly privileged server transaction that checks the existing creator/product relationship and inventory constraints.

## 2. Register additions

| Register no. | Table | Purpose |
|---:|---|---|
| 38 | `kp_digital_assets` | Private, versioned digital files owned by a creator's digital product |
| 39 | `kp_digital_entitlements` | Per-order-item access grants to digital assets |
| 40 | `kp_digital_access_events` | Append-only audit of grants, downloads, suspensions and revocations |
| 41 | `kp_creator_discount_policies` | Platform-approved creator/product discount limits |
| 42 | `kp_platform_fee_policies` | Immutable, versioned 5% payout service-fee policy |
| 43 | `kp_platform_fee_entries` | One fee snapshot per payout item, linked to ledger posting |

The original 37-table register remains the foundation for carts, orders, payment attempts, reservations, fulfilment, refunds, ledger, creator earnings, payouts, providers, staff and production quotes. The six additions are necessary to represent the later digital fulfilment and payout-fee decisions without burying financial or access state in JSON.

## 3. Table specifications

### 38. `kp_digital_assets`

**Purpose:** Metadata for creator-owned digital product files. File bytes remain in a private Supabase Storage bucket; this table stores no public URL or permanent signed URL.

**Columns**
- `id uuid primary key default gen_random_uuid()`
- `product_id uuid not null references public.products(id) on delete restrict`
- `variant_id uuid null references public.product_variants(id) on delete restrict`
- `creator_id uuid not null references public.creator_memberships(user_id) on delete restrict`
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
- `order_item_id uuid not null references kp_order_items(id) on delete restrict`
- `digital_asset_id uuid not null references kp_digital_assets(id) on delete restrict`
- `creator_id uuid not null references public.creator_memberships(user_id) on delete restrict`
- `customer_user_id uuid null references auth.users(id) on delete set null`
- `guest_access_secret_hash bytea null` (hash only; never raw guest token)
- `status text not null check (status in ('pending','active','suspended','revoked','expired'))`
- `granted_at timestamptz null`, `expires_at timestamptz null`, `suspended_at timestamptz null`, `revoked_at timestamptz null`
- `created_at timestamptz not null default now()`, `updated_at timestamptz not null default now()`

**Keys and indexes**
- Unique `(order_item_id, digital_asset_id)` to make grant creation idempotent.
- Index `(customer_user_id, status, created_at desc)`; index `(creator_id, status)`; index `(expires_at)` for expiry processing.
- Require exactly one valid customer identity mode: signed-in customer ID, or guest secret hash associated with the verified guest-order access flow. Never store raw guest credentials.
- Order item, creator and asset ownership consistency must be validated in the privileged grant function; composite FK constraints should be added where the final parent key design supports them.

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
- `product_id uuid null references public.products(id) on delete restrict` (NULL means creator-wide policy; non-NULL means product override)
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

**Purpose:** Immutable, versioned policy for the platform's 5% service fee deducted once from eligible creator earnings at payout time.

**Columns**
- `id uuid primary key default gen_random_uuid()`
- `policy_key text not null` (initial key: `creator_payout_service_fee`)
- `version integer not null check (version > 0)`
- `fee_basis_points integer not null check (fee_basis_points between 0 and 10000)` (approved initial value: 500)
- `fee_base text not null check (fee_base = 'eligible_payout_item_amount')`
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
- Creators can read the policy summary that applies to their payout, not draft policies or internal approval metadata.
- No client-side writes. The server snapshots the exact policy row onto each payout fee entry.

**Lifecycle**
- `draft -> approved -> retired`. A rate change creates a new version and effective interval.
- Never update a historical rate or recalculate a completed payout using a later policy.
- If no approved effective policy exists, payout calculation is blocked for review; it must not silently fall back to a hard-coded 5%.

### 43. `kp_platform_fee_entries`

**Purpose:** Immutable record of the payout service fee applied to one creator payout item.

**Columns**
- `id uuid primary key default gen_random_uuid()`
- `payout_item_id uuid not null references kp_payout_items(id) on delete restrict`
- `creator_id uuid not null references public.creator_memberships(user_id) on delete restrict`
- `creator_financial_account_id uuid not null references kp_creator_financial_accounts(id) on delete restrict`
- `policy_id uuid not null references kp_platform_fee_policies(id) on delete restrict`
- `currency char(3) not null check (currency = 'KES')`
- `eligible_base_minor bigint not null check (eligible_base_minor >= 0)`
- `fee_basis_points integer not null check (fee_basis_points between 0 and 10000)` (snapshot)
- `fee_minor bigint not null check (fee_minor >= 0)`
- `provider_charge_minor bigint not null default 0 check (provider_charge_minor >= 0)` (separate disclosed pass-through only)
- `creator_net_minor bigint not null check (creator_net_minor >= 0)`
- `ledger_transaction_id uuid not null references kp_ledger_transactions(id) on delete restrict`
- `created_at timestamptz not null default now()`

**Keys and indexes**
- Unique `payout_item_id`: at most one platform service-fee assessment per payout item.
- Index `(creator_id, created_at desc)`; index `(policy_id)`; unique `ledger_transaction_id` if each fee has its own posting transaction.
- Check `fee_minor = round_half_up(eligible_base_minor * fee_basis_points / 10000)` in a trusted posting function (PostgreSQL numeric arithmetic, not floating point).
- Check `creator_net_minor = eligible_base_minor - fee_minor - provider_charge_minor`; reject if the result would be negative.
- The posting function also verifies payout item creator/account/currency and policy effective date match this row.

**RLS and access**
- RLS enabled. Creators can read only their own fee statements through a safe view; cannot insert, update or delete.
- Marketplace finance admins can read all entries; no user-facing role can write.
- Insert only inside the privileged, idempotent payout-posting transaction.

**Lifecycle**
- Append-only; corrections use linked reversal/adjustment ledger transactions and a new adjustment record, never update/delete the original fee.
- Failed transfer does not automatically reverse the fee if the payout item remains reserved for retry. If the payout is cancelled and funds return to creator payable, reverse the entire payout posting and fee atomically.
- Fee is assessed once against the eligible amount actually included in that payout item. Held/ineligible earnings are excluded and carry forward.
- For KSh 2,000 eligible payout: fee KSh 100; creator net KSh 1,900 before any separately authorized provider charge.

## 4. Required additions to existing tables

These are column-level changes to the original register, not additional tables.

### `kp_payout_items` (#19)
Add immutable snapshots:
- `eligible_base_minor bigint not null`
- `fee_policy_id uuid not null references kp_platform_fee_policies(id) on delete restrict`
- `fee_basis_points integer not null`
- `platform_fee_minor bigint not null`
- `provider_charge_minor bigint not null default 0`
- `creator_net_minor bigint not null`
- `fee_entry_id uuid null references kp_platform_fee_entries(id) on delete restrict` (nullable during the single posting transaction; enforce completed-state presence)
- `ledger_transaction_id uuid null references kp_ledger_transactions(id) on delete restrict`
- `status` lifecycle must distinguish `pending_approval`, `approved`, `processing`, `paid`, `failed`, `held`, `cancelled`, `reversed`.
- Unique provider transfer idempotency key and unique provider transfer reference where supplied.

Avoid a circular hard FK between fee entry and payout item. Keep the payout-item FK as authoritative and fee-entry `payout_item_id` unique; the optional `fee_entry_id` convenience pointer can be omitted if it creates an unnecessary cycle.

### `kp_creator_earning_entries` (#26)
- Credit the creator's item-level entitlement only after verified successful payment and after deducting only that order item's approved POD production cost.
- Snapshot gross merchandise paid, approved discount, POD cost, resulting creator entitlement, order item, creator account, currency, policy/version references and source ledger transaction.
- A 5% payout fee is **not** deducted here; it is assessed later against eligible scheduled payout items.
- Earnings are not available for transfer until any configured hold/eligibility rules are satisfied.
- If the platform has not approved the earning-attribution and POD-cost policy, no earning posting is activated merely because the schema exists.

### `kp_ledger_entries` (#14)
- Ledger transaction must balance by currency.
- At payout for eligible creator payable P and fee F, post: debit creator payable P; credit platform fee revenue F; credit payout clearing P-F. If a provider charge is passed through to the creator, it must be a separately named account/entry and separately disclosed.
- No direct edits/deletes; reversals are new balanced transactions.
- Every ledger transaction is linked to exactly one idempotent business source (order payment, refund, payout, provider settlement or adjustment).

### `kp_production_jobs` (#34) and `kp_production_quotes` (#37)
- Each job belongs to exactly one order item and creator.
- Quote versions are immutable; creator approval references the exact quote ID/version and approved amount/currency/scope.
- Any revised price/scope requires a new quote and fresh creator approval.
- Accepted quote must belong to the same job. Use a composite unique key on quote `(production_job_id,id)` and composite FK from job `(id,accepted_quote_id)` to prevent accepting another job's quote.
- Create job first, then quote; add the accepted-quote composite FK after both tables exist, preferably DEFERRABLE INITIALLY DEFERRED if the transaction needs to set both in one unit.
- Production cost is allocated only to the matching order item; any KREATIVE POD coordination margin is separately itemized and requires its own approved policy before posting.

## 5. RLS, privilege and lifecycle invariants

1. Enable RLS on all six new tables and force RLS where compatible with service ownership.
2. No anonymous direct reads of digital assets, entitlements or access-event detail.
3. No creator self-approval of discount policy, fee policy, provider staff or payouts.
4. Provider staff memberships remain marketplace-admin invited/activated/suspended/revoked; providers cannot self-invite.
5. No client role writes financial ledger, earning, payout, fee-entry, refund or webhook-event rows.
6. Every privileged function has a fixed search path, validates caller/role, uses explicit row locks, and has a documented idempotency key.
7. State transitions are enforced in the database transaction, not trusted to frontend checks.
8. Financial source rows are immutable after posting; correction is reversal plus replacement/adjustment.
9. No payout batch can contain mixed currencies. Initial supported currency is KES.
10. All timestamps are `timestamptz`; payout calendar uses `Africa/Nairobi`, 15th and 30th, with February's second run on its last calendar day.

## 6. Atomic transaction boundaries

### Digital grant
- Verify payment event is authenticated, successful, amount/currency/reference match the order, and order item is digital.
- Lock order item and asset version; confirm active asset belongs to the product/creator in the order-item snapshot.
- Insert entitlement with unique `(order_item_id,digital_asset_id)`; append access event.
- Duplicate payment/webhook delivery returns the existing entitlement without duplicate access grants.

### Discount application
- Lock/read the applicable approved policy at order creation.
- Validate creator, product scope, currency, cap, price floor and effective period server-side.
- Snapshot list price, discount and policy version on order item in the same transaction.
- No active policy means no creator-authorized discount.

### Payout fee
- Lock payout batch, payout item and creator financial account.
- Determine eligible payable amount from authoritative ledger/earning entries; exclude held, disputed and already-paid amounts.
- Load the approved fee policy effective for the payout date and snapshot it.
- Calculate fee with exact numeric half-up arithmetic; reject negative net.
- Insert unique fee entry and balanced ledger transaction; update payout item state/snapshots in the same transaction.
- Enforce maker/checker separation before transfer execution. Transfer execution remains disabled until separately authorized.

## 7. Required tests before any migration approval

- Cross-creator access denied for digital asset metadata, object storage and entitlement lookup.
- Public product API never exposes private storage path or permanent URL.
- Digital entitlement created once for duplicate verified payment events; not created for pending/failed/mismatched payment.
- Refund/chargeback suspends or revokes future access; original access events remain.
- Guest digital access requires verified order contact plus hashed secret; raw guest token is never stored or logged.
- Discount policy cannot be created/approved by creator; creator cannot exceed cap or price floor; expired/overlapping policies rejected.
- Policy versions immutable; overlapping active fee policies impossible.
- 5% fee assessed once per eligible payout item, not at checkout; held amounts excluded; February schedule and retries idempotent.
- KSh 2,000 payout gives KSh 100 fee and KSh 1,900 creator net before separate provider charges.
- Small amount rounding, overflow, negative-net, mixed-currency, duplicate posting and failed-transfer retry tests.
- Ledger balances exactly per currency; reversals preserve original transactions.
- A quote from another production job cannot be accepted; quote revision invalidates prior approval.
- Historical paid order rows survive catalogue product/variant archival or deletion attempts.
- RLS tests cover anonymous, customer, creator, provider staff, marketplace admin and service-role paths.

## 8. Open review gates (must not be guessed)

- Confirm whether the 5% fee is charged against gross eligible creator entitlement after POD cost, before any separately disclosed provider charges. Current proposed rule is the eligible amount actually included in the scheduled payout.
- Confirm who bears payment-provider charges; they remain separate and must not silently reduce the 5% fee base.
- Approve the accounting chart of accounts and exact settlement/clearing treatment.
- Approve POD coordination margin amount and payer before any margin posting.
- Approve creator earning hold/availability rules and refund/chargeback allocation.
- Confirm guest digital-access recovery and identity-verification policy.
- Freeze the complete table register and exact constraints before writing a migration.

**No migrations are created or applied by this supplement. PR #14 remains draft. All commerce and financial operations remain disabled.**


## 9. Schema consistency audit — binding corrections

This section supersedes any earlier ambiguous wording in this supplement.

### Catalogue and historical-order integrity
- The catalogue remains the source of current product, variant and inventory state. Order items must snapshot creator ID, product/variant IDs, product type, SKU, display name, currency, list price, discount and paid merchandise amount.
- Commerce order-item FKs to products and variants use ON DELETE RESTRICT; catalogue records are archived, not hard-deleted after being referenced by commerce. Cart-item FKs may cascade only while the cart remains unsubmitted; conversion to an order creates independent immutable order-item snapshots.
- Reservation rows reference variants with deletion restriction. Inventory mutation is performed only by the reservation/consume/release transaction; the transaction locks inventory rows and preserves 0 <= quantity_reserved <= quantity_on_hand.
- For composite ownership FKs, add unique catalogue keys products(id, creator_id) and product_variants(id, product_id) after checking for duplicates. These are supporting uniqueness guarantees; they do not alter existing catalogue rows or RLS policy semantics.

### Digital asset and entitlement constraints
- Digital assets use two separate partial unique indexes: one active product-level asset per product where variant_id IS NULL, and one active asset per variant where variant_id IS NOT NULL. Asset versions are unique within their product/variant scope. Do not use a nullable three-column UNIQUE constraint as a substitute for these active-version rules.
- Bind each digital asset to its actual creator/product and, when present, variant/product pair using composite FKs to the supporting catalogue unique keys. Reject physical products and cross-product variants in the upload function.
- Digital entitlements enforce exactly one customer identity mode: authenticated customer_user_id XOR non-empty guest_access_secret_hash. Guest-token verification and order-contact verification occur server-side; raw tokens are never stored or logged. A later guest-to-account link is an audited identity transition.
- Access-event idempotency is unique by entitlement_id, request_id and event_type, so a single request can safely record events for multiple entitlements without collisions.

### Discount-policy constraints
- Use separate partial unique indexes for creator-wide policy versions (product_id IS NULL) and product-specific versions (product_id IS NOT NULL), including effective_from in each key.
- A product-specific discount policy must bind (product_id, creator_id) to the same creator in the catalogue using a composite FK.
- Approval is serialized by a privileged function that locks the policy scope and rejects any overlapping approved effective interval. Approved versions are immutable; changes create new versions.

### Fee and payout constraints
- Fee arithmetic uses exact non-negative numeric/integer arithmetic. Half-up fee rounding is: floor((eligible_base_minor::numeric * fee_basis_points + 5000) / 10000)::bigint. Do not use floating point or an undefined round_half_up helper.
- Enforce creator_net_minor = eligible_base_minor - fee_minor - provider_charge_minor and reject fee plus provider charge greater than the eligible base. Cross-row checks for creator/account/currency/policy/effective date belong in the trusted posting function, not a row CHECK.
- A payout item may exist before fee calculation. Its fee_policy_id, fee_basis_points, platform_fee_minor and creator_net_minor remain nullable until the payout enters fee calculation; they become mandatory before approval/processing/paid states. No active approved policy means the payout is blocked.
- Remove the optional reverse fee_entry_id FK from payout items. The unique platform_fee_entries.payout_item_id is the authoritative one-to-one relationship and avoids a circular FK.
- The sole authoritative fee assessment is one fee entry per payout item. A retry of a failed transfer reuses the same fee entry and ledger posting. If a payout is cancelled and creator payable restored, reverse the complete original payout and fee through new balanced ledger entries.
- At payout, for eligible payable P, platform fee F and separately authorized creator-borne provider charge C: debit creator payable P; credit platform fee revenue F; credit provider-charge clearing/payable C; credit payout clearing P-F-C. If the platform bears provider charges, record them as a separate platform expense and do not subtract them from creator net. The payer remains an approval gate.

### Production quote integrity
- The accepted quote reference is nullable until creator approval. Quotes have a unique composite key (production_job_id, id); the job has a composite FK (id, accepted_quote_id) to that pair, preventing acceptance of a quote belonging to another job.
- Create the job first, then quote rows, then add the composite accepted-quote FK. Do not require a deferred FK unless a specific transaction needs it.
- Confirm whether one order item may have multiple production jobs for split quantities. If exactly one, enforce UNIQUE(order_item_id); otherwise add a job sequence/quantity model and explicit allocation constraints.

### Dependency-safe creation order
1. Existing Auth, creator membership and catalogue tables.
2. Commerce identity/order foundations: carts, cart items, orders, order items, customer addresses, idempotency and audit/outbox records.
3. Ledger accounts, ledger transactions and ledger entries.
4. Payment attempts, webhook events, inventory reservations and order lifecycle events.
5. Creator financial accounts, earning entries, earning events and balance projections.
6. Fulfilment providers, locations, services, provider staff, product fulfilment options and handoffs.
7. Production jobs, then production quotes; add the composite accepted-quote FK after both exist.
8. Refunds and refund-item allocations.
9. Payout destinations, payout batches, payout items and payout events.
10. Platform fee policies before fee entries; fee entries after payout items and ledger transactions exist.
11. Digital assets, then digital entitlements, then digital access events.
12. Discount policies after products and creator memberships exist.

Migration order must follow the dependency graph rather than table numbering. Any unavoidable cycle is resolved with a nullable FK added after both tables exist.

### Remaining design gates
- The complete original 37-table column register must be present in the same review artifact before schema freeze. This supplement alone does not reproduce every base-table column or all of its RLS policies.
- Confirm whether one order item may create multiple production jobs (split quantities) or exactly one job.
- Confirm whether provider charges are borne by KREATIVE POD or deducted from creator payout; no default is assumed.
- Confirm earning availability/hold timing, refund/chargeback loss allocation and exact chart of accounts.
- Confirm guest entitlement account-linking and recovery controls.
- Before migration drafting, validate every FK target has an exact PK/UNIQUE key, every optional FK has defined null-state semantics, every partial unique index matches its lifecycle, and every cross-table invariant has a named privileged function and tests.
