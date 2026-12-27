# KREATIVE POD creator revenue model

**Status:** Proposed architecture on an isolated feature branch. Documentation only.  
**Activation:** Disabled. No payment, checkout, production, fulfilment, earning posting, or payout execution is enabled.  
**Scope:** KREATIVE POD isolated project only. Timau Union FC production and its existing shop are excluded.

## 1. Revenue model

KREATIVE POD's proposed revenue model has the following streams:

| Revenue stream | Rule | Implementation status |
|---|---|---|
| Creator sales service charge | Versioned rate configured by authorized platform administrators; currently proposed at 5% for review, not fixed | Policy proposed; no collection or financial posting active |
| POD production margin | Transparent, separately disclosed margin only where KREATIVE POD coordinates production | Requires provider quote and margin approval; no production activation |
| Digital products | Applicable versioned platform sales service charge; no POD cost means the discounted paid digital sale is the fee base | Digital delivery design only; no access activation |
| Creator subscriptions | Optional future monthly plans | Deferred; no subscription billing |
| Featured promotion | Optional, clearly labelled paid placements | Deferred; no advertising billing |
| Delivery | No platform delivery margin; customer and creator/provider arrange delivery and payment outside platform | No delivery charge calculation |
| Payment-provider costs | Borne by creators and disclosed separately from the platform fee | Pro-rata allocation to creator order items; no provider integration active |

Commission is disabled. The proposed 5% platform sales service charge is not fixed and is not described or implemented as a second commission. Provider charges are not included in the platform fee.

## 2. Creator earning and payout calculation

The sales charge and payout transfer are separate stages.

1. Customer payment is verified.
2. Each paid order item is attributed to its creator.
3. Deduct only the approved POD production cost attributable to that same order item; non-POD items have zero POD cost.
4. Calculate the applicable versioned platform service charge on the remaining order-item sale amount.
5. Allocate the actual payment-processing provider charge to creator items in proportion to their customer-paid merchandise amounts after discounts, using deterministic largest-remainder rounding. The creator bears this cost.
6. Record the creator's pending/net entitlement and its separate cost components after payment verification and required cost data are confirmed.
7. Accumulate eligible creator balances for the scheduled payout dates. No platform percentage is deducted again at payout.

Formula, per order item:

`fee_base_minor = paid_merchandise_minor - approved_pod_cost_minor`

`platform_fee_minor = round_half_up(fee_base_minor * policy_rate_basis_points / 10000)`

`creator_entitlement_minor = fee_base_minor - platform_fee_minor - allocated_payment_provider_charge_minor`

POD cost cannot exceed the paid item sale for a normal earning calculation. If it does, place the item on a finance/loss-review hold; do not create a negative creator balance or assess a negative fee base. If approved POD cost or actual provider charge is not yet known, create a pending earning and finalize it with an append-only adjustment once confirmed.

Example: paid sale KSh 2,000; approved POD cost KSh 800; fee base KSh 1,200; 5% platform charge KSh 60. The creator entitlement is KSh 1,140 before the separately allocated payment-provider charge. For a non-POD sale of KSh 2,000, the platform charge is KSh 100.

Payment-processing provider charges are allocated by actual paid item value after discounts, not by POD cost. This allocation is a separate ledger cost and is not included in the platform-fee base. Any payout-transfer provider charge is also creator-borne, itemized separately, and deducted from the transfer amount. Neither type of provider charge is hidden in the 5% platform service charge.

### Eligibility and holds

- Held, disputed, unverified, reversed, or otherwise ineligible earnings do not enter a payout batch; they carry forward.
- The applicable sales charge is assessed once per paid order item after its approved POD cost is known; it is never assessed again on payout.
- Use integer minor units and a versioned half-up rounding rule.
- Persist the order-item sale, discount, approved POD cost, fee base, policy version, platform charge, allocated provider charge and creator entitlement.
- If the fee rounds to zero for a very small sale, record zero consistently; do not add a hidden minimum fee.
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

Digital products use the applicable versioned creator sales service charge; the rate is adjustable by authorized platform administrators after review. As no POD cost applies, the fee base is the discounted paid digital sale amount.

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
- The versioned platform service charge is calculated on the creator's paid order-item sale after approved POD cost; it is not a separate commission and is not charged again at payout.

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
- No creator can edit ledger entries, sales fee entries or payout status.

## 7. Ledger treatment

The append-only ledger is authoritative. Balance snapshots and dashboards are projections.

At sale attribution, for paid merchandise amount S, approved POD cost C, platform charge F and allocated payment-provider cost V, record creator entitlement as `S - C - F - V`, with each component posted to its own account. Provider cost is a creator-borne pass-through, not platform revenue.

At payout, debit creator payable for the eligible accumulated entitlement and credit payout clearing/cash for the transfer net of any separately itemized payout-transfer provider charge. There is no additional 5% deduction at payout.

POD production cost and any approved production margin must be posted against the specific order item/job. Refunds and chargebacks create new reversal/adjustment transactions; they never edit or delete the original entries.

Every posted ledger transaction must balance by currency. Each financial posting must be idempotent and linked to its originating order, payout, refund or provider event.

## 8. Required schema responsibilities

- `kp_platform_fee_policies`: versioned creator-sales fee rate (initial proposal: 500 basis points, subject to review and change), post-POD-cost base definition, rounding rule, effective period, authorized platform-admin approver and audit record.
- `kp_platform_fee_entries`: one fee record per paid creator order item, linked to the order item and balanced ledger transaction; records paid sale, approved POD cost, fee base, policy version and fee.
- `kp_provider_charge_allocations`: actual payment-processing provider charges allocated pro rata to creator order items, separately ledgered and reconciled.
- `kp_production_jobs`: exactly one order item and creator per job.
- `kp_production_quotes`: immutable quote versions and creator approval of the exact version.
- `kp_creator_earning_entries`: creator entitlement after applicable approved item-level POD cost, after the applicable sales service fee.
- `kp_ledger_entries`: balanced entries for creator payable, platform fee revenue, production payable, and payout settlement.
- Refund and chargeback records: append-only reversals and adjustments.
- Payout items: snapshot eligible payout amount, payout-transfer provider charge and net transfer; sales-fee policy snapshots remain on order-item fee entries.

The platform-admin interface must provide an adjustable creator sales service-fee setting; 5% is only an initial proposal for review, never a fixed or hard-coded rate. Authorized platform administrators must be able to propose and adjust the rate through protected platform-admin controls. The admin screen and its protected write workflow are a tracked implementation gap until delivered and tested. A change requires the configured review/approval process, records actor, reason, prior and new rate, and effective timestamp, and creates a new immutable policy version. The server reads the applicable effective policy and snapshots its version and rate to each order-item platform-fee entry; later changes never rewrite historical entries or retroactively reprice paid orders.

## 9. Revenue projections

At the illustrative proposed 5% post-POD creator sales service charge, before expenses and taxes (actual rate remains admin-configurable after review):

| Eligible creator sales after approved POD costs per month | Gross platform sales-fee revenue |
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
1. Fee policy effective dates, sales-base definition and rounding.
2. Provider-charge allocation/reconciliation and creator-borne treatment.
3. POD quote/margin and cost allocation rules.
4. Refund, dispute and chargeback allocation.
5. Accounting chart of accounts and settlement treatment.
6. RLS, privileged function boundaries, idempotency and reconciliation tests.
7. Payout maker/checker and destination-verification controls.

No hosted Supabase changes, no production deployment and no Timau Union FC changes are authorized by this document.
