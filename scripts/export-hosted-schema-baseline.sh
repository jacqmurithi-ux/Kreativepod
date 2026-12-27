#!/usr/bin/env bash
set -euo pipefail

: "${SUPABASE_READONLY_DB_URL:?Set repository secret SUPABASE_READONLY_DB_URL to a read-only PostgreSQL connection string for project owvvimydkjsjlrmnzvdi}"
: "${EXPECTED_PROJECT_REF:=owvvimydkjsjlrmnzvdi}"
: "${ARTIFACT_DIR:=hosted-baseline-artifacts}"
mkdir -p "$ARTIFACT_DIR"

command -v pg_dump >/dev/null
command -v psql >/dev/null

# Refuse an obviously wrong Supabase host or pooler username before connecting.
# Direct host: db.<project-ref>.supabase.co
# Pooler username: postgres.<project-ref>
AUTHORITY="${SUPABASE_READONLY_DB_URL#*://}"
AUTHORITY="${AUTHORITY%%/*}"
USERINFO="${AUTHORITY%@*}"
HOSTPORT="${AUTHORITY##*@}"
HOST="${HOSTPORT%%:*}"
DBUSER="${USERINFO%%:*}"
if [[ "$HOST" != "db.$EXPECTED_PROJECT_REF.supabase.co" \
   && "$HOST" != *"$EXPECTED_PROJECT_REF"* \
   && "$DBUSER" != "postgres.$EXPECTED_PROJECT_REF" ]]; then
  echo "Connection target does not identify expected project $EXPECTED_PROJECT_REF" >&2
  exit 19
fi

# Verify the target before exporting. Never print the connection string.
IDENTITY="$(psql "$SUPABASE_READONLY_DB_URL" -X -v ON_ERROR_STOP=1 -At -F '|' -c "select current_setting('server_version'), current_database(), current_setting('server_version_num')")"
printf '%s\n' "$IDENTITY" > "$ARTIFACT_DIR/source-identity.txt"
SERVER_VERSION="${IDENTITY%%|*}"
if [[ "$SERVER_VERSION" != 17.11* ]]; then
  echo "Expected hosted PostgreSQL 17.11; received $SERVER_VERSION" >&2
  exit 20
fi

# Export actual hosted DDL only. Include all application schemas, not a hand-built
# payment fixture. Keep ACLs out of the DDL restore; they are separately inventoried
# as structured metadata and must be reconciled explicitly before acceptance.
pg_dump "$SUPABASE_READONLY_DB_URL" \
  --schema-only \
  --no-owner \
  --no-privileges \
  --quote-all-identifiers \
  --format=plain \
  --file="$ARTIFACT_DIR/hosted-schema.sql"

# Independent catalog inventory, for a machine-readable comparison and audit.
psql "$SUPABASE_READONLY_DB_URL" -X -v ON_ERROR_STOP=1 -At \
  -f scripts/export-intended-hosted-schema-baseline.sql \
  > "$ARTIFACT_DIR/hosted-catalog.json"

# Fail closed if the dump is empty or does not contain the known target catalog.
test -s "$ARTIFACT_DIR/hosted-schema.sql"
grep -q 'kp_variant_inventory' "$ARTIFACT_DIR/hosted-schema.sql"
grep -q 'shop_checkout_rate_limits' "$ARTIFACT_DIR/hosted-schema.sql"
grep -q 'owvvimydkjsjlrmnzvdi' "$ARTIFACT_DIR/hosted-catalog.json"

sha256sum "$ARTIFACT_DIR/hosted-schema.sql" \
  "$ARTIFACT_DIR/hosted-catalog.json" \
  > "$ARTIFACT_DIR/SHA256SUMS"

echo "HOSTED_SCHEMA_EXPORT=CAPTURED"
