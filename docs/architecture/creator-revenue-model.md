# KREATIVE POD creator revenue model

**Status:** Proposed architecture on an isolated feature branch. Documentation only.  
**Activation:** Disabled. No payment, checkout, production, fulfilment, earning posting, or payout execution is enabled.  
**Scope:** KREATIVE POD isolated project only. Timau Union FC production and its existing shop are excluded.

## 1. Revenue model

KREATIVE POD's proposed revenue model has the following streams:

| Revenue stream | Rule | Implementation status |
|---|---|---|
| Creator payout service fee | 5% of eligible creator earnings included in each scheduled payout; deducted once at payout | Policy proposed; no collection or payout execution |
| POD production margin | Transparent, separately disclosed margin only where KREATIVE POD coordinates production | Requires provider quote and margin approval; no production activation |
| Digital products | Included in the 5% payout fee initially; no additional marketplace commission | Digital delivery design only; no access activation |
| Creator subscriptions | Optional future monthly plans | Deferred; no subscription billing |
| Featured promotion | Optional, clearly labelled paid placements | Deferred; no advertising billing |
| Delivery | No platform delivery margin; customer and creator/provider arrange delivery and payment outside platform | No delivery charge calculation |
| Payment-provider costs | Disclosed separately from the platform fee | Must be itemized; no provider integration active |

There is no additional creator commission on top of the 5% payout fee. Digital products do not incur a second percentage fee under the initial model.

## 2. Creator earning and payout calculation

The earning and payout stages are distinct.

1. Customer payment, when eventually enabled, is verified.
2. The relevant order item is attributed to its creator.
3. An approved POD production cost is deducted only from the proceeds of its own order item/job.
4. The resulting creator entitlement is recorded in the creator earning ledger.
5. Eligible earnings accumulate until the scheduled payout.
6. The 5% platform service fee is calculated against the eligible amount actually included in that payout.
7. The creator receives 95% of that payout amount.

Formula:

`platform_fee = round(eligible_payout_amount_minor * 500 / 10000)`

`creator_transfer = eligible_payout_amount_minor - platform_fee - separately_disclosed_provider_charges`

Provider charges are not silently folded into the 5% fee. If provider charges are borne by the platform, they are a platform operating expense; if contractually passed through, they must be disclosed and separately recorded.

Example: eligible payout KSh 2,000; platform fee KSh 100; creator receives KSh 1,900 before any separately authorized and disclosed provider charge.

### Eligibility and holds

- Held, disputed, unverified, reversed, or otherwise ineligible earnings are excluded from the current payout fee base.
- Held amounts carry forward and are assessed when they become eligible for a later payout.
- The fee is charged once per payout item, not at checkout and again at payout.
- Use integer minor units and a versioned rounding rule.
- For each payout item, persist the eligible base, policy version, fee amount, any separately disclosed provider charge, and net transfer.
- If the fee rounds to zero for a very small payout, record the zero result consistently; do not add a hidden minimum fee.
- Failed payouts are not treated as paid. A retry must be idempotent and reconciled against the provider reference.

## 3. POD production revenue

POD production is priced per job.

- A production job belongs to exactly one order item and one creator.
- The provider submits an immutable, versioned quotation with scope, currency, price and validity.
- The creator approves the exact quotation version before production is authorized.
- Any revision creates a new quote version and invalidates the previous approval for the changed price/scope.
- The creator's production cost is deducted only from that item's proceeds.
- A KREATIVE POD production coordination margin, if charged, must be a separately disclosed line in the approved quote or invoice. It must not be hidden in the provider's cost or deducted again as a second creator commission.
- No production begins without verified payment, an accepted valid quote, and explicit future operational activation.
- If the approved cost plus any disclosed margin exceeds available item proceeds, hold for review; never create a negative creator earning or debit another creator.

The margin amount/rate and whether it is charged to the creator or customer remain subject to a separate approved provider-pricing policy. No margin is assumed in the financial calculation until approved.

## 4. Digital products

Digital products use the same creator payout fee as physical products initially.

- Do not impose an additional digital marketplace percentage fee.
- Digital asset objects must be private; public catalogue responses never expose storage paths or permanent download URLs.
- An entitlement is created only after verified payment.
- Authenticated customer or securely verified guest access is required.
- Download links are short-lived and issued only after checking entitlement status.
- Refund, chargeback, expiry or authorized suspension can revoke future access.
- Access events are append-only and do not store raw guest tokens.
- Asset version, checksum, content type and ownership are recorded.

## 5. Discounts

Creators may authorize discounts only within an active platform-approved agreement.

- Platform administrators approve discount caps, minimum price floors, currency and effective dates.
- Creators cannot change their own policy limits.
- The server validates every applied discount against the active policy.
- Order items snapshot list price, discount amount, discounted paid amount and policy version.
- The platform payout fee is calculated later against eligible creator payout earnings; it is not calculated as an extra checkout commission.

## 6. Payout schedule and controls

- Payouts are scheduled twice monthly: the 15th and 30th in `Africa/Nairobi`.
- February's second payout occurs on the last calendar day of February (28th or 29th).
- Batch identity is unique by scheduled date, currency and payout cycle.
- A payout batch snapshots eligible balances before approval.
- Maker and checker must be different authorized people.
- A creator cannot approve their own payout.
- Destination ownership must be verified through the protected payout provider; only protected provider references are stored.
- Destination changes require re-verification.
- Failed or held transfers remain auditable and carry forward.
- No creator can edit ledger entries, payout fee entries or payout status.

## 7. Ledger treatment

The append-only ledger is authoritative. Balance snapshots and dashboards are projections.

At payout, for eligible creator payable amount P and platform fee F, the conceptual posting is:

- Debit creator payable: P
- Credit platform fee revenue: F
- Credit payout clearing/cash: P - F

If separately disclosed provider charges are contractually deducted from the creator transfer, represent them with a separate fee/expense/liability account and distinct ledger entry; never combine them with the platform's 5% fee.

POD production cost and any approved production margin must be posted against the specific order item/job. Refunds and chargebacks create new reversal/adjustment transactions; they never edit or delete the original entries.

Every posted ledger transaction must balance by currency. Each financial posting must be idempotent and linked to its originating order, payout, refund or provider event.

## 8. Required schema responsibilities

- `kp_platform_fee_policies`: versioned payout-fee rate (500 basis points), eligible-base definition, rounding rule, effective period and approver.
- `kp_platform_fee_entries`: one fee record per creator payout item, linked to the payout item and balanced ledger transaction; records base, policy version and fee.
- `kp_production_jobs`: exactly one order item and creator per job.
- `kp_production_quotes`: immutable quote versions and creator approval of the exact version.
- `kp_creator_earning_entries`: creator entitlement after applicable approved item-level POD cost, before payout service fee.
- `kp_ledger_entries`: balanced entries for creator payable, platform fee revenue, production payable, and payout settlement.
- Refund and chargeback records: append-only reversals and adjustments.
- Payout items: snapshot eligible amount, fee base, fee, separately disclosed charges, net transfer and policy version.

The fee policy must not be stored as a hard-coded UI constant. The server reads the applicable effective policy and snapshots it to each payout fee entry.

## 9. Revenue projections

At a 5% payout service fee, before expenses and taxes:

| Eligible creator payouts per month | Gross platform payout-fee revenue |
|---:|---:|
| KSh 100,000 | KSh 5,000 |
| KSh 500,000 | KSh 25,000 |
| KSh 1,000,000 | KSh 50,000 |
| KSh 5,000,000 | KSh 250,000 |
| KSh 10,000,000 | KSh 500,000 |

These are illustrative gross revenues, not profit forecasts. They exclude production margin, subscriptions and promotion revenue, and do not subtract operating expenses, provider costs, taxes, refunds or chargebacks.

## 10. Explicit non-goals and release gates

This branch must not activate or implement live execution for:
- Checkout or order payment collection.
- Payment provider credentials, payment requests or webhook processing.
- POD production authorization or production execution.
- Physical fulfilment, delivery pricing or courier payments.
- Creator earning posting or payout transfers.
- Subscription billing, featured-ad billing or paid promotion.

Before any financial migration is drafted for implementation, review and approve:
1. Fee base definition and effective-date policy.
2. Provider-charge allocation.
3. POD quote/margin and cost allocation rules.
4. Refund, dispute and chargeback allocation.
5. Accounting chart of accounts and settlement treatment.
6. RLS, privileged function boundaries, idempotency and reconciliation tests.
7. Payout maker/checker and destination-verification controls.

No hosted Supabase changes, no production deployment and no Timau Union FC changes are authorized by this document.
