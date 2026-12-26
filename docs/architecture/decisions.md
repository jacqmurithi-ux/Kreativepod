# Architecture decisions

## ADR-001: One shared marketplace

**Decision:** KREATIVE POD has exactly one customer-facing storefront and marketplace. Product discovery, search, categories, cart, checkout, customer accounts, and order history are shared platform experiences.

Creator profile pages are views inside the marketplace and may filter the shared catalogue by creator. They are not independent storefront applications, domains, websites, carts, or checkout systems.

**Reason:** Customers get one consistent shopping journey; platform operations, search, catalogue governance, and commerce remain centralized.

## ADR-002: Portable frontend

**Decision:** Use React, TypeScript, and Vite. Deployable as static assets to a hosting provider selected later. Vercel is not part of the plan.

## ADR-003: Supabase backend

**Decision:** Use the designated KREATIVE POD Supabase project for Auth, PostgreSQL, Storage, and protected Edge Functions. Schema changes are versioned migrations in Git and tested on disposable local environments before any hosted application.

## ADR-004: Security boundaries

**Decision:** Authorization is based on database-controlled role and membership records, not user-editable Auth metadata. Enable RLS on exposed tables, keep privileged credentials server-side, and audit privileged financial and moderation actions.

## ADR-005: Financial safety

**Decision:** Start with sandbox-only payment integration. Maintain an append-only financial ledger. Live payment capture, refunds, and payouts remain disabled until the complete test and operational gates pass and explicit approval is received.

## ADR-006: Creator sales service charge and provider costs (proposed; not activated)

**Decision:** Commission remains disabled. KREATIVE POD charges a **5% platform service fee on each creator's paid order-item sale after the applicable approved POD production cost is deducted**. The fee base is the discounted paid merchandise amount less that order item's approved POD cost; non-POD and digital items have zero POD cost. The fee is assessed once per paid order item, not at payout. Example: KSh 2,000 paid sale less KSh 800 approved POD cost gives a KSh 1,200 fee base and a KSh 60 platform fee. No second commission or payout-time percentage is charged.

Creators bear payment-processing provider charges and payout-transfer provider charges. Actual payment-processing charges are allocated across creator order items in proportion to each item's customer-paid merchandise amount after discounts, using deterministic largest-remainder rounding. Both payment-processing and payout-transfer charges are itemized and ledgered separately from the platform service fee and POD cost; they are not platform revenue or hidden markups.

Creator earning attribution begins after verified payment. A pending creator credit is created; the amount is finalized when the relevant approved POD cost and actual provider-charge allocation are known. The creator's account reflects the resulting entitlement through controlled ledger postings. If a POD cost exceeds the paid sale, the item is held for finance/loss review rather than creating a negative creator balance.

POD production costs are based on immutable, versioned quotes approved by the creator. A job belongs to one order item and one creator; its approved cost is deducted only from that item's proceeds. Any KREATIVE POD production coordination margin must be separately disclosed and approved, and is not assumed until its pricing policy is approved. Delivery is arranged and paid outside the platform, with no platform delivery margin initially.

Optional creator subscriptions and clearly labelled featured promotion are future revenue streams and are not included in initial billing implementation. Refunds and chargebacks create append-only reversals or adjustments; original ledger entries are never rewritten.

**Implementation boundary:** This ADR defines proposed policy only. Checkout, payment processing, production, fulfilment, creator earning posting, payout execution, subscription billing and paid promotion remain disabled. The full policy and release gates are documented in [creator revenue model](creator-revenue-model.md). No hosted database changes or production deployment are authorized.
