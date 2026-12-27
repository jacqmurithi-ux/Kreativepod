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

The mainline contains the merged PR #1–#27 implementation. This includes identity and creator foundations, the shared catalogue, creator application review and membership controls, creator product management, restricted platform administration, member profiles/bookmarks/notifications, creator directory/profile pages, and the storefront cart.

Commerce foundation work is also present: migrations and database tests cover cart/order records, order-item snapshots, stock reservations, payment-evidence records, webhook-event custody, fulfilment/refund records, digital entitlements, financial-ledger foundations, production handoffs, payout records, provider-charge allocation, and transactional pickup reservation/expiry. Signed-in cart commands and pickup reservation concurrency/expiry have runtime coverage. These are implementation foundations—not evidence that every end-to-end commerce workflow is complete.

**Checkout and live commerce remain inactive.** The current cart UI explicitly disables checkout. Payment-attempt and webhook tables are dormant evidence structures; the repository currently has no payment-provider Edge Function or complete payment/webhook-to-order workflow. Financial and payout schema foundations do not establish that creator earnings are being posted or payouts executed. See the [implementation gap assessment](docs/operations/implementation-gap-assessment.md) and [release-readiness assessment](docs/operations/release-readiness.md).

The latest verified main commit is `4869950fad8280698c87815db3215f3f61cf6204` (PR #27). Mainline CI run [52060492400](https://github.com/jacqmurithi-ux/Kreativepod/actions/runs/52060492400) completed successfully, and GitHub Pages deployment [52060492606](https://github.com/jacqmurithi-ux/Kreativepod/actions/runs/52060492606) completed successfully at https://jacqmurithi-ux.github.io/Kreativepod/. The deployment publishes the static frontend only; it does not apply hosted migrations or deploy Edge Functions.

Hosted Supabase Auth/SMTP, Storage configuration, backup/PITR, network restrictions, secrets, production monitoring and hosted restore remain separately unverified. No Timau Union FC resources are in scope. No live payment capture, refund, production fulfilment, earning posting or payout transfer is enabled by this repository update.

## Release and recovery documentation

- [Implementation gap assessment](docs/operations/implementation-gap-assessment.md)

- [Architecture decisions](docs/architecture/decisions.md)
- [Creator revenue model](docs/architecture/creator-revenue-model.md)
- [Consolidated 43-table commerce schema baseline and invariant matrix](docs/architecture/commerce-schema-baseline-44-tables.md)
- [Implementation and release gates](docs/architecture/release-gates.md)
- [Release-readiness assessment](docs/operations/release-readiness.md)
- [Recovery and rollback runbook](docs/operations/recovery-runbook.md)
