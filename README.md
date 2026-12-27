# KREATIVE POD

KREATIVE POD is one unified, multi-creator marketplace. Customers discover and buy from one branded marketplace with one catalogue, one cart, and one checkout.

## Non-negotiable product rule

**ONE STOREFRONT.** Creator profiles and creator workspaces are features inside KREATIVE POD; they are not separate websites, separately hosted shops, or independent checkout experiences. A creator profile may filter and present that creator's products within the shared marketplace.

## Project boundaries

- Supabase project: jkrpqmijurfhmdeyjcmm (PostgreSQL 17.12, EU West).
- GitHub repository: jacqmurithi-ux/Kreativepod.
- The Timau Union FC website, shop, database, customers, orders, payments, and donations are out of scope and must not be accessed or changed.
- No Vercel.
- No live payment processing or payouts until implementation, security, integration, and operational tests pass and the owner separately approves activation.
- No production deployment or domain cutover without explicit approval.

## Product areas

### Public marketplace
- One branded homepage, search, category navigation, featured collections, and product catalogue.
- Creator discovery and creator profile pages embedded in the same marketplace.
- Physical goods and digital products/downloads.
- One shared cart and checkout.
- Product reviews, wishlists, customer notifications, and responsive mobile-first UI.

### Creator workspace
- Creator application, review, approval, suspension, and profile management.
- Product, variant, inventory, pricing, media, and digital-file management.
- Creator order view, customer/order fulfilment tools, and sales reports.
- Earnings ledger, commission breakdown, payout eligibility, and payout history.
- Optional memberships, subscriptions, and gated digital content, introduced only after core commerce is stable.
- Traffic, product performance, and conversion analytics.

### Platform administration
- Restricted platform-admin access, separate from creator privileges.
- Creator applications, approval, suspension, and member/customer administration.
- Platform-wide sales, revenue, fees, refunds, and creator earnings matrix.
- Commission rules and payout controls with immutable audit history.
- Order exceptions, disputes, fraud flags, and refund review.
- Traffic/conversion reporting, operational notifications, and audit logs.

### Customer account
- Email/password registration and secure login; guest checkout remains available.
- Order history, order status, and digital purchase access.
- Saved creators, wishlists, reviews, memberships, and notifications.

## Initial technical direction

- Frontend: TypeScript, React, and Vite, with responsive accessible components and one application shell. This produces a portable static frontend and does not require Vercel.
- Backend: Supabase Auth, PostgreSQL, Storage, and Edge Functions where privileged server-side operations are required.
- Database changes are versioned SQL migrations in this repository and must be tested on disposable local PostgreSQL/Supabase environments before any hosted application.
- Exposed tables use Row Level Security. Privileged actions are enforced server-side; frontend code never receives a service-role key.
- Use explicit role and membership tables for authorization. Do not trust user-editable Auth metadata for role decisions.
- Payment providers are integrated behind a server-side adapter. Sandbox mode comes first; live mode and payouts remain disabled by default.

## Core domain model (planned)

- Identity and access: profiles, platform_admins, creator_applications, creator_memberships.
- Marketplace identity: creator_profiles, categories, products, product_variants, product_media.
- Inventory and commerce: inventory, carts, cart_items, orders, order_items, payment_attempts, fulfilments.
- Trust and engagement: reviews, wishlists, wishlist_items, creator_follows.
- Financial records: commission_rules, ledger_accounts, ledger_entries, payout_batches, payout_items, refunds.
- Digital and recurring products: digital_assets, download_grants, membership_plans, subscriptions.
- Operations: notifications, audit_events, webhook_events, analytics_events.

The final schema will be delivered as ordered migrations with constraints, indexes, RLS policies, grants, and tests. This list is a domain inventory, not a claim that these tables already exist.

## Application structure (planned)

```text
src/
  app/                 # router, providers, shared application shell
  components/          # accessible shared UI components
  features/
    marketplace/       # home, search, catalogue, product details, cart
    creators/          # creator discovery and in-marketplace profiles
    customer/          # account, orders, downloads, wishlist
    creator-workspace/ # applications, products, inventory, orders, earnings
    platform-admin/    # approvals, members, finance, moderation, audit
  lib/                 # Supabase client, validation, utilities
  services/            # typed API/data access
  styles/
supabase/
  migrations/          # ordered, reviewed SQL migrations
  tests/               # database and RLS tests
tests/
  e2e/                 # marketplace and role-based browser tests
docs/
  architecture/        # decisions, data model, security and release gates
```

## Delivery sequence and release gates

1. Architecture, threat model, database foundations, and migration conventions.
2. Authentication, profiles, role boundaries, and RLS tests.
3. Creator applications and approval workflow.
4. Creator workspace and shared product catalogue.
5. Public marketplace, cart, and sandbox checkout.
6. Orders, fulfilment, commissions, and immutable earnings ledger.
7. Restricted platform-admin dashboard and audited controls.
8. Notifications, analytics, memberships, and digital delivery.
9. Clean-install, integration, authorization, concurrency, and security testing.
10. Production-readiness review, rollback plan, and separate owner approval for deployment.

## Current implementation status

PRs #1–#44 are merged on the current mainline. The platform includes the shared marketplace, creator/member/admin foundations, creator catalogue and product editing, audited public-media publication, member order history, guest and signed-in pickup/delivery order creation, immutable order-item snapshots, inventory reservations/expiry, and customer payment-status projections.

**Order creation and payment are separate states.** Orders are created unpaid. PR #33 added a server-owned, disabled-by-default Paystack initialize/verify workflow; PR #34 added webhook claim/retry/recovery and customer status reconciliation; PR #43 added the dedicated `kreative-pod-paystack-webhook` endpoint; PR #44 aligned its signature verification with timestamped HMAC-SHA512 over the timestamp, dot, and exact raw request bytes, with a ±300-second freshness window and optional signing-secret rotation. The webhook accepts only tagged KREATIVE POD events and verifies provider reference, amount and KES currency before recording payment evidence.

This code and its local CI tests do **not** establish a live payment service. The webhook remains test-mode-only and disabled unless explicitly configured; no hosted Edge Function is listed in the read-only project inventory. The hosted Paystack endpoint is not registered, secret presence is unverified, and no hosted function deployment or provider transaction has been performed. Checkout/payment activation remains a separate release decision.

**Creator fulfilment and financial posting are not complete.** Existing fulfilment, refund, production-handoff, ledger and payout records are foundations, not a complete creator fulfilment workflow or a balanced verified-payment-to-ledger transaction. There is no approved evidence here of creator fulfilment queues, production acceptance/dispatch lifecycle, refund execution, verified payment posting to creator earnings, or payout execution. These are the next implementation gaps.

Latest verified main commit: `6334cc8610d159c54bfcafe7d83b8bf23a6f0996` (PR #44). Post-merge CI run [52114722321](https://github.com/jacqmurithi-ux/Kreativepod/actions/runs/52114722321) completed successfully: frontend and database jobs passed, including clean local migrations, pgTAP, Storage HTTP, media-publication Edge Function HTTP, disabled Paystack safety tests, dedicated KREATIVE POD webhook HTTP tests, signed-in member HTTP, pickup concurrency/expiry, and isolated recovery rehearsal. GitHub Pages run [52114722323](https://github.com/jacqmurithi-ux/Kreativepod/actions/runs/52114722323) completed successfully and publishes the static frontend at https://jacqmurithi-ux.github.io/Kreativepod/. This does not deploy Supabase migrations or Edge Functions.

The read-only hosted preflight confirmed the KREATIVE POD project `jkrpqmijurfhmdeyjcmm` is active and reported an empty Edge Function inventory. The available connector does not provide a read-only secrets inventory, so secret presence/configuration remains unverified. Hosted Auth/SMTP, Storage configuration, backup/PITR, network restrictions, monitoring and hosted restore also remain separately unverified. No hosted SQL, migration, secret change, Edge Function deployment, Paystack dashboard action, payment, refund, fulfilment, ledger posting or payout transfer was performed. Timau Union FC remains out of scope.

## Release and recovery documentation

- [Implementation gap assessment](docs/operations/implementation-gap-assessment.md)

- [Architecture decisions](docs/architecture/decisions.md)
- [Creator revenue model](docs/architecture/creator-revenue-model.md)
- [Consolidated 43-table commerce schema baseline and invariant matrix](docs/architecture/commerce-schema-baseline-44-tables.md)
- [Implementation and release gates](docs/architecture/release-gates.md)
- [Release-readiness assessment](docs/operations/release-readiness.md)
- [Recovery and rollback runbook](docs/operations/recovery-runbook.md)
