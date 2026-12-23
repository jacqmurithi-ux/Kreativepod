# KREATIVE POD release-readiness assessment

**Assessment date:** 2026-12-23 (updated after lockfile and CI verification)  
**Branch:** `feat/creator-product-management`  
**PR:** #1 — draft, open, unmerged  
**Release decision:** **NO-GO — implementation CI is green; operational readiness is not established.**

## Verified on the feature branch

- Latest verified recovery-rehearsal commit: `973714012aca954b2bf96401261f04aeec011163` (push run #51427757585 and PR run #51427775349; both inspected, all jobs successful).
- Frontend tests and production asset build passed.
- Clean local Supabase database reset and all seven migrations passed.
- pgTAP database suite passed (104 assertions).
- Local Storage HTTP integration passed.
- Signed-in member HTTP integration passed.
- The isolated PostgreSQL logical backup/restore rehearsal passed in both latest workflows: a custom-format backup was restored into a fresh `template0` database, and public table, migration, Auth, Storage metadata and extension counts plus deterministic fixture checksum matched. Backup sizes were approximately 304 KB; exact SHA-256 values are retained in the CI logs. This is not hosted PITR, separate-project recovery, owner/ACL recovery, Auth identity reconciliation, or external Storage object-byte validation.
- Supabase CLI is pinned to 2.67.1 in CI; Node is configured as 22. Current pinned actions emit GitHub's Node 20 deprecation warning while being forced to run under Node 24; this is a non-blocking maintenance item to upgrade to action releases declaring Node 24 support after reviewing compatibility.
- `package-lock.json` is committed (npm lockfile v3); both frontend and database jobs use `npm ci --no-audit --no-fund`. Clean-install verification passed in the latest runs.
- GitHub Actions references use full commit SHAs. Both latest push and PR workflows completed successfully, including the new recovery test. The pinned actions still emit non-blocking Node.js 20 deprecation warnings.
- Browser Supabase client reads only `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY`; service-role credentials are not referenced by browser code.
- `.env.example` contains only the public URL and blank anon key. `.env` and `.env.*` are ignored except `.env.example`.
- No deployment workflow is present in the repository tree reviewed.
- The CI workflow performs local tests/builds only; it does not deploy or write to hosted Supabase.

## Configuration review

| Item | Finding | Release status |
|---|---|---|
| Supabase project reference | Example points to the designated isolated KREATIVE POD project `jkrpqmijurfhmdeyjcmm` | Documented; hosted settings not inspected |
| Database major version | Isolated hosted KREATIVE POD project reports PostgreSQL `17.12.0.012` (major 17); local CI migrations/tests passed | Read-only project metadata inspected; no writes |
| Browser credentials | Only URL and anon/publishable key are used in browser client | Code reviewed |
| Service-role key | Used only by local integration scripts via CI environment variables | Confirm repository/environment secret handling before any release |
| Auth URLs/providers/SMTP | Local config uses localhost redirects; connector does not expose hosted Auth redirect/provider/SMTP configuration | Outstanding; manual owner read-only review required |
| Storage | Private product-media bucket and ownership tests exist | Local HTTP tested; hosted bucket/config not exposed by available read-only connector |
| Dependency reproducibility | Committed npm lockfile v3; both CI jobs use `npm ci` | **Passed on `8538d38`; rerun after action pin change pending** |
| CI supply chain | `checkout`, `setup-node` and `supabase/setup-cli` now use full commit SHAs with release-tag comments | **Passed on `322487c`; push #51423224599 and PR #51423240041** |
| Deployment/hosting | No deployment workflow or approved hosting target was found in reviewed repository files | Outstanding |
| Branch protection/review rules | Repository rulesets API returned an empty list; the branch-protection API returned HTTP 403 (integration access denied) | **Unverified** — repository owner must inspect Settings → Branches / Rules and confirm protections for `main` and the feature branch, including required PR reviews and status checks |
| Initial platform-admin bootstrap | Proposed owner-only bootstrap and break-glass procedure is documented in `docs/operations/recovery-runbook.md`; it has not been owner-reviewed or executed | **Outstanding** — owner review required before hosted use |

## Read-only isolated-project health review\n\nThe designated isolated KREATIVE POD Supabase project (`jkrpqmijurfhmdeyjcmm`) was inspected read-only. It reports `ACTIVE_HEALTHY`, PostgreSQL `17.12.0.012` (major 17), and region `eu-west-1`. Supabase project issue checks reported security, performance and health checks complete with an empty issue list. This is a point-in-time advisory result, not a penetration test or hosted Auth/Storage/backup configuration audit. No hosted writes were made.\n\nThe available Supabase connector does not expose the hosted Auth redirect/provider/SMTP settings, Storage bucket policy/configuration, backup/PITR configuration, or network restrictions in a read-only form. Those items remain unverified and must be checked by the project owner in the dashboard without changing them.\n\n## Product and operational scope limitations

The current implementation is not a complete commerce launch:

- Creator product editing, variants, stock entry and private media management exist.
- Restricted creator approval/suspension and platform-admin member/statistics views exist.
- Member profile editing, saved-product bookmarks and in-app notifications exist.
- The member saved list is not a cart, order or purchase commitment.
- Checkout, order lifecycle, fulfilment, refunds, commissions, earnings ledger and payouts are not enabled or validated as production workflows.
- No external email, push or webhook notification delivery is configured.
- No production monitoring, alerting, incident on-call process or support escalation is evidenced.
- Accessibility, browser-based end-to-end coverage, performance/load testing, penetration testing and hosted backup restoration remain outstanding.

## Mandatory release gates

1. ~~Commit a package lockfile and switch CI to `npm ci`; rerun the complete workflow.~~ Passed on commit `8538d38` (push #118 and PR #119); rerun after the workflow action-pin change is still required.
2. Pin third-party GitHub Actions to reviewed immutable commit SHAs and establish repository branch protection/review requirements. Action SHA pinning is committed and CI-verified on `322487c`. Repository rulesets/required reviews remain unverified and need owner confirmation.
3. Inspect hosted KREATIVE POD Auth, redirect URLs, email/SMTP, Storage, API exposure, database version, backup/PITR and secret configuration without changing them. Record evidence; no hosted writes.
4. Run Supabase database security advisors against the intended schema in an approved disposable environment and review every finding.
5. ~~Complete a local PostgreSQL logical-backup/restore rehearsal in CI and record reconciliation evidence.~~ Passed on `9737140` (push #51427757585 and PR #51427775349). A second-stage, two-stack local Supabase recovery harness is now added in `scripts/test-supabase-recovery.sh` and `scripts/test-supabase-recovery.mjs`; it is **pending CI execution and log inspection**. It tests Auth identity/password login, creator/member/catalogue relationships, ownership/ACL-inclusive database restore, Storage metadata and actual object-byte copy into a separate local Supabase stack. Still required after this local gate: hosted backup/PITR settings review and, if the owner approves and provides a safe disposable hosted recovery project and backup artifact, a hosted-provider restore rehearsal. No hosted backup or project is accessed by the current harness.
6. Select a non-Vercel static hosting plan and document a reversible artifact rollback; do not configure or deploy it yet.
7. Obtain owner review of the documented controlled initial platform-admin bootstrap and break-glass recovery process; no self-service elevation is allowed. Owner approval is still required before any hosted execution.
8. Complete browser-based signed-in member, creator and platform-admin journeys, accessibility and operational monitoring plans.
9. Define and approve RPO/RTO, incident contacts, support ownership and recovery decision authority.
10. Reassess the intended launch scope. Commerce features require their own complete implementation and security gates before any payment or payout activation.
11. Obtain separate explicit owner approval for production migrations, deployment, domain/DNS changes, checkout, payments or payouts.

## Explicit exclusions

No Timau Union FC website, shop, Supabase resources, orders, customers, payments or donations are in scope. No Vercel use. No hosted Supabase mutation, deployment, DNS change, checkout activation or payment/payout activation is authorized by this assessment.
