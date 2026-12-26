# KREATIVE POD — commerce migration implementation plan

**Status:** Planning proposal for review only. No commerce migration files are created by this document.  
**Baseline:** `docs/architecture/commerce-schema-baseline-44-tables.md` at merge commit `036922de1fa9c09c36aa9f1722269e38e5bdba54` (PR #15).  
**Repository:** `jacqmurithi-ux/Kreativepod`.  
**Existing isolated Supabase project:** `jkrpqmijurfhmdeyjcmm` — not to be changed during this gate.  
**Explicit exclusions:** legacy Timau Union FC project `owvvimydkjsjlrmnzvdi`, its database, shop, Paystack integration, DNS and deployments.

## 1. Purpose and release boundary

This plan translates the merged 44-table commerce baseline into a safe, reviewable migration sequence. It is not authorization to create/apply SQL, seed policies, grant privileges, deploy, enable checkout, collect payments, fulfil orders, post earnings, issue digital entitlements or execute payouts.

Implementation is blocked until:
1. this plan is reviewed and approved;
2. all schema-freeze blockers in the baseline are resolved or explicitly deferred with a safe dormant design;
3. read-only catalogue preflight proves the required parent keys can be added without data loss;
4. the migration set is independently tested on disposable PostgreSQL 17 / Supabase-compatible environments; and
5. a separate explicit approval authorizes any hosted isolated-project application.

The target isolated hosted project is not a test environment. Use disposable local Supabase stacks and ephemeral PostgreSQL databases for all execution evidence.

## 2. Repository and environment facts

Read-only repository inspection at the baseline commit established:

- Supabase local configuration declares PostgreSQL major version 17.
- The repository has 11 existing ordered migrations covering identity, creator membership, shared catalogue, product/variant/inventory management, review/publishing, admin and creator profiles.
- Existing catalogue objects include `public.creator_memberships`, `public.products`, `public.product_variants`, `public.inventory`, categories and product media. Commerce work must extend this schema; it must not recreate these objects.
- Existing database test directory contains seven SQL test files, including identity/catalogue RLS and ownership tests.
- Existing CI already starts a clean local Supabase stack, runs `supabase db reset`, `supabase test db`, Storage/member HTTP tests and a backup/restore rehearsal. The commerce gate must extend this pipeline rather than bypass it.
- The current migration directory contains no implementation of the proposed 44-table commerce schema.

The baseline's PR #15 merge is verified from the Git commit object: merge commit `036922de1fa9c09c36aa9f1722269e38e5bdba54` has two parents and its message identifies PR #15; its changed-file list includes the baseline file. The baseline's old header and release-boundary sentences incorrectly retained pre-merge wording. This PR corrects those two provenance statements in the same documentation-only branch before any implementation work. The correction records the merge fact only; it does not elevate the reconstructed field definitions into an approved executable schema. The baseline remains review-only and its explicit schema-freeze blockers remain open.

## 3. Gate 0 — read-only catalogue and environment preflight

Run only against a disposable clone or approved read-only connection. No DDL, DML, grants, extension installation or schema changes.

### 3.1 Capture environment identity

Record:
- PostgreSQL server version and major version;
- Supabase CLI version and local stack image versions;
- database name, schemas and migration history;
- installed extensions and versions;
- roles and role attributes relevant to RLS and privileged functions;
- current migration filenames and checksums;
- current table, constraint, index, trigger, policy and function inventory.

Reject the run if the target identity is not the disposable test database. Never use the Timau Union FC production reference.

### 3.2 Catalogue prerequisite checks

The baseline proposes composite parent keys so a commerce child cannot reference a product or variant owned by a different creator. Before adding any candidate unique key, verify:

| Candidate key on existing table | Read-only validation |
|---|---|
| `public.products(id, creator_id)` | no duplicate pairs; all creator IDs resolve to an existing membership; inspect dependent FKs and indexes |
| `public.product_variants(id, product_id)` | no duplicate pairs; every variant's product exists |
| Any additional product/variant ownership key required by the final order-item FK | confirm the exact child column tuple and parent tuple from the approved baseline; do not infer a key from a proposed FK |

Also check:
- duplicate or orphaned catalogue references;
- nullability and data types of all referenced columns;
- existing primary/unique constraints and whether they already cover the exact ordered column tuple;
- whether a candidate constraint conflicts with an existing object name;
- current inventory checks and the existing restriction against client updates to reserved stock;
- existing product and variant delete actions;
- whether any commerce-prefixed table, function, type, trigger or policy already exists;
- whether any existing object differs from the baseline's assumed name or shape.

**Stop conditions:** any duplicate key, orphan, type mismatch, unexpected pre-existing `kp_*` object, ambiguous parent tuple, unreviewed dependency, or schema drift. Produce a report and revise the plan; never resolve these by deleting data or weakening tenant checks.

### 3.3 Catalogue key migration rule

Only after a clean preflight and separate approval:
- add the exact composite unique constraints required by the approved child FKs;
- do not use `CREATE TABLE IF NOT EXISTS` as a substitute for reconciliation;
- do not drop or rename existing keys;
- do not change existing catalogue RLS or inventory semantics as a side effect;
- preserve product/variant history and RESTRICT semantics;
- use an explicitly reviewed index build strategy appropriate to the migration transaction model.

If a unique index must be built concurrently, isolate it into a separately documented non-transactional operational step supported by the deployment tooling; do not put `CREATE INDEX CONCURRENTLY` inside a transaction-wrapped migration.

## 4. Proposed migration dependency order

The following is a dependency plan, not final SQL filenames. The exact FK graph and every matrix row must be mechanically checked against the merged baseline before implementation. Create base tables first, then add cyclic/composite constraints in a later constraint pass.

### Wave 0 — prerequisite catalogue keys

- Validate and, only after approval, add candidate unique keys on existing `products` and `product_variants`.
- Verify key names, exact ordered columns, backing indexes and constraint validity.
- No new commerce table in this wave.

### Wave 1 — shared primitives and independent roots

Create:
- `kp_idempotency_keys` (20)
- `kp_outbox_events` (21)
- `kp_commerce_audit_events` (22)
- `kp_ledger_accounts` (12)
- `kp_fulfilment_providers` (30)
- `kp_platform_fee_policies` (42), with no active policy seeded
- `kp_commission_policies` (15), dormant and with no active policy seeded

These tables establish common idempotency, event, audit, account, provider and policy roots. They do not activate any workflow.

### Wave 2 — cart, order and payment records

Create in dependency order:
1. `kp_carts` (1)
2. `kp_orders` (3)
3. `kp_cart_items` (2), after carts and catalogue references are available
4. `kp_order_items` (4), after orders and catalogue candidate keys
5. `kp_payment_attempts` (5), after orders
6. `kp_payment_webhook_events` (6), after payment attempts
7. `kp_customer_addresses` (23), after orders for guest-order association
8. `kp_order_status_events` (24), after orders

The exact cart/order linkage and nullable guest/customer identity constraints must follow the baseline. Do not infer guest ownership from email. Keep payment credentials out of the schema; provider secrets belong in protected server configuration, never table rows or browser code.

### Wave 3 — fulfilment/provider and production graph

Create provider and fulfilment dependencies in this order:
1. `kp_fulfilment_providers` already exists from Wave 1.
2. `kp_fulfilment_locations` (31), `kp_provider_services` (32), and `kp_provider_staff_memberships` (36).
3. `kp_product_fulfilment_options` (33), after provider services and locations.
4. `kp_production_jobs` (34), after order items, providers and provider services.
5. `kp_production_quotes` (37), after production jobs.
6. `kp_fulfilments` (8), after orders, providers and locations.
7. `kp_fulfilment_items` (9), after fulfilments and order items.
8. `kp_fulfilment_handoffs` (35), only after fulfilments, fulfilment items and production jobs exist.

Do not create handoffs before their referenced fulfilment and fulfilment-item parents. After jobs and quotes both exist, add the deferred composite accepted-quote FK proving the quote belongs to the same job. The quote table must first have UNIQUE `(production_job_id,id)`; the job-side FK is `(id,accepted_quote_id)` to that exact ordered key. Keep `accepted_quote_id` nullable during initial construction, but the production-state transition must require a valid accepted quote. `job_sequence` is mandatory and unique per order item. The privileged allocator must lock the parent order item and enforce aggregate non-cancelled job quantity not exceeding purchased quantity.

Typed source/destination handoff references must each resolve to exactly one permitted party/location type. Do not reintroduce polymorphic type/id columns. Provider membership invitation, activation, suspension, role change and revocation remain marketplace-admin controlled.

### Wave 4 — inventory reservation and refund graph

Create:
- `kp_inventory_reservations` (7), after order items and product variants;
- `kp_refunds` (10), after orders/payment attempts;
- `kp_refund_items` (11), after refunds and order items.

Reservation procedures must serialize by variant, be idempotent and preserve the 20-minute reservation policy. A verified late payment must follow the documented fresh-stock/exception path; it must not consume stock already allocated elsewhere. Refund records are internal state only until provider refund execution is separately approved.

### Wave 5 — ledger and creator earning foundations

Create:
1. `kp_ledger_transactions` (13), after ledger accounts
2. `kp_ledger_entries` (14), after transactions and accounts
3. `kp_creator_financial_accounts` (25), after creator membership and ledger account
4. `kp_creator_earning_entries` (26), after creator financial accounts, order items and ledger transactions
5. `kp_creator_balance_snapshots` (27), after creator financial accounts and ledger entries
6. `kp_creator_earning_events` (28), after earning entries
7. `kp_commission_entries` (16), dormant and unavailable to checkout or payout paths

Add composite tenant keys and FKs only after their exact parent keys are present. Enforce balanced ledger transactions by a trusted posting boundary; do not assume a row-level CHECK can validate cross-row balance. Ledger, earning and audit history are append-only; corrections use linked compensating entries.

**Activation hold:** the earning availability/hold timing, refund/chargeback loss allocation and complete chart of accounts remain open approval gates. Creating structural tables does not authorize posting.

### Wave 6 — payout records

Create:
1. `kp_payout_destinations` (17)
2. `kp_payout_batches` (18)
3. `kp_payout_items` (19)
4. `kp_payout_events` (29)

Payout schedule must be represented in Africa/Nairobi time: 15th and 30th; February's second run occurs on the final calendar day. Batch uniqueness, carry-forward of failed/held balances, destination verification, maker-checker and creator self-approval prevention are mandatory. The 5% platform fee is assessed once per paid order item and must never be recalculated at payout. Payout-transfer provider charge is separately itemized and creator-borne.

Payout execution remains disabled. No destination verification calls, transfers or real funds are part of migration testing.

### Wave 7 — digital product access

Create:
1. `kp_digital_assets` (38)
2. `kp_digital_entitlements` (39)
3. `kp_digital_access_events` (40)

The storage bucket remains private. No public asset URL or durable signed URL is stored. Entitlement identity must enforce exactly one of authenticated customer identity or guest secret hash, subject to the approved recovery/linking design. Access is issued only after verified payment and a fresh entitlement check. Guest recovery and privacy-retention approvals remain blockers to activation.

### Wave 8 — discounts, platform fee and provider charge allocation

Create:
1. `kp_creator_discount_policies` (41)
2. `kp_platform_fee_entries` (43)
3. `kp_provider_charge_allocations` (44)

The fee policy root was created in Wave 1, but must remain inactive until explicitly approved. The 5% charge is one fee per paid creator order item, on discounted paid merchandise less that item's approved POD cost, using exact numeric arithmetic and half-up minor-unit rounding. If POD cost exceeds sale, hold for finance/loss review; never create negative creator payable.

Payment provider charges are creator-borne, separately recorded and allocated pro rata by discounted paid merchandise using deterministic largest-remainder rounding. The sum of item allocations must equal the provider's actual charge exactly. Provider charge allocation is not part of the 5% fee base. Do not add a second fee at payout.

### Wave 9 — final constraints, indexes, RLS and grants

After all referenced tables exist:
- add deferred composite FKs and cycle-closing constraints;
- add partial unique indexes, exclusion constraints or serialized approval safeguards for policy intervals and active digital asset versions;
- add the remaining performance and lifecycle indexes from the baseline matrix;
- enable RLS on every new table before granting client access;
- revoke broad/default table privileges, then grant only explicitly required operations;
- add narrow RPC/function execution grants only after authorization tests;
- ensure service-only write paths and append-only protections;
- verify every matrix test ID maps to an executable test.

No blanket grant to `authenticated` or `service_role` should be used as a shortcut. SECURITY DEFINER functions require pinned search_path, explicit caller/tenant checks, narrow EXECUTE grants, audit and idempotency.

## 4.1 Mechanically reconciled FK dependency matrix

This matrix is the table-creation and constraint-order checklist derived from the 44-table definitions at the baseline commit. “External” means an existing Supabase/catalogue/auth table, not a commerce table. All delete actions below follow the baseline's explicit actions; where a definition says only “FK” without spelling out an action, the action is a freeze blocker and must be made explicit in the final schema before SQL is written. Create base tables in the listed wave; add only the specifically identified cross-wave/cyclic FKs in the deferred constraint pass. The matrix is not authorization to implement.

| Child table | Referenced parent(s) and key | Delete action / required supporting key | Create wave | FK timing |
|---|---|---|---:|---|
| 1 `kp_carts` | `auth.users(id)` | SET NULL; PK | 2 | Inline |
| 2 `kp_cart_items` | `kp_carts(id)`, `public.products(id)`, `public.product_variants(id)` | CASCADE to cart; RESTRICT to catalogue; variant/product ownership must be checked (composite product key prerequisite if enforced declaratively) | 2 | Inline base FKs; composite ownership after Wave 0 |
| 3 `kp_orders` | `auth.users(id)` | SET NULL; PK | 2 | Inline |
| 4 `kp_order_items` | `kp_orders(id)`, `creator_memberships(user_id)`, `public.products(id,creator_id)`, `public.product_variants(id,product_id)`, `kp_creator_discount_policies(id)` | RESTRICT for order/catalogue/creator/policy; candidate UNIQUE `products(id,creator_id)`, `product_variants(id,product_id)`; child UNIQUE `(id,creator_id)` | 2 | Base FKs inline; discount-policy FK deferred to Wave 8; composite FKs after Wave 0 |
| 5 `kp_payment_attempts` | `kp_orders(id)` | RESTRICT; UNIQUE `(id,order_id)` for dependent composite FK | 2 | Inline |
| 6 `kp_payment_webhook_events` | No relational FK declared; provider event identity is deduplicated by UNIQUE `(provider,provider_event_id)` | No parent FK to invent; payment/order correlation is validated by trusted processing | 2 | No FK |
| 7 `kp_inventory_reservations` | `kp_orders(id)`, `kp_order_items(id)`, `public.product_variants(id)` | RESTRICT | 4 | Inline after Wave 2 |
| 8 `kp_fulfilments` | `kp_orders(id)`, `creator_memberships(user_id)`, `kp_fulfilment_providers(id)`, `kp_fulfilment_locations(id)` | RESTRICT | 3 | Inline after Wave 1/2 |
| 9 `kp_fulfilment_items` | `kp_fulfilments(id)`, `kp_order_items(id)` | RESTRICT; UNIQUE `(fulfilment_id,order_item_id)` | 3 | Inline after fulfilments and Wave 2 |
| 10 `kp_refunds` | `kp_orders(id)`, `kp_payment_attempts(id)`, `auth.users(id)` requester/approver | RESTRICT to order/payment; actor action must be explicit in final FK DDL | 4 | Inline after Wave 2 |
| 11 `kp_refund_items` | `kp_refunds(id)`, `kp_order_items(id)` | RESTRICT; UNIQUE `(refund_id,order_item_id)` | 4 | Inline |
| 12 `kp_ledger_accounts` | `creator_memberships(user_id)` owner | RESTRICT; NULL-safe system-account uniqueness strategy | 1 | Inline |
| 13 `kp_ledger_transactions` | Self `kp_ledger_transactions(id)`; `auth.users(id)` creator | RESTRICT for reversal; actor action explicit before SQL | 5 | Inline self-FK |
| 14 `kp_ledger_entries` | `kp_ledger_transactions(id)`, `kp_ledger_accounts(id)`, `creator_memberships(user_id)` | RESTRICT | 5 | Inline |
| 15 `kp_commission_policies` | `auth.users(id)` created/approved by | RESTRICT | 1 | Inline; dormant |
| 16 `kp_commission_entries` | `kp_order_items(id)`, `creator_memberships(user_id)`, `kp_commission_policies(id)`, `kp_ledger_transactions(id)` | RESTRICT | 5 | Inline; dormant |
| 17 `kp_payout_destinations` | `kp_creator_financial_accounts(id)` | RESTRICT | 6 | Inline after Wave 5 |
| 18 `kp_payout_batches` | `auth.users(id)` created/approved by | Actor delete action must be explicit before SQL | 6 | Inline |
| 19 `kp_payout_items` | `kp_payout_batches(id)`, `kp_creator_financial_accounts(id,creator_id)`, `creator_memberships(user_id)`, `kp_payout_destinations(id)`, `kp_ledger_transactions(id)` | RESTRICT; add UNIQUE `kp_creator_financial_accounts(id,creator_id)` and composite child FK | 6 | Inline basic FKs; composite after account key exists |
| 20 `kp_idempotency_keys` | `auth.users(id)` actor | SET NULL | 1 | Inline |
| 21 `kp_outbox_events` | No FK for polymorphic aggregate source | No polymorphic FK; UNIQUE event key | 1 | No FK |
| 22 `kp_commerce_audit_events` | `auth.users(id)` actor; `creator_memberships(user_id)` creator | SET NULL actor; RESTRICT creator | 1 | Inline |
| 23 `kp_customer_addresses` | `auth.users(id)`, `kp_orders(id)` guest order | SET NULL customer; RESTRICT guest order; XOR check | 2 | Inline |
| 24 `kp_order_status_events` | `kp_orders(id)`, `auth.users(id)` actor | RESTRICT order; SET NULL actor | 2 | Inline |
| 25 `kp_creator_financial_accounts` | `creator_memberships(user_id)` | RESTRICT; UNIQUE `(id,creator_id)` supporting key | 5 | Inline |
| 26 `kp_creator_earning_entries` | `kp_creator_financial_accounts(id,creator_id)`, `kp_order_items(id,creator_id)`, `kp_ledger_transactions(id)`, self `kp_creator_earning_entries(id)` | RESTRICT; add UNIQUE `(id,creator_id)` to account and order item; nullable item composite FK semantics must be explicit | 5 | Base FKs inline; composite after parent keys |
| 27 `kp_creator_balance_snapshots` | `kp_creator_financial_accounts(id)` | RESTRICT | 5 | Inline |
| 28 `kp_creator_earning_events` | `kp_creator_earning_entries(id)`, `auth.users(id)` actor | RESTRICT entry; actor action explicit before SQL | 5 | Inline |
| 29 `kp_payout_events` | `kp_payout_batches(id)`, `kp_payout_items(id)`, `auth.users(id)` actor | RESTRICT parents; actor action explicit before SQL | 6 | Inline |
| 30 `kp_fulfilment_providers` | Marketplace-admin actor `auth.users(id)` | RESTRICT | 1 | Inline |
| 31 `kp_fulfilment_locations` | `kp_fulfilment_providers(id)`; optional owner `creator_memberships(user_id)` | RESTRICT | 3 | Inline |
| 32 `kp_provider_services` | `kp_fulfilment_providers(id)` | RESTRICT | 3 | Inline |
| 33 `kp_product_fulfilment_options` | `public.products(id,creator_id)`, `kp_provider_services(id)`, `kp_fulfilment_locations(id)`, creator membership | RESTRICT; catalogue composite key prerequisite | 3 | Inline base FKs; product/creator composite after Wave 0 |
| 34 `kp_production_jobs` | `kp_order_items(id,creator_id)`, `kp_fulfilment_providers(id)`, `kp_provider_services(id)`, `kp_production_quotes(production_job_id,id)` | RESTRICT; order-item UNIQUE `(id,creator_id)`; quote UNIQUE `(production_job_id,id)) | 3 | Base job FKs inline; accepted-quote cycle deferred until both job and quote tables exist |
| 35 `kp_fulfilment_handoffs` | `kp_fulfilments(id)`, `kp_fulfilment_items(id)`, `kp_production_jobs(id)`, typed creator/provider/location/customer/auth parties | RESTRICT | 3 | Inline only after tables 8, 9 and 34 exist |
| 36 `kp_provider_staff_memberships` | `kp_fulfilment_providers(id)`, `auth.users(id)` staff/inviter/activator | RESTRICT | 3 | Inline after Wave 1 |
| 37 `kp_production_quotes` | `kp_production_jobs(id)`, `auth.users(id)` submitter/decision actor | RESTRICT; UNIQUE `(production_job_id,id)` required for job's accepted-quote FK | 3 | Inline job FK; supporting composite unique key before deferred cycle closure |
| 38 `kp_digital_assets` | `public.products(id,creator_id)`, `public.product_variants(id,product_id)`, `creator_memberships(user_id)`, `auth.users(id)` uploader | RESTRICT; catalogue composite keys from Wave 0 | 7 | Inline base FKs; composite ownership after Wave 0 |
| 39 `kp_digital_entitlements` | `kp_order_items(id,creator_id)`, `kp_digital_assets(id,creator_id)`, `creator_memberships(user_id)`, `auth.users(id)` customer | RESTRICT for order/asset/creator; SET NULL customer; requires supporting composite parent keys and identity XOR | 7 | Base FKs inline; composite FKs after parent keys |
| 40 `kp_digital_access_events` | `kp_digital_entitlements(id)`, `auth.users(id)` actor | RESTRICT entitlement; SET NULL actor | 7 | Inline |
| 41 `kp_creator_discount_policies` | `creator_memberships(user_id)`, `public.products(id,creator_id)`, `auth.users(id)` creator/approver | RESTRICT; product/creator composite key from Wave 0 | 8 | Inline base FKs; product ownership composite after Wave 0 |
| 42 `kp_platform_fee_policies` | `auth.users(id)` creator/approver | RESTRICT | 1 | Inline; no active policy seed |
| 43 `kp_platform_fee_entries` | `kp_order_items(id,creator_id)`, `kp_creator_financial_accounts(id,creator_id)`, `kp_platform_fee_policies(id)`, `kp_ledger_transactions(id)` | RESTRICT; composite parent unique keys required | 8 | Base FKs inline; composite FKs after parent keys |
| 44 `kp_provider_charge_allocations` | `kp_payment_attempts(id,order_id)`, `kp_order_items(id,creator_id)`, `kp_orders(id)`, `creator_memberships(user_id)`, `kp_ledger_transactions(id)` | RESTRICT; payment attempt UNIQUE `(id,order_id)`; order item UNIQUE `(id,creator_id)`; baseline's required `order_id` allocation column must be added to its column definition before schema freeze | 8 | Base FKs inline; composite payment/order and item/creator FKs deferred |

### 4.2 FK graph findings and stop conditions

- The original Wave 3 ordering was invalid: handoffs referenced fulfilments and fulfilment items created later. The corrected Wave 3 order now creates fulfilments, then fulfilment items, then handoffs.
- `kp_order_items.discount_policy_id` points forward to Wave 8. Its FK must be added only after `kp_creator_discount_policies` exists; do not omit the FK or create a fake placeholder table in Wave 2.
- The accepted quote cycle is exact and ordered: UNIQUE `kp_production_quotes(production_job_id,id)`, then FK `kp_production_jobs(id,accepted_quote_id)` → `kp_production_quotes(production_job_id,id)`.
- Required parent candidate keys are: existing `products(id,creator_id)`, `product_variants(id,product_id)`; new `kp_order_items(id,creator_id)`, `kp_creator_financial_accounts(id,creator_id)`, `kp_payment_attempts(id,order_id)`, and `kp_production_quotes(production_job_id,id)`. The exact child tuple and null semantics must be reviewed before implementation.
- Baseline table 44 describes an `order_id` allocation snapshot and composite `(payment_attempt_id,order_id)` FK but omits `order_id` from its column list. This is a baseline defect, not something a migration author may silently repair. The payment-attempt supporting key `UNIQUE(id,order_id)` is already specified in table 5; the table 44 child column omission still requires a baseline correction and independent review before SQL is drafted.
- Several definitions name auth actor FKs without specifying ON DELETE behavior. The matrix marks these unresolved rather than inventing actions. Resolve every marked action in the baseline before migration authoring.
- A table/constraint inventory generated from the approved baseline must be compared against this matrix in CI; any unlisted or extra FK is a hard failure.

## 4.3 Read-only hosted catalogue preflight — evidence and outcome

A read-only query was run against isolated project `jkrpqmijurfhmdeyjcmm` only, using PostgreSQL 17.12. No DDL, DML, grants, policy changes, migrations or writes were issued. The legacy Timau Union FC project was not queried.

Observed results:

| Check | Observed result | Gate interpretation |
|---|---|---|
| Server identity | PostgreSQL 17.12; database `postgres`; role `postgres` | Version compatible with PG17 design target; hosted project is not a disposable test DB |
| Required existing relations | `products`, `product_variants`, `creator_memberships`, `inventory` present | Catalogue prerequisite tables exist |
| Row counts | 2 products, 2 variants, 2 creator memberships | Counts are snapshot evidence only |
| Duplicate candidate pairs | 0 duplicate `products(id,creator_id)`; 0 duplicate `product_variants(id,product_id)` | Data currently permits those candidate keys |
| Orphan/null ownership | 0 null product creator IDs; 0 product creator IDs without membership; 0 null variant product IDs; 0 variants without product | Existing ownership references are clean in this snapshot |
| Existing unique keys | Products PK `(id)`, UNIQUE `(creator_id,slug)`; variants PK `(id)`, UNIQUE `(product_id,sku)` | Neither required composite key exists yet |
| Existing referencing FKs | `product_variants.product_id` → products CASCADE; `inventory.variant_id` → variants CASCADE; `product_media.product_id`, `product_review_events.product_id`, `member_saved_products.product_id` → products CASCADE | Preserve all dependencies; no constraint drops or delete-action changes |
| Existing RLS | RLS enabled on memberships, products, variants and inventory; FORCE RLS false | Preserve current policies and grants |
| Existing commerce objects | No `kp_*` tables, views, routines or types found in public | No public namespace collision found at query time |
| Existing inventory invariants | PK on variant; CHECK on on-hand >= 0 and 0 <= reserved <= on-hand | Preserve exact stock constraints and existing policies |
| Migration history | `supabase_migrations.schema_migrations` exists | Capture version/name/checksum in disposable test evidence before implementation |

The candidate pair checks are **PASS for current data only**, not authorization to add keys. The hosted isolated project is not disposable and must not be used for migration execution or destructive testing. Repeat the preflight against a disposable clone immediately before any separately approved migration, including FK dependencies, key validity, exact types, RLS policies, grants and migration checksums.

### 4.4 Baseline defects and unresolved schema-freeze blockers discovered during reconciliation

1. **Table 44 missing `order_id`:** its FK design requires `(payment_attempt_id,order_id)` and the order snapshot, but the column list omits `order_id`. Add the column and explicit order FK to the baseline; then re-check allocation uniqueness and consistency.
2. **Table 37 missing its referenced unique key:** job table 34 requires quote key `(production_job_id,id)`, but table 37 currently states only `UNIQUE(production_job_id,quote_version)`. Add the exact composite unique key to the baseline. The deferred job FK must target that exact ordered key.
3. **Digital asset composite ownership:** table 38 has independent product, variant and creator FKs in its column list, while the dependency matrix calls for composite product/creator and variant/product ownership. Add matching candidate parent keys and exact child tuples to the baseline; do not leave composite ownership only in prose.
4. **Entitlement composite ownership:** table 39 requires order-item/creator and digital-asset/creator consistency, but the digital asset definition must expose a matching `(id,creator_id)` key and order item must have `(id,creator_id)`. State nullable customer identity FK action and XOR semantics explicitly.
5. **Payout/fee/earning account consistency:** confirm `kp_creator_financial_accounts(id,creator_id)` is a required parent key and each child uses the same ordered columns; table 26's nullable `order_item_id` requires an explicit MATCH SIMPLE/nullability rule.
6. **FK delete actions are incomplete:** several auth actor references and some commerce FKs are described without ON DELETE behavior. Resolve every one in the baseline. Do not infer SET NULL or RESTRICT during implementation.
7. **Provider-charge allocation consistency:** table 44 must include `order_id` and reconcile it to the payment attempt's order through the composite FK; do not permit a separate order FK that can point to a different order.
8. **Wave graph correction:** fulfilments precede fulfilment items, which precede handoffs. The revised wave ordering now reflects these parents.

Until these schema defects/ambiguities are fixed in the authoritative baseline and independently reviewed, PR #16 remains a plan proposal, not an approval to draft SQL. Catalogue preflight data cleanliness does not waive these blockers.

## 5. Cross-migration implementation rules

1. **One logical responsibility per migration.** Do not create all 44 tables in one opaque migration.
2. **No destructive catalogue changes.** Existing identity, creator, product, variant, inventory, media, category, RLS and Storage behavior must remain intact.
3. **No object masking.** Avoid `IF NOT EXISTS` for tables, constraints, policies, triggers and functions where it can hide schema drift. Assert the expected object shape or fail.
4. **Stable names.** Use explicit constraint, index, policy and trigger names; verify names and definitions after application.
5. **Deferred cycles.** Create both sides before adding the quote/job composite FK or any other genuine cycle.
6. **Append-only finance.** Deny application UPDATE/DELETE on ledger, fee, earning, provider charge, refund evidence and audit records. Corrections are compensating entries.
7. **Integer money.** Store minor units as integer/bigint. Use PostgreSQL numeric intermediates for fee and allocation arithmetic; never floating point.
8. **Idempotency.** Unique idempotency scopes and request hashes must prevent duplicate order, payment event, reservation, refund, fee, earning and payout postings.
9. **Server authority.** Browser clients never set payment success, reserved inventory, fee/earning totals, ledger balances, provider custody or payout completion.
10. **Dormant means dormant.** No active fee/discount/commission policy seeds, provider credentials, webhook endpoints, scheduler activation or callable live payment/payout execution path.

## 6. Rollback and recovery strategy

Database migrations are not treated as safely reversible by dropping newly created tables once data or financial records exist.

### 6.1 Before any hosted application

- Take a verified backup of the disposable test database and record its checksum/restore evidence.
- Run the full migration chain from an empty database and from the exact preceding schema state.
- Capture schema-only snapshots before and after each wave.
- Test rollback by restoring the pre-wave backup into a separate disposable database, not by blindly executing destructive down-migrations.
- For a failed migration on a disposable database, discard/recreate the database and rerun from the last known-good migration boundary.
- Keep migration files immutable after merge; corrections are forward-only migrations.

### 6.2 If a separately authorized isolated hosted application is later considered

This plan does not authorize it. A later release runbook must require:
- explicit project-ref confirmation for `jkrpqmijurfhmdeyjcmm`;
- fresh backup and successful restore rehearsal;
- migration history and checksum verification;
- schema diff against the approved expected state;
- a bounded maintenance/stop condition and named approver;
- a forward-fix plan for any committed migration;
- a tested restore path if the migration is not safely forward-repairable;
- post-application verification of every new object and all existing catalogue invariants.

Never run rollback or migration commands against `owvvimydkjsjlrmnzvdi`. No Timau Union FC production database, old shop, payment or deployment step belongs in this project.

### 6.3 Data-preserving compensation

Once commerce records exist, correct business state through audited, idempotent compensating transactions. Do not delete paid orders, ledger entries, fee records, refunds, payout history, entitlements or audit evidence to simulate rollback. A failed external payment/refund/transfer is reconciled from authoritative provider evidence; it is not “rolled back” by guessing.

## 7. Isolated test and evidence requirements

All tests must run on disposable local Supabase stacks and/or ephemeral PostgreSQL 17 databases. Existing CI must remain green.

### 7.1 Migration and schema tests

- clean `supabase db reset` applies the complete migration chain from zero;
- second reset is deterministic and leaves the same schema/inventory;
- migration history has no gaps, duplicate versions or edited historical migrations;
- schema inventory verifies all 44 expected tables exactly once, expected columns/types/nullability/defaults/checks, all FK delete actions, unique/partial indexes and supporting keys;
- no unexpected commerce object or broad grant exists;
- the pre-existing 11 migrations still apply and existing tests remain green;
- restore a pre-commerce snapshot and a post-commerce snapshot in separate disposable databases; compare expected schema/data evidence.

### 7.2 RLS and authorization matrix

Test as anon, authenticated customer A/B, active creator A/B, suspended creator, provider staff A/B, marketplace admin, finance operator and service role:
- cross-customer, cross-creator and cross-provider reads/writes are denied;
- provider staff cannot invite, activate, suspend, revoke or change their own or another staff membership;
- creator cannot alter policy, fee, ledger, earning, payout, reserved stock, provider custody or payment status;
- customer cannot read payment secrets, other customers' orders, private assets, guest hashes or finance internals;
- anon cannot access carts, orders, payments, fulfilments, refunds, ledger, earnings, payouts or digital assets;
- privileged RPCs reject missing identity, wrong tenant, invalid lifecycle state and unauthorized role;
- SECURITY DEFINER search_path and EXECUTE privileges are verified.

### 7.3 Transaction, concurrency and idempotency tests

- mixed-creator order yields one order/payment attempt and creator-scoped fulfilments;
- duplicate checkout/payment/webhook/retry requests produce one logical result;
- two buyers competing for the last unit cannot oversell;
- reservation expiry, release, payment success and late success serialize correctly;
- duplicate or out-of-order webhooks cannot double consume stock or double credit;
- quote revision invalidates prior approval; no job starts without its own accepted quote;
- split production jobs cannot exceed ordered quantity, including concurrent job creation;
- handoff requires exactly one valid source and destination; custody does not change before confirmation;
- refund retries and ambiguous provider outcomes reconcile without duplicate ledger reversal;
- digital entitlement is granted once after verified payment and suspended/revoked according to refund/dispute state.

### 7.4 Financial arithmetic and ledger tests

- ledger transactions balance per currency;
- fee calculation uses 5% of discounted paid item less approved POD cost, half-up rounding, exactly once;
- payout path never assesses the 5% fee again;
- POD cost greater than sale creates a hold, never a negative payable;
- actual payment-provider charges allocate by deterministic largest remainder and sum exactly to provider evidence;
- zero allocation base routes to finance hold;
- creator-borne payout-transfer charge is separate from payment-processing allocation and platform fee;
- no double credit/debit across retries, reversals, refunds or payout failure;
- payout schedule handles 15th/30th Nairobi and February month-end, including leap and non-leap years;
- maker-checker prevents self-approval and duplicate batch execution.

Use deterministic fixtures and exact expected minor-unit amounts. No live provider API, real payment request, transfer, payout or customer account is used.

### 7.5 Lifecycle and privacy tests

- guest token is high entropy, hash-only at rest, rotated/revoked on merge; email alone cannot claim an order;
- guest/customer address XOR constraint is enforced and guest addresses are not reusable defaults;
- paid history survives product, variant, creator and provider lifecycle changes;
- private digital objects are not publicly readable; signed URLs are short-lived and never stored;
- access, audit, webhook and address retention behavior is tested against the approved retention schedule before activation;
- append-only event/finance tables reject UPDATE/DELETE from application roles;
- provider custody is distinct from product ownership;
- pickup/delivery choices do not introduce platform delivery fees or distance calculations.

### 7.6 Existing regression suite

The CI database job must continue to run:
- all current migration reset and pgTAP tests;
- Storage HTTP and signed-in member HTTP tests;
- backup/restore rehearsal;
- new commerce pgTAP suites;
- new concurrency/transaction tests in a suitable isolated harness.

A green frontend build or a successful migration command alone is not acceptance. Preserve logs, database version, migration list, schema diff, test counts, failure output, backup/restore checksums and commit SHA as review evidence.

## 8. Approval blockers before executable migration drafting

The following baseline questions must be resolved or explicitly scoped out before writing the migration SQL:
1. Final chart of accounts and balanced posting maps.
2. Creator earning availability/hold timing and refund/chargeback loss allocation.
3. Guest digital entitlement recovery and audited account-linking design.
4. Retention/privacy schedule for addresses, webhook payloads, audit and digital-access events.
5. Mixed pickup/delivery/digital fulfilment grouping.
6. Read-only catalogue duplicate/dependency preflight for composite parent keys.
7. Provider-margin disclosure and recipient treatment in production quotes.
8. Exact final FK/index/RLS/lifecycle/test mapping for all 44 definitions, including any remaining inconsistencies between the reconstructed table definitions and the matrix.

An unresolved financial or privacy approval must not be hidden by adding permissive defaults. Structural tables may be staged only if their dormant state is secure and their activation dependencies are explicit.

## 9. Acceptance checklist for this plan

- [ ] Baseline SHA and 44-table scope confirmed.
- [ ] All 44 tables mapped to one dependency wave and their exact parent dependencies.
- [ ] Existing catalogue keys and data preflight specified.
- [ ] No existing catalogue object is recreated or destructively altered.
- [ ] Cyclic constraints are explicitly deferred.
- [ ] RLS, grants, privileged functions and append-only rules have tests.
- [ ] Rollback/restore is tested on disposable databases.
- [ ] Existing CI regression suite is retained and extended.
- [ ] Finance/privacy/fulfilment blockers are resolved or remain hard activation gates.
- [ ] Explicit approval obtained before any migration SQL is authored.
- [ ] Separate explicit approval obtained before any hosted isolated-project application.

## 10. Current status

This is a proposed implementation plan only. No migration SQL, schema changes, policy seeds, role grants, payment integration, checkout, fulfilment, earning posting, digital entitlement activation or payout execution has been created or applied. No deployment has been requested or performed. The Timau Union FC production project and existing shop remain untouched.
