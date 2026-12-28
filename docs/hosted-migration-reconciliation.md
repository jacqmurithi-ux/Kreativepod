# Hosted commerce schema reconciliation

Captured read-only on 2026-12-27 from KREATIVE POD Supabase project `jkrpqmijurfhmdeyjcmm` (PostgreSQL 17.12). This document contains schema metadata only; no production row data or credentials.

## Hosted catalog inventory

- Public base tables: 58
- KREATIVE POD `kp_*` tables: 44
- The 44-table manifest is in `docs/hosted-commerce-schema-manifest.json`.
- All 44 listed commerce tables have RLS enabled.
- The manifest records each table's columns, types, defaults/check hints, primary keys, foreign keys, and RLS-enabled state. It does not yet contain a complete table-by-table inventory of indexes, check constraints, policies, triggers, grants, ownership, or function definitions.

## Hosted migration history matched by migration name

| Hosted version | Hosted migration name | Repository migration |
|---|---|---|
| `20261226233507` | `commerce_cart_order_foundation` | `20261227100000_commerce_cart_order_foundation.sql` |
| `20261226233605` | `commerce_order_items_reservations` | `20261227103000_commerce_order_items_reservations.sql` |
| `20261226233616` | `commerce_payment_evidence` | `20261227110000_commerce_payment_evidence.sql` |
| `20261226233628` | `commerce_event_provider_roots` | `20261227113000_commerce_event_provider_roots.sql` |
| `20261226233638` | `commerce_fulfilment_refund_records` | `20261227120000_commerce_fulfilment_refund_records.sql` |
| `20261226233648` | `commerce_digital_entitlements` | `20261227123000_commerce_digital_entitlements.sql` |
| `20261226233700` | `commerce_financial_foundation` | `20261227130000_commerce_financial_foundation.sql` |
| `20261226233710` | `commerce_production_handoffs_addresses` | `20261227140000_commerce_production_handoffs_addresses.sql` |
| `20261226233720` | `commerce_payouts_provider_charge_allocations` | `20261227143000_commerce_payouts_provider_charge_allocations.sql` |
| `20261226233732` | `authenticated_cart_commands` | `20261227150000_authenticated_cart_commands.sql` |
| `20261226233743` | `expire_pickup_inventory_reservations` | `20261227170000_expire_pickup_inventory_reservations.sql` |
| `20261226233757` | `fix_cart_add_item_column_ambiguity` | `20261227180000_fix_cart_add_item_column_ambiguity.sql` |

The version identifiers differ; do not replay repository migration files against the hosted project based on timestamp ordering alone.

## Hosted payment dependency snapshot

Hosted `kp_payment_attempts` has 13 base columns and does not yet have:
- `authorization_url`
- `provider_transaction_id`
- `verified_at`
- `provider_charge_minor`
- `provider_charge_verified_at`

Hosted `kp_payment_webhook_events` has 12 base columns and does not yet have `processing_started_at`.

No hosted public functions matching the PR #47 `kp_payment_*` workflow functions were found during read-only inspection. The hosted schema does contain the baseline payment tables, orders, order items, reservations, inventory, audit events, and outbox.

## Repository migrations not matched by hosted migration name

- `20261227160000_transactional_pickup_order_reservations.sql`
- `20261227250000_guest_cart_commands.sql`
- PR #47 additions:
  - `20261227280000_paystack_payment_attempt_workflow.sql`
  - `20261227290000_payment_reconciliation_recovery.sql`
  - `20261227330000_capture_verified_paystack_processing_charge.sql`

Their hosted deployment state must be treated as absent unless independently confirmed. In particular, the read-only inspection found only `kp_inventory_expire_pickup_reservations(integer)` among the searched order/payment/guest-cart workflow RPCs; the PR #47 payment RPCs and guest-cart RPCs were not present.

## Rehearsal boundary

The PR #47 PostgreSQL 17.12 workflow uses a synthetic structural baseline assembled from repository commerce DDL and selected hosted catalog metadata. It does not clone the entire hosted database, all 58 public tables, or all 44 commerce tables and their complete object metadata. A green result therefore demonstrates migration execution against the covered dependency fixture, not full production schema equivalence.

No hosted migrations, writes, deployments, payment operations, ledger postings, fulfilment, earnings, commissions, or payouts were performed during this reconciliation.
