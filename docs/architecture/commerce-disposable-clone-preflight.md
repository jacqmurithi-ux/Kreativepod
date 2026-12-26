# KREATIVE POD PR #18 — disposable-clone compatibility preflight

This gate is deliberately separate from the clean-reset CI. It inspects the existing starter schema and its data on a **disposable clone**, not the hosted project.

## Safety contract
- The workflow is manual-only and requires the exact confirmation string `I_CONFIRM_DISPOSABLE_CLONE`.
- The GitHub Actions environment `commerce-preflight-clone` must be configured with required reviewers and a clone-only secret named `KP_PREFLIGHT_DATABASE_URL`.
- Never place either KREATIVE POD hosted production or Timau Union FC production credentials in that environment.
- The workflow rejects connection URLs containing either known production project reference.
- The SQL runs in a PostgreSQL read-only transaction. It does not create objects, alter schema, grant/revoke privileges, or modify rows.
- Provision and refresh the disposable clone outside this workflow. No automatic production clone or hosted database access is performed.

## Checks
- Required starter relations and columns exist.
- Data types are compatible for the commerce composite foreign keys.
- Candidate composite-key duplicates and nulls are absent.
- `creator_memberships.user_id` has a valid, non-partial unique key.
- Existing `product_variants.product_id` references resolve to `products.id`.
- Existing RLS flags, policies, grants, constraints, indexes, and extensions are emitted into the Actions log for human review.

## Scope and limitations
This is the existing-starter-schema preflight for the nine PR #18 migrations. It does not apply migrations or prove every future workflow invariant. The migration reset and pgTAP suite remain separate checks. A human reviewer must inspect the emitted RLS/policy/privilege/dependency report before treating the gate as accepted. If the clone differs from the target project's current schema/data snapshot, refresh the clone and rerun.

## Run
1. Create a disposable PostgreSQL clone from the KREATIVE POD project using the approved backup/recovery procedure.
2. Configure GitHub environment `commerce-preflight-clone` with required reviewers and `KP_PREFLIGHT_DATABASE_URL` pointing only to that clone.
3. Run **KREATIVE POD disposable-clone compatibility preflight** from Actions, provide `I_CONFIRM_DISPOSABLE_CLONE`, and approve the environment deployment.
4. Inspect the full report and retain the run URL with PR #18 review evidence.
