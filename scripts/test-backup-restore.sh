#!/usr/bin/env bash
set -euo pipefail

# This rehearsal runs only inside the disposable Supabase database container
# created by CI. It never reads credentials for, or connects to, hosted Supabase.
DB_CONTAINER="${DB_CONTAINER:-supabase_db_Kreativepod}"
SOURCE_DB="postgres"
TARGET_DB="kp_recovery_restore_target"
DUMP_FILE="/tmp/kp-recovery-rehearsal.dump"

if ! docker container inspect "$DB_CONTAINER" >/dev/null 2>&1; then
  echo "ERROR: expected disposable local database container not found: $DB_CONTAINER" >&2
  exit 1
fi

pg() {
  docker exec -i "$DB_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U postgres "$@"
}

echo "Preparing deterministic recovery fixture in disposable source database."
pg -d "$SOURCE_DB" <<'SQL'
DROP SCHEMA IF EXISTS kp_recovery_rehearsal CASCADE;
CREATE SCHEMA kp_recovery_rehearsal;
CREATE TABLE kp_recovery_rehearsal.fixture (
  fixture_key text PRIMARY KEY,
  payload jsonb NOT NULL,
  created_at timestamptz NOT NULL
);
INSERT INTO kp_recovery_rehearsal.fixture (fixture_key, payload, created_at) VALUES
  ('catalogue', '{"products":3,"variants":5}'::jsonb, '2026-12-23T12:00:00Z'),
  ('member', '{"saved_products":2,"notifications":1}'::jsonb, '2026-12-23T12:01:00Z'),
  ('storage', '{"bucket":"kp-product-media","private":true}'::jsonb, '2026-12-23T12:02:00Z');
SQL

fingerprint() {
  local db="$1"
  pg -d "$db" -Atqc "
    SELECT concat_ws('|',
      (SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public' AND table_type = 'BASE TABLE'),
      (SELECT count(*) FROM supabase_migrations.schema_migrations),
      (SELECT count(*) FROM auth.users),
      (SELECT count(*) FROM storage.objects),
      (SELECT count(*) FROM pg_extension),
      (SELECT count(*) FROM kp_recovery_rehearsal.fixture),
      (SELECT md5(string_agg(fixture_key || ':' || payload::text || ':' ||
        to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS.US'),
        E'\\n' ORDER BY fixture_key)) FROM kp_recovery_rehearsal.fixture)
    );"
}

SOURCE_FINGERPRINT="$(fingerprint "$SOURCE_DB")"
echo "Source reconciliation fingerprint: $SOURCE_FINGERPRINT"

echo "Creating PostgreSQL custom-format logical backup."
docker exec "$DB_CONTAINER" pg_dump -U postgres -d "$SOURCE_DB" \
  --format=custom --no-owner --no-acl --file="$DUMP_FILE"
docker exec "$DB_CONTAINER" test -s "$DUMP_FILE"
DUMP_SHA256="$(docker exec "$DB_CONTAINER" sha256sum "$DUMP_FILE" | awk '{print $1}')"
echo "Backup SHA-256: $DUMP_SHA256"
echo "Backup size: $(docker exec "$DB_CONTAINER" stat -c '%s' "$DUMP_FILE") bytes"

echo "Creating a fresh, separate target database from template0."
docker exec "$DB_CONTAINER" dropdb -U postgres --if-exists "$TARGET_DB"
docker exec "$DB_CONTAINER" createdb -U postgres --template=template0 "$TARGET_DB"

echo "Selecting a cluster superuser for system-object restoration."
RESTORE_ROLE="$(docker exec "$DB_CONTAINER" psql -X -Atqc \
  "SELECT rolname FROM pg_roles WHERE rolsuper ORDER BY (rolname = 'supabase_admin') DESC, rolname LIMIT 1" \
  -U postgres -d "$SOURCE_DB")"
if [[ -z "$RESTORE_ROLE" ]]; then
  echo "ERROR: no PostgreSQL superuser role is available in the disposable local cluster." >&2
  exit 1
fi
echo "Restore role: $RESTORE_ROLE"
CAN_SET_RESTORE_ROLE="$(docker exec "$DB_CONTAINER" psql -X -Atqc \
  "SELECT pg_has_role('postgres', '$RESTORE_ROLE', 'MEMBER')" \
  -U postgres -d "$SOURCE_DB")"
if [[ "$CAN_SET_RESTORE_ROLE" != "t" ]]; then
  echo "ERROR: postgres cannot SET ROLE to the selected cluster superuser; refusing to alter role credentials." >&2
  exit 1
fi

echo "Restoring the logical backup using the postgres connection with a superuser SET ROLE."
docker exec "$DB_CONTAINER" pg_restore -U postgres --role="$RESTORE_ROLE" --exit-on-error \
  --no-owner --no-acl --dbname="$TARGET_DB" "$DUMP_FILE"

TARGET_FINGERPRINT="$(fingerprint "$TARGET_DB")"
echo "Target reconciliation fingerprint: $TARGET_FINGERPRINT"

if [[ "$SOURCE_FINGERPRINT" != "$TARGET_FINGERPRINT" ]]; then
  echo "ERROR: restored database does not reconcile with source." >&2
  exit 1
fi

echo "PASS: PostgreSQL logical backup restored into a fresh independent database."
echo "PASS: public table inventory, migration history, Auth count, Storage object count,"
echo "      extension inventory and deterministic fixture rows/checksum reconcile."
echo "NOTE: this local rehearsal excludes owner/ACL restoration (--no-owner --no-acl)"
echo "      and does not validate Supabase-managed PITR, hosted backups, external Storage"
echo "      object bytes, secrets, Auth provider settings or a separate Supabase project."
