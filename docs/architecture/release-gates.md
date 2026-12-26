# Implementation and release gates

## Development gate

- Every database change is an ordered migration committed to this repository.
- Run clean-install migration tests against disposable PostgreSQL 17 environments.
- Test role isolation and Row Level Security for anonymous visitors, customers, creators, and platform administrators.
- Run frontend unit tests and a production build in CI.
- Test one shared catalogue, one cart, and one checkout across products owned by different creators.

## Commerce gate

- Validate all prices, discounts, stock, creator ownership, and totals on the server.
- Use idempotency keys for payment and webhook processing.
- Keep payment credentials server-side and use provider sandbox mode first.
- Record order, commission, refund, and payout movements in an auditable append-only ledger.
- Test duplicate webhooks, failed payments, refunds, stock release, and concurrent last-unit purchases.

## Administration gate

- Platform-admin authorization must be explicit and independent of creator status.
- Sensitive actions require server-side authorization and audit records.
- Financial dashboards must derive from reconciled ledger entries, not editable client totals.

## Production gate

- Complete security review, database advisors, integration tests, accessibility checks, and rollback rehearsal.
- Confirm hosting and domain plan without Vercel.
- Obtain separate explicit approval before applying production migrations, enabling live payments/payouts, or changing DNS.
- Never modify Timau Union FC systems as part of KREATIVE POD work.


## Current operational readiness

The current implementation CI is green, but this is not a production approval. The release-readiness assessment and recovery runbook are maintained at:

- `docs/operations/release-readiness.md`
- `docs/operations/recovery-runbook.md`

Before release, commit a package lockfile and use `npm ci`; review/pin GitHub Actions to immutable SHAs; inspect hosted configuration without changing it; run database security advisors in an approved disposable environment; rehearse restore and frontend rollback; and define RPO/RTO and incident ownership.

The recovery rehearsal has not been run. No hosting target is selected. No hosted Supabase configuration has been inspected or changed. PR #1 remains draft/unmerged and the release decision remains **NO-GO**.


## Creator revenue and payout gates

The proposed revenue model is documented in `docs/architecture/creator-revenue-model.md`. It is not an authorization to activate commerce.

Before any financial schema or execution code is approved:
- Confirm the 5% fee is assessed once against eligible creator earnings included in a scheduled payout; do not also charge a checkout commission.
- Snapshot the effective fee policy version, eligible payout base, fee amount, separately disclosed provider charges and net transfer on each payout item.
- Ensure digital products use the same 5% payout fee initially, with no additional digital marketplace percentage.
- Require immutable creator-approved POD quote versions; isolate production cost to its own order item and creator.
- Keep any production coordination margin separately disclosed and subject to an approved pricing policy.
- Exclude held earnings from the current fee base and carry them forward; never assess the fee twice.
- Require balanced, append-only ledger transactions and idempotent payout/refund processing.
- Require maker-checker payout approval, verified payout destinations and reconciliation evidence.
- Test refund/chargeback reversals without rewriting original ledger entries.

The 5% policy is a proposed architecture decision only. Checkout, payment processing, production activation, fulfilment, earning posting, payout execution, subscription billing and paid promotion remain disabled. No hosted migration or deployment is authorized by this document.
