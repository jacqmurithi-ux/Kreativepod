#!/usr/bin/env bash
set -Eeuo pipefail
: "${SUPABASE_READONLY_DB_URL:?Missing SUPABASE_READONLY_DB_URL (read-only Timau production connection)}"
ARTIFACT_DIR="${ARTIFACT_DIR:-compatibility-artifacts}"
mkdir -p "$ARTIFACT_DIR"
PG_IMAGE="${PG_IMAGE:-postgres:17.11}"
CONTAINER="kp-pr49-pg1711-$GITHUB_RUN_ID"
cleanup(){ docker rm -f "$CONTAINER" >/dev/null 2>&1 || true; }
trap cleanup EXIT
case "$SUPABASE_READONLY_DB_URL" in *owvvimydkjsjlrmnzvdi*) ;; *) echo "::error::Read-only source URL is not the authoritative Timau production project."; exit 1;; esac
export PGPASSWORD=''
docker run --rm --network host -e SOURCE_URL="$SUPABASE_READONLY_DB_URL" -v "$PWD/$ARTIFACT_DIR:/artifacts" "$PG_IMAGE" bash -ceu '
  psql "$SOURCE_URL" -X --no-psqlrc -v ON_ERROR_STOP=1 -Atc "select current_setting('''server_version''')" > /artifacts/source-postgres-version.txt
  grep -q "^17\\.11" /artifacts/source-postgres-version.txt || { echo "Source must be PostgreSQL 17.11"; exit 1; }
  pg_dump "$SOURCE_URL" --schema-only --no-owner --quote-all-identifiers \
    --schema=public --schema=private --schema=storage --schema=auth --schema=extensions \
    --schema=graphql_public --schema=supabase_migrations > /artifacts/hosted-schema.sql
  test -s /artifacts/hosted-schema.sql
  sha256sum /artifacts/hosted-schema.sql > /artifacts/hosted-schema.sha256
'
docker run -d --name "$CONTAINER" -e POSTGRES_PASSWORD=disposable_ci_only -e POSTGRES_DB=kp_rehearsal postgres:17.11 >/dev/null
for i in $(seq 1 60); do
  if docker exec "$CONTAINER" pg_isready -U postgres -d kp_rehearsal >/dev/null 2>&1; then break; fi
  sleep 2
done
docker exec "$CONTAINER" pg_isready -U postgres -d kp_rehearsal
docker cp "$ARTIFACT_DIR/hosted-schema.sql" "$CONTAINER:/tmp/hosted-schema.sql"
docker exec "$CONTAINER" psql -U postgres -d kp_rehearsal -X -v ON_ERROR_STOP=1 -c "select version(),current_database()"
docker exec "$CONTAINER" psql -U postgres -d kp_rehearsal -X -v ON_ERROR_STOP=1 -f /tmp/hosted-schema.sql 2>&1 | tee "$ARTIFACT_DIR/fixture-restore.log"
docker cp scripts/catalogue-inventory.sql "$CONTAINER:/tmp/catalogue-inventory.sql"
docker exec "$CONTAINER" psql -U postgres -d kp_rehearsal -X -v ON_ERROR_STOP=1 -f /tmp/catalogue-inventory.sql -o /tmp/before.json
docker cp "$CONTAINER:/tmp/before.json" "$ARTIFACT_DIR/catalogue-before.json"
sha256sum "$ARTIFACT_DIR/catalogue-before.json" > "$ARTIFACT_DIR/catalogue-before.sha256"
: > "$ARTIFACT_DIR/migration-replay.log"
while IFS= read -r migration; do
  echo "APPLY $migration" | tee -a "$ARTIFACT_DIR/migration-replay.log"
  docker cp "$migration" "$CONTAINER:/tmp/current-migration.sql"
  if ! docker exec "$CONTAINER" psql -U postgres -d kp_rehearsal -X --no-psqlrc -v ON_ERROR_STOP=1 -f /tmp/current-migration.sql >> "$ARTIFACT_DIR/migration-replay.log" 2>&1; then
    echo "FAILED $migration" | tee -a "$ARTIFACT_DIR/migration-replay.log"
    exit 1
  fi
done < <(find supabase/migrations -maxdepth 1 -type f -name '*.sql' -print | sort)
docker exec "$CONTAINER" psql -U postgres -d kp_rehearsal -X -v ON_ERROR_STOP=1 -f /tmp/catalogue-inventory.sql -o /tmp/after.json
docker cp "$CONTAINER:/tmp/after.json" "$ARTIFACT_DIR/catalogue-after.json"
sha256sum "$ARTIFACT_DIR/catalogue-after.json" > "$ARTIFACT_DIR/catalogue-after.sha256"
docker exec "$CONTAINER" pg_dump -U postgres -d kp_rehearsal --schema-only --no-owner --quote-all-identifiers > "$ARTIFACT_DIR/post-migration-schema.sql"
sha256sum "$ARTIFACT_DIR/post-migration-schema.sql" > "$ARTIFACT_DIR/post-migration-schema.sha256"
printf '{"result":"passed","source_version":"%s","target":"postgres:17.11","migrations_replayed":true}\n' "$(cat "$ARTIFACT_DIR/source-postgres-version.txt")" > "$ARTIFACT_DIR/rehearsal-result.json"
