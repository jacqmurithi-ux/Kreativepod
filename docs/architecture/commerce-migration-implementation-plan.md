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

The merged baseline contains stale historical provenance text in its older release-boundary section (it still describes PR #15 as pending). The implementation plan uses the actual merged main-branch baseline at the SHA above as its controlling reference. Correct that stale text in a later documentation-only correction before declaring the baseline cleanly frozen; do not silently interpret the old status text as current.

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

Create provider dependencies first:
1. `kp_fulfilment_locations` (31)
2. `kp_provider_services` (32)
3. `kp_provider_staff_memberships` (36)
4. `kp_product_fulfilment_options` (33)
5. `kp_production_jobs` (34)
6. `kp_production_quotes` (37)
7. `kp_fulfilment_handoffs` (35)
8. `kp_fulfilments` (8)
9. `kp_fulfilment_items` (9)

After both jobs and quotes exist, add the deferred composite accepted-quote FK proving the quote belongs to the same job. Keep `accepted_quote_id` nullable during initial construction, but production-state transition must require a valid accepted quote. `job_sequence` is mandatory and unique per order item. The privileged allocator must lock the parent order item and enforce aggregate non-cancelled job quantity not exceeding purchased quantity.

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
