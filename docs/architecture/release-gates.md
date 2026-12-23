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
