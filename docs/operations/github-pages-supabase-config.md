# GitHub Pages Supabase public configuration

## Purpose

The static KREATIVE POD frontend reads two Vite build-time values:

- `VITE_SUPABASE_URL`
- `VITE_SUPABASE_ANON_KEY`

The GitHub Pages deployment workflow passes the repository-level Actions variables with those exact names to the production build. This change does not set their values, contact Supabase, apply migrations, or enable any payment functionality.

## Owner setup

In the GitHub repository, open **Settings → Secrets and variables → Actions → Variables** and create:

| Name | Value |
|---|---|
| `VITE_SUPABASE_URL` | The URL of the isolated KREATIVE POD Supabase project approved for this test environment |
| `VITE_SUPABASE_ANON_KEY` | That same project's publishable/anon key |

Use only the intended isolated KREATIVE POD project. Do not use a Timau Union FC project URL or key.

These values are intentionally delivered to browser code by Vite. They are public client configuration, not credentials. Never add a `service_role`, secret API key, database password, access token, or other privileged credential to a `VITE_*` variable, repository variable, source file, or frontend build.

If either variable is absent, the frontend continues to use its disconnected/safe state: account actions remain unavailable and the catalogue cannot connect. Do not interpret a successful static build as proof of a connected backend.

## Required checks after owner setup

1. Confirm both variables refer to the same isolated project.
2. Confirm that project's reviewed migration chain has been applied through an explicitly approved process.
3. Run the PR frontend, database, and Pages build checks.
4. Only after a separately approved merge/deployment, verify the deployed frontend connects to the isolated project.
5. Complete registration, sign-in, creator application, admin approval, public catalogue, member profile, notifications, and creator-owned private Storage tests using disposable test identities and fixtures.
6. Remove test identities and fixtures after evidence capture.

## Safety boundary

This document and workflow change do not authorize hosted migration execution, Auth user creation, Storage writes, or a Pages deployment. Do not use this workflow to connect production or Timau Union FC resources. Checkout, payments, fulfilment, earnings, commissions, and payouts remain disabled. Production remains NO-GO until separately approved.
