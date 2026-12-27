# PR #47 — intended hosted baseline reconciliation

Status: **BLOCKED / NO-GO**  
Target project: `owvvimydkjsjlrmnzvdi`  
Observed server: PostgreSQL 17.11  
PR head inspected: `24ac47931acf37812b3bb939ce564d58110b901c`  
Reconciliation branch: `reconcile/pr47-hosted-baseline-owvvimydkjsjlrmnzvdi`

## Evidence boundary

This report is based on read-only catalog queries against the intended Supabase project and source inspection at the exact PR head. No row data was queried, and no hosted DDL, grants, deployments, or payment operations were performed.

The hosted migration history ends at `20261218131750 create_kp2_schema_export_role`. It includes the Timau shop migrations and KREATIVE POD catalog/creator migrations, but does not include the commerce wave migrations named in PR #47's manifest.

The PR's `docs/hosted-commerce-schema-manifest.json` identifies project `jkrpqmijurfhmdeyjcmm`, PostgreSQL 17.12, and 44 `kp_*` commerce tables. That is not the intended project. Its accompanying reconciliation document explicitly describes an incomplete object inventory and a synthetic compatibility fixture.

## Confirmed target catalog

The intended project contains these KREATIVE POD objects:

- `public.kp_categories`
- `public.kp_creator_applications`
- `public.kp_creator_members`
- `public.kp_creators`
- `public.kp_products`
- `public.kp_product_variants`
- `public.kp_variant_inventory`
- `private.kp_creator_application_notes`
- `private.kp_inventory_events`
- `private.kp_marketplace_admins`
- `private.kp_marketplace_audit`

The target project also contains the existing Timau shop objects, including `public.shop_products`, `public.shop_orders`, `public.shop_order_items`, `public.shop_payments`, `public.shop_stock_movements`, `public.shop_fulfillment_events`, and `private.shop_checkout_rate_limits`.

The hosted inventory model is variant-based: `public.kp_variant_inventory(variant_id, quantity_on_hand, quantity_reserved, updated_at)`. Do not create or substitute a generic `public.inventory` table, and do not rewrite this model as part of payment-attempt work.

## Migration-by-migration gate

| Migration | Intended change | Target-project evidence | Status |
|---|---|---|---|
| `20261227100000_commerce_cart_order_foundation.sql` | carts, cart items, order headers | Required `public.products` and `public.product_variants` are not the target catalog tables; target has `kp_products` and `kp_product_variants`. | BLOCKED |
| `20261227103000_commerce_order_items_reservations.sql` | order-item snapshots and reservations | Requires `public.creator_memberships`, `public.products`, and `public.product_variants`; target catalog uses `kp_creator_members`, `kp_products`, `kp_product_variants`. | BLOCKED |
| `20261227110000_commerce_payment_evidence.sql` | payment attempts, webhook events, idempotency | These payment-evidence tables are absent from target catalog. | BLOCKED |
| `20261227130000_commerce_financial_foundation.sql` and related commerce waves | financial/audit/outbox dependencies | Not recorded in target hosted migration history; full dependency chain not established. | UNVERIFIED / BLOCKED |
| `20261227280000_paystack_payment_attempt_workflow.sql` | adds authorization/verification fields and payment RPCs | Alters `kp_payment_attempts` and depends on `kp_orders`, `kp_inventory_reservations`, `kp_commerce_audit_events`, `public.inventory`, and `extensions.digest`. These commerce objects are not present in the target catalog. | BLOCKED |
| `20261227290000_payment_reconciliation_recovery.sql` | webhook recovery/status RPC and reservation expiry | Alters `kp_payment_webhook_events`; references the commerce order/reservation model and `public.inventory`. Required tables are absent. | BLOCKED |
| `20261227330000_capture_verified_paystack_processing_charge.sql` | provider charge evidence and wrapper function | Alters `kp_payment_attempts` and calls `kp_payment_attempt_apply_verification`, introduced by the preceding workflow migration. The table and function are absent in target. | BLOCKED |

The last three migrations are PR #47 additions or direct predecessors in its chain; the earlier commerce migrations are prerequisites in the repository, not evidence of deployment to the intended project. Source inspection found additional hard incompatibilities: the cart/order migration targets `public.products` and `public.product_variants`; the order-item migration targets `public.creator_memberships`; and the recovery migration updates `public.inventory`. The intended target catalog instead has `public.kp_products`, `public.kp_product_variants`, `public.kp_creator_members`, and `public.kp_variant_inventory`. The exact key/foreign-key shape and RLS contract must be reconciled; simple table-name substitutions are not an acceptable fix.

## Rehearsal design requirements

The current workflow `.github/workflows/pr47-postgres-17-12-compatibility.yml` starts an isolated PostgreSQL 17.12 service and checks out the PR head. It is useful for fixture execution, but its current fixture is not a clone of the intended hosted project.

Before treating a rehearsal as meaningful:

- The read-only exporter is provided at `scripts/export-intended-hosted-schema-baseline.sql`. It emits structural metadata only; it is not a restorable DDL dump and has not yet been executed as a CI artifact. A schema-only DDL export must still be produced from an authorized read-only database connection and checked for secrets or environment-specific statements before it is used in CI.

1. Generate a structural baseline from `owvvimydkjsjlrmnzvdi`, PostgreSQL 17.11, including all 78 public/private relations and their relevant dependencies, not only `kp_*` tables.
2. Include column types/defaults/nullability/generated identity, constraints, indexes and predicates, RLS flags, policies, triggers, trigger functions, routines, ownership, ACLs/grants, extensions, and migration history.
3. Include auth/storage/extension dependencies used by the selected objects, without copying production row data or secrets.
4. Decide explicitly whether the supported disposable rehearsal target is PostgreSQL 17.11 or 17.12. The currently stated target is 17.12, so the version difference must be tested and documented rather than hidden.
5. Reconcile the commerce schema design with the real KREATIVE POD `kp_*` catalogue and variant inventory model. Do not add aliases or generic inventory tables merely to make the existing fixture pass.
6. Apply the complete intended migration chain only to a disposable database, then compare catalog state, functions, privileges, and RLS behavior. Preserve SQL, logs, hashes, and the exact PR head SHA as artifacts.

## Security and preservation constraints

- Do not alter `private.shop_checkout_rate_limits`; it is RLS-disabled in the inspected target and requires a separate reviewed policy decision.
- Preserve Timau shop tables, orders, payments, stock movements, fulfilment history, and customer data.
- Preserve `private.kp_marketplace_admins` and `public.kp_variant_inventory`.
- Do not activate checkout, Paystack calls, ledger posting, fulfilment, creator earnings, commissions, or payouts.
- No production migrations, schema changes, grants/revokes, merges, or deployments are authorized by this report.

## Current decision

**NO-GO.** The project identity mismatch is resolved for this reconciliation by selecting `owvvimydkjsjlrmnzvdi` as the target. The PR's old manifest and fixture remain unsuitable for this target. The migration chain itself must be redesigned/reconciled before a PostgreSQL rehearsal can establish compatibility.
