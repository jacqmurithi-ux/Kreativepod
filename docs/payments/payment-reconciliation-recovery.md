# KREATIVE POD payment reconciliation and recovery

## Operating boundary

This increment is designed for isolated/test-mode verification. Provider actions remain disabled unless all three server-side conditions are true:

- `PAYSTACK_TRANSACTIONS_ENABLED=true`
- `PAYSTACK_MODE=test`
- `PAYSTACK_SECRET_KEY` starts with `sk_test_`

The storefront payment controls remain feature-flagged off by default. No live Paystack key, hosted Supabase migration, Edge Function deployment, scheduler, refund, fulfilment, ledger posting, creator earnings, commission, or payout is enabled by this change.

## Payment state interpretation

| Provider result | Attempt state | Order payment state | Recovery guidance |
| --- | --- | --- | --- |
| `pending`, `ongoing`, `processing` | pending | unchanged | Keep the order unpaid and let the customer refresh status or request verification again. |
| `failed`, `abandoned` | failed | failed (unless already paid) | A new attempt may be created only while the order and every inventory reservation remain eligible. |
| `success` | succeeded | paid | Accept only after exact provider reference, KES amount/currency, test-domain evidence, and active reservations are verified. |
| `reversed` | reversed | reversed | Preserve the reversal state; do not treat it as a new payment success. |

A successful attempt cannot be downgraded by stale pending/failed evidence. A reversed attempt cannot be restored by stale success evidence.

## Webhook retry and stale-claim recovery

1. Validate the Paystack signature against the exact raw request body.
2. Store only the redacted event projection and a SHA-256 hash of the raw payload.
3. Claim `received` or `failed` events using the service-role-only `kp_payment_webhook_claim` function.
4. A claim is a single atomic update. A concurrent duplicate cannot take a fresh processing lease.
5. A processing lease becomes reclaimable after two minutes. Legacy processing rows without the lease column timestamp use their original receipt time.
6. A failed verification returns a retryable response and records a failed processing state. A later delivery can claim it again.

There is intentionally no scheduled webhook sweeper or provider-polling job in this increment. Recovery is driven by a later provider webhook delivery or an authorized customer status/verification request. Scheduling requires a separate deployment and authorization gate.

## Reservation expiry coordination

- Payment initialization, payment verification, order authorization, and the reservation expiry worker use reservation-first locking, then the order row.
- The bounded service-role expiry worker releases expired unpaid or failed reservations for pickup and delivery orders. It expires the order only when no reserved rows remain.
- The worker is not scheduled by this migration. Any cron/queue trigger must be configured and verified separately.
- A payment success arriving after any required reservation has expired is rejected from automatic acceptance and held for manual reconciliation. This code does not restore inventory or fulfil the order.

## Customer status

The status endpoint returns only the authorized order's payment status, total/currency, redacted Paystack attempt history, and reservation activity/expiry. Signed-in requests must prove order ownership. Guest requests must supply both the order number and the matching 64-character access secret. Contact details and access secrets are never returned.

Customers can refresh status while checkout is disabled. Initialize and verify provider actions remain behind the test-mode server gate and the disabled-by-default storefront flag.

## Manual exception handling

For a late provider success, amount/currency mismatch, unknown reference, or reversal conflict:

1. Preserve the webhook hash, redacted event, provider reference, and attempt audit evidence.
2. Compare the provider's server-verified transaction reference, amount, currency, transaction ID, and mode with the immutable order snapshot.
3. Check the reservation rows and expiry timestamps.
4. Do not mark the order paid, recreate stock, fulfil, issue a refund, or post creator earnings from this recovery path.
5. Escalate for an explicitly authorized, separately audited manual decision.

Never use a customer-supplied screenshot, browser redirect, or webhook body alone as proof of payment; server-side provider verification and exact order reconciliation are required.
