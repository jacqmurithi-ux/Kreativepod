# KREATIVE POD recovery and rollback runbook

## Status and safety boundary

This is a **pre-release runbook template**. A two-stack local Supabase backup/restore rehearsal has passed, but no hosted backup/PITR restore, application rollback, or production deployment has been rehearsed.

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

An automated local PostgreSQL logical-backup/restore rehearsal is implemented in `scripts/test-backup-restore.sh`. It restores a custom-format dump into a fresh `template0` database in the same disposable PostgreSQL container and compares database fingerprints. That prerequisite passed on commit `973714012aca954b2bf96401261f04aeec011163` (push #51427757585 and PR #51427775349).

The expanded two-stack local Supabase recovery rehearsal is implemented in `scripts/test-supabase-recovery.sh` and `scripts/test-supabase-recovery.mjs`. It creates disposable Auth, creator, member, catalogue, inventory, notification and private Storage fixtures; creates a full custom-format PostgreSQL backup; restores it into a second local Supabase CLI project with a separate database and ports; restores a real Storage object through the target local Storage API; and verifies Auth login, relationships, ownership, ACLs, metadata and object SHA-256. It passed on commit `339201f605b48b84cd442a8e423c66e0cba6622b` in push run #51442610792 and PR run #51442625437. Both database logs were inspected. Push database backup SHA-256: `2d9a1a44908a043ba6b89d9dcafa155e1a08aaf8b208e1d80266cfc7beb4062f`; PR database backup SHA-256: `7b334ac550307dc6f1d7952fd8754f8cd8ff158cfe47abef56259c03426e5ddd`; Storage object SHA-256 matched on both: `6af484b8a73288a07fec730818a6de8bebce88aa915b52f66a8769bfb865f434`. This is a separate **local** Supabase stack, not a hosted Supabase project or provider-managed PITR restore.

| Evidence | Status |
|---|---|
| Hosted backup/PITR settings inspected | Not verified; owner read-only dashboard review required |
| Local PostgreSQL logical backup/restore prerequisite | **Passed** — push #51427757585 and PR #51427775349; matching fingerprints on both runs |
| Full two-stack local Supabase database/Auth/Storage recovery | **Passed** — push #51442610792 and PR #51442625437; actual logs inspected; Auth/data/ACL and Storage object SHA-256 reconcile |
| Auth/data reconciliation | **Passed locally** — two Auth identities/password login and per-user creator/member/catalogue relationships reconciled in the independent target stack |
| Storage object reconciliation | **Passed locally** — private bucket and media metadata restored; actual object bytes transferred via local Storage API and SHA-256 verified |
| Frontend rollback rehearsed | Not run |
| RPO/RTO approved | Not set |
| Production recovery approval | Not granted |


### Full local Supabase recovery rehearsal — passed

The scripts `scripts/test-supabase-recovery.sh` and `scripts/test-supabase-recovery.mjs` run two independent local Supabase CLI projects in CI. The source fixture includes two Auth identities (including a password-login check), creator membership/profile, draft and published products, variant, inventory, private product-media metadata and object bytes, a member bookmark, and a private notification. The harness creates a full custom-format PostgreSQL backup with ownership and ACLs, restores the database into a separate local Supabase stack on non-overlapping ports, and transfers the Storage object through the source and target local Storage APIs. It verifies the restored records through target Auth, PostgREST and Storage APIs and compares the actual object SHA-256.

**Passed:** commit `339201f605b48b84cd442a8e423c66e0cba6622b`; push run #51442610792 and PR run #51442625437. Both runs completed successfully; both database job logs were inspected and show the full restore, target Auth/API checks, object import and final reconciliation pass. This is deliberately a disposable local rehearsal. It does not download or use a hosted backup and does not prove Supabase-hosted PITR/retention, hosted-project restoration, production secrets, email/webhook side effects or deployment.


## Initial platform-admin bootstrap (proposed; owner approval required)

The first platform administrator must be provisioned by the verified project owner through a controlled, one-time database-owner session. There is deliberately no public signup, creator-role shortcut, or client-side self-elevation path.

1. Obtain written approval naming the individual and the reason for platform-admin access. Require a second authorized reviewer to verify the identity and approval.
2. Confirm the individual already has the intended KREATIVE POD Auth account. Verify the account identity from the Supabase Auth user list; do not trust a user-supplied UUID or display name alone.
3. Require MFA on the owner/operator account used to access the Supabase dashboard. Open the SQL Editor for the isolated KREATIVE POD project only. Confirm the project reference in the dashboard before running anything.
4. In a transaction, insert exactly one row into `public.platform_admins` for the verified Auth user, setting `granted_by` to the same approved initial administrator. Use a reviewed UUID/email pair and verify the inserted row before committing. Do not grant table INSERT to application roles.
5. Record the approval, operator, reviewer, project reference, Auth user ID, timestamp and resulting row in the controlled access register. The existing creator-action audit log does not currently record platform-admin grants, so retain this bootstrap record separately.
6. Have the new administrator sign in and verify only the intended platform-admin dashboard access. Revoke the operator's temporary elevated access/session after the task.
7. For emergency recovery, require the same two-person identity and approval checks. A project owner may revoke a compromised administrator by removing that user's row from `public.platform_admins` using the owner-controlled dashboard session. Preserve the external access-register evidence. Never create a shared admin account or disclose owner credentials.

No administrator has been provisioned or changed by this runbook. This procedure is documentation only and must be reviewed by the project owner before any hosted execution.
