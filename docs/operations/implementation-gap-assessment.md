# KREATIVE POD implementation gap assessment

**Reviewed:** 2026-12-27  
**Repository:** `jacqmurithi-ux/Kreativepod`  
**Reviewed main commit:** `6334cc8610d159c54bfcafe7d83b8bf23a6f0996`  
**Scope:** Merged code and local CI evidence only. No hosted Supabase writes, migrations, Edge Function deployments, DNS changes, Paystack dashboard changes, real payment capture/refund, production fulfilment, ledger posting or payout transfers.

## Executive assessment

PRs #1–#44 are merged. The mainline now contains guest and signed-in pickup/delivery order creation, immutable order snapshots, inventory reservation/expiry, payment attempts, server-side Paystack initialize/verify code, webhook event custody/recovery, a dedicated KREATIVE POD Paystack webhook, timestamped signature verification, and customer payment-status projections.

This is materially beyond the earlier PR #27 assessment, but it is **not a production-ready commerce system**. Order creation remains distinct from payment. Paystack integration is test-mode-only and disabled by default; the hosted Edge Function inventory is empty and dashboard endpoint registration remains paused. CI uses synthetic fixtures and does not perform Paystack HTTP or real transactions. Creator fulfilment, refund execution, verified-payment-to-ledger posting, and payout execution remain incomplete.

## Verified implementation inventory

| Area | Evidence in mainline | Assessment |
|---|---|---|
| Identity, member and creator access | Identity/catalogue migrations, creator membership controls, signed-in member HTTP tests | Implemented with local integration coverage |
| Catalogue and inventory | Product/variant/catalogue migrations, creator workspace, RLS tests | Implemented with local database coverage |
| Product moderation and edits | PR #25 and product review safeguards | New-product review flow and immediate published-product owner edits implemented with authorization/audit safeguards |
| Product media publication | PRs #22–#26; admin-only publication function, audit ledger and HTTP tests | Audited private-to-public copy path tested locally; hosted function not deployed |
| Signed-in and guest carts | PR #30 and cart RPCs | Implemented with token-bound guest and account-bound signed-in paths |
| Pickup order creation | PRs #29 and #31, #41; immutable snapshots, idempotency, transactional stock reservation | Implemented for guest and signed-in paths with local runtime coverage |
| Delivery order creation | PRs #32 and #42; server-managed rate cards, short-lived quotes, private address snapshots, idempotent order creation | Implemented for guest and signed-in paths; tariffs require reviewed configuration |
| Order history and status | PRs #34–#40; member/guest item snapshots, secure status projection and expiry explanations | Implemented with local tests; no payment-success inference from client |
| Paystack payment attempts | PR #33; server-owned initialize/verify, order access, idempotency, amount/currency/reference checks | Code implemented, test-mode-only, disabled by default; CI uses synthetic provider evidence |
| Webhook processing and recovery | PR #34; atomic claims, leases, retry/stale-claim recovery, redacted payload custody | Implemented in code and local runtime/pgTAP tests; scheduler not configured |
| Dedicated KREATIVE POD webhook | PR #43; tagged-event isolation, namespaced event IDs, server-to-server verification | Implemented in code; not deployed or registered in Paystack dashboard |
| Timestamped signature verification | PR #44; HMAC-SHA512 over timestamp + dot + exact raw bytes, ±300s freshness, multi-v1 and secret rotation | Implemented and covered by deterministic/HTTP tests |
| Creator fulfilment and production | Existing fulfilment/production-handoff records and schema | Foundation only; complete creator queue and guarded lifecycle not evidenced |
| Refunds and disputes | Refund records and related schema | Foundation only; provider refund, partial allocation, reversal and dispute workflows not evidenced |
| Financial ledger and fees | Ledger schema and fee/provider-charge arithmetic helpers | Foundation/calculation only; no complete idempotent verified-payment-to-balanced-ledger transaction evidenced |
| Payouts | Payout records and allocation schema | Foundation only; no maker-checker transfer execution or provider reconciliation workflow evidenced |
| Digital products | Entitlement schema and tests | Foundation; protected customer download delivery not evidenced |
| External notifications | In-app notifications | Email/SMS/push delivery, retries and operational alert routing not evidenced |
| Operations | Local backup/restore and two-stack Supabase recovery rehearsal | Local evidence; hosted PITR, monitoring, alerting and hosted restore remain unverified |

## Critical gaps to implement

### 1. Creator fulfilment and production lifecycle

- Add creator-scoped order queues sourced only from paid/authorized order projections; never expose another creator's line items or customer-private data.
- Define per-order-item lifecycle states for accepted, production, ready, dispatched/pickup-ready, completed, exception and cancellation, with explicit allowed transitions.
- Keep production quote/version approval bound to the exact order item, creator and customer-paid terms; record immutable quote snapshots and actor/timestamp audit evidence.
- Add fulfilment evidence, dispatch/pickup handover, completion confirmation, failed delivery and exception handling.
- Prevent fulfilment from starting on unpaid, expired, reversed, disputed or manually held orders.
- Add server-side authorization, RLS/privilege tests, cross-creator isolation tests, transition/idempotency tests and browser coverage.

### 2. Verified-payment-to-ledger lifecycle

- Define one server-side transaction boundary that consumes only independently verified Paystack payment evidence tied to the exact order, attempt, reference, KES amount and currency.
- Make payment-to-ledger posting idempotent by provider event/payment attempt/order identity; concurrent duplicate webhooks must produce one posting transaction.
- Validate that order-item snapshots, creator ownership, payment allocations and fee-policy version are immutable inputs to the posting.
- Post balanced append-only ledger entries for gross paid merchandise, delivery treatment, approved POD cost, platform fee, provider processing cost and creator payable; do not conflate provider charges with platform revenue.
- Apply the approved proposed 5% platform service fee once to the defined eligible item fee base; snapshot rate, policy version, fee base and rounded amount. Do not charge the fee again at payout.
- Allocate actual provider processing charges deterministically across creator order items; keep transfer charges separate and itemized.
- Hold late success, mismatched amount/currency/reference, expired reservation, reversal, dispute or ambiguous allocation for manual reconciliation; do not automatically fulfil or pay creators.
- Handle refunds/chargebacks through compensating append-only ledger transactions; never rewrite the original posting.
- Keep payout eligibility separate from earning recognition and require maker-checker approval and destination verification before any future transfer execution.
- Add pgTAP invariants, concurrency/runtime tests, replay tests, mismatch/late-success tests, balanced-entry assertions and reconciliation reports using synthetic fixtures only.

### 3. Refunds, disputes and reversals

- Implement authorized full/partial refund requests with provider verification and idempotency.
- Allocate partial refunds to immutable order items and creator balances deterministically.
- Add dispute/chargeback holds, evidence custody, resolution and compensating ledger entries.
- Revoke digital entitlements only according to explicit refund/dispute policy and auditable transitions.
- Keep real provider refund calls disabled until a separate explicit activation gate.

### 4. Payout execution and financial operations

- Implement payout eligibility, scheduled batches (15th/30th Africa/Nairobi), carry-forward holds, maker-checker approvals, destination verification, transfer initiation, callback reconciliation and safe retry.
- Enforce the 5% platform service fee only at the eligible sale posting; no second commission or extra percentage at payout.
- Separate provider processing charges, transfer charges, production costs and platform fee revenue.
- Require balanced append-only ledger transactions and reconciled batch totals before any transfer.
- Keep transfer execution disabled pending separate owner approval.

### 5. Customer, creator and admin journeys

- Complete creator order/fulfilment workspace, customer order tracking, production quote approval and exception/refund communication.
- Complete platform-admin reconciliation, disputes, holds, refund review and financial audit views.
- Add browser journeys for guest and signed-in customers, multiple creators, suspended creators and platform administrators.
- Add accessibility, responsive, load and security coverage for the full lifecycle.

### 6. Hosted readiness and operations

- Continue read-only review of hosted Auth redirect/provider/SMTP, Storage policies/buckets, API exposure, secrets, network restrictions, backup/PITR retention and monitoring.
- Current hosted preflight: project `jkrpqmijurfhmdeyjcmm` is active; Edge Function inventory returned empty. Secret presence cannot be verified with the available read-only connector.
- Confirm branch protection, required reviews and CI status checks.
- Define RPO/RTO, incident owner, escalation contacts, support process, alert routing and rollback/restore authority.
- If separately approved, rehearse restoration into a disposable hosted recovery project; never use the live project as a test target.

## Execution order

1. Implement creator-scoped fulfilment and production lifecycle with strict paid-order gating, audit trail and isolation tests.
2. Implement the idempotent verified-payment-to-balanced-ledger transaction, immutable fee/cost snapshots and manual-reconciliation holds.
3. Add refund/dispute compensating transactions and reconcile all edge cases.
4. Implement payout eligibility, batch review and maker-checker execution orchestration in disabled mode.
5. Complete customer/creator/admin browser journeys, digital delivery and external notifications.
6. Run security, concurrency, replay, recovery, accessibility and operational readiness gates.
7. Complete read-only hosted configuration review and record remaining unknowns.
8. Obtain separate explicit authorization before any hosted migration, Edge Function deployment, Paystack dashboard registration, provider refund, live payment, production fulfilment, ledger posting or payout activation.

## Release boundary

Post-merge CI run [52114722321](https://github.com/jacqmurithi-ux/Kreativepod/actions/runs/52114722321) passed frontend and database jobs on `6334cc8610d159c54bfcafe7d83b8bf23a6f0996`; GitHub Pages run [52114722323](https://github.com/jacqmurithi-ux/Kreativepod/actions/runs/52114722323) passed for the static frontend. CI includes local migrations, pgTAP, Storage/media HTTP, disabled Paystack safety tests, dedicated webhook HTTP tests, signed-in member tests, pickup concurrency/expiry and isolated recovery. These tests do not use real Paystack transactions and do not prove hosted configuration or live commerce readiness.

The hosted read-only preflight found no deployed Edge Functions and could not inspect secret presence. No hosted SQL, migration, secret change, function deployment, Paystack dashboard registration, payment, refund, production fulfilment, ledger posting or payout transfer was performed. The Paystack dashboard remains paused.

The Timau Union FC Supabase project, website, shop, customers, orders, payments and donations are excluded. KREATIVE POD uses its own isolated Supabase project. No Vercel deployment is part of this plan.
