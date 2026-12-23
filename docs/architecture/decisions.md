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
