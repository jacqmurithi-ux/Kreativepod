# KREATIVE POD recovery and rollback runbook

## Status and safety boundary

This is a **pre-release runbook template**, not evidence that a backup, restore, rollback, or production deployment has been rehearsed.

- Current release state: **NO-GO**.
- The feature branch and local Supabase CI are the only approved change/test surfaces for this work.
- Do not deploy, change DNS, apply migrations to hosted Supabase, enable checkout, or activate payments/payouts under this runbook.
- Never access or alter Timau Union FC systems, data, credentials, domains, or hosting.
- No Vercel resources or procedures are in scope.

## Recovery objectives to approve before release

The owner and operations lead must set measurable RPO (maximum tolerable data loss) and RTO (maximum tolerable recovery time) before launch. No values are assumed here.

## Required pre-release evidence

Record the following in a release evidence bundle before any future production approval:

1. A dated backup/PITR configuration record for the exact KREATIVE POD project.
2. A successful restore into a separate, isolated recovery project using the documented Supabase-supported procedure.
3. A reconciliation report covering Auth users, creator memberships/profiles, products, variants, inventory, media metadata and Storage objects.
4. A migration inventory showing the deployed migration versions and the target code commit.
5. A frontend build artifact identifier and a tested previous release artifact.
6. A named operator, approver, incident contact, and the approved RPO/RTO.
7. A record that the recovery environment is isolated and cannot send customer email, payment requests, webhooks, or other external side effects.

Never perform the first restore rehearsal by overwriting the active project.

## Application rollback procedure (future release only)

1. Declare the incident and stop further releases or migration activity.
2. If a release is serving traffic, use the hosting provider's documented rollback to restore the last known-good static frontend artifact. Hosting provider and exact procedure must be selected and rehearsed before launch; Vercel is excluded.
3. Keep the database unchanged unless a separately approved database recovery decision is made. Rolling back frontend assets does not reverse schema migrations.
4. Verify the previous frontend can operate safely against the current schema. If compatibility is not proven, keep the service unavailable rather than expose a broken or unsafe application.
5. Verify sign-in, public catalogue reads, creator access boundaries, admin authorization, private media access, and member notification isolation.
6. Record timestamps, artifact IDs, commit SHAs, operator actions, observed impact, and approval.

No DNS or domain cutover is authorized by this document.

## Database recovery procedure (future release only)

1. Stop writes and disable affected application entry points using a pre-approved operational mechanism.
2. Identify the last known-good backup/PITR point and confirm it falls within the approved RPO.
3. Restore into a new isolated recovery project first. Do not overwrite the source project during the rehearsal.
4. Apply only the migration/recovery procedure approved for the exact source and target versions. Do not assume migrations have safe reverse scripts; current migrations are forward-only.
5. Run the full migration reset/test suite where appropriate, then run reconciliation and security checks against the restored copy.
6. Validate row counts and referential integrity for Auth/profile relationships, creator ownership, catalogue/variants/inventory, notification ownership and Storage object metadata/files.
7. Obtain explicit owner approval before any future traffic redirection or restoration that affects a live project.
8. Preserve the original source and its backup evidence until recovery is accepted.

## Migration failure handling

- Do not manually delete migration history or edit hosted schema to make a migration appear successful.
- Do not replay a partially applied migration blindly.
- Capture the exact migration version, error, database logs and schema state in the incident record.
- Reproduce the issue on a disposable local database, prepare a corrective forward migration, and verify a clean reset before requesting any hosted action.
- Any production migration or repair requires separate explicit approval.

## Recovery rehearsal record

No rehearsal is recorded yet.

| Evidence | Status |
|---|---|
| Backup/PITR settings inspected | Not verified |
| Isolated restore completed | Not run |
| Auth/data reconciliation | Not run |
| Storage object reconciliation | Not run |
| Frontend rollback rehearsed | Not run |
| RPO/RTO approved | Not set |
| Production recovery approval | Not granted |
