#!/usr/bin/env bash
set -euo pipefail

# End-to-end recovery between two independent, disposable local Supabase stacks.
# No hosted project URL, key, backup, or credential is accepted or used.
SOURCE_PROJECT_ID="Kreativepod"
TARGET_PROJECT_ID="kprecoverytarget"
SOURCE_DB_CONTAINER="supabase_db_${SOURCE_PROJECT_ID}"
SOURCE_STORAGE_CONTAINER="supabase_storage_${SOURCE_PROJECT_ID}"
TARGET_DB_CONTAINER="supabase_db_${TARGET_PROJECT_ID}"
TARGET_STORAGE_CONTAINER="supabase_storage_${TARGET_PROJECT_ID}"
TARGET_WORKDIR="${RUNNER_TEMP:-/tmp}/kp-supabase-recovery-target"
MANIFEST="${RUNNER_TEMP:-/tmp}/kp-supabase-recovery-manifest.json"
DUMP_FILE="/tmp/kp-full-supabase-recovery.dump"
SOURCE_API_URL=""
SOURCE_ANON_KEY=""
SOURCE_SERVICE_ROLE_KEY=""
TARGET_STARTED=0
FIXTURE_CREATED=0

cleanup() {
  status=$?
  set +e
  if [[ "$FIXTURE_CREATED" == "1" && -n "$SOURCE_API_URL" ]]; then
    SUPABASE_URL="$SOURCE_API_URL" SUPABASE_ANON_KEY="$SOURCE_ANON_KEY" \
      SUPABASE_SERVICE_ROLE_KEY="$SOURCE_SERVICE_ROLE_KEY" \
      node scripts/test-supabase-recovery.mjs cleanup "$MANIFEST"
  fi
  docker exec "$SOURCE_DB_CONTAINER" rm -f "$DUMP_FILE" >/dev/null 2>&1
  if [[ "$TARGET_STARTED" == "1" ]]; then
    supabase stop --workdir "$TARGET_WORKDIR" --no-backup >/dev/null 2>&1
  fi
  rm -rf "$TARGET_WORKDIR" "$MANIFEST"
  exit "$status"
}
trap cleanup EXIT

for container in "$SOURCE_DB_CONTAINER" "$SOURCE_STORAGE_CONTAINER"; do
  docker container inspect "$container" >/dev/null 2>&1 || {
    echo "ERROR: expected source local Supabase container is missing: $container" >&2
    exit 1
  }
done

eval "$(supabase status -o env)"
SOURCE_API_URL="$API_URL"
SOURCE_ANON_KEY="$ANON_KEY"
SOURCE_SERVICE_ROLE_KEY="$SERVICE_ROLE_KEY"
export SUPABASE_URL="$SOURCE_API_URL"
export SUPABASE_ANON_KEY="$SOURCE_ANON_KEY"
export SUPABASE_SERVICE_ROLE_KEY="$SOURCE_SERVICE_ROLE_KEY"

echo "Creating realistic, disposable Auth/catalogue/member/notification/Storage fixtures in source Supabase."
node scripts/test-supabase-recovery.mjs create "$MANIFEST"
FIXTURE_CREATED=1
chmod 600 "$MANIFEST"

echo "Verifying source Supabase APIs and object bytes before backup."
node scripts/test-supabase-recovery.mjs verify "$MANIFEST"

echo "Creating full PostgreSQL custom-format backup (including ownership and ACLs)."
docker exec "$SOURCE_DB_CONTAINER" pg_dump -U postgres -d postgres \
  --format=custom --file="$DUMP_FILE"
docker exec "$SOURCE_DB_CONTAINER" test -s "$DUMP_FILE"
DUMP_SHA256="$(docker exec "$SOURCE_DB_CONTAINER" sha256sum "$DUMP_FILE" | awk '{print $1}')"
DUMP_SIZE="$(docker exec "$SOURCE_DB_CONTAINER" stat -c '%s' "$DUMP_FILE")"
echo "Database backup SHA-256: $DUMP_SHA256"
echo "Database backup size: $DUMP_SIZE bytes"

echo "Inspecting the source and target Storage file backend paths."
SOURCE_STORAGE_PATH="$(docker exec "$SOURCE_STORAGE_CONTAINER" printenv FILE_STORAGE_BACKEND_PATH)"
if [[ -z "$SOURCE_STORAGE_PATH" ]]; then
  echo "ERROR: source Storage container does not expose FILE_STORAGE_BACKEND_PATH." >&2
  exit 1
fi
echo "Source Storage file path: $SOURCE_STORAGE_PATH"
echo "Checking the uploaded object file in the source Storage volume."
OBJECT_FILE_NAME="$(node -e "process.stdout.write(JSON.parse(require('fs').readFileSync('$MANIFEST','utf8')).objectFileName)")"
if ! OBJECT_FILE="$(docker exec "$SOURCE_STORAGE_CONTAINER" find "$SOURCE_STORAGE_PATH" -type f -name "$OBJECT_FILE_NAME" -print -quit 2>&1)"; then
  echo "ERROR: could not enumerate source Storage object files." >&2
  docker exec "$SOURCE_STORAGE_CONTAINER" sh -lc 'ls -la "$FILE_STORAGE_BACKEND_PATH"; find "$FILE_STORAGE_BACKEND_PATH" -maxdepth 6 -type f | head -50' >&2 || true
  exit 1
fi
if [[ -z "$OBJECT_FILE" ]]; then
  echo "ERROR: uploaded recovery fixture bytes were not found in the Storage volume." >&2
  docker exec "$SOURCE_STORAGE_CONTAINER" sh -lc 'ls -la "$FILE_STORAGE_BACKEND_PATH"; find "$FILE_STORAGE_BACKEND_PATH" -maxdepth 6 -type f | head -50' >&2 || true
  exit 1
fi
OBJECT_SHA256="$(docker exec "$SOURCE_STORAGE_CONTAINER" sha256sum "$OBJECT_FILE" | awk '{print $1}')"
EXPECTED_OBJECT_SHA256="$(node -e "process.stdout.write(JSON.parse(require('fs').readFileSync('$MANIFEST','utf8')).objectSha256)")"
if [[ "$OBJECT_SHA256" != "$EXPECTED_OBJECT_SHA256" ]]; then
  echo "ERROR: source Storage file bytes do not match the uploaded fixture hash." >&2
  exit 1
fi
echo "Source Storage object SHA-256: $OBJECT_SHA256"

echo "Preparing a second, independent local Supabase project on non-overlapping ports."
mkdir -p "$TARGET_WORKDIR/supabase"
cp -a supabase/migrations "$TARGET_WORKDIR/supabase/"
cp supabase/config.toml "$TARGET_WORKDIR/supabase/config.toml"
sed -i \
  -e 's/port = 54321/port = 55321/' \
  -e 's/port = 54322/port = 55322/' \
  -e 's/shadow_port = 54320/shadow_port = 55320/' \
  "$TARGET_WORKDIR/supabase/config.toml"
{
  printf 'project_id = "%s"\n\n' "$TARGET_PROJECT_ID"
  cat "$TARGET_WORKDIR/supabase/config.toml"
  cat <<'TOML'

[inbucket]
enabled = false

[analytics]
enabled = false

[db.pooler]
enabled = false

[edge_runtime]
enabled = false
TOML
} > "$TARGET_WORKDIR/supabase/config.toml.tmp"
mv "$TARGET_WORKDIR/supabase/config.toml.tmp" "$TARGET_WORKDIR/supabase/config.toml"

TARGET_STARTED=1
supabase start --workdir "$TARGET_WORKDIR"

for container in "$TARGET_DB_CONTAINER" "$TARGET_STORAGE_CONTAINER"; do
  docker container inspect "$container" >/dev/null 2>&1 || {
    echo "ERROR: independent recovery stack did not create expected container: $container" >&2
    exit 1
  }
done

echo "Stopping target API/storage services while preserving its independent database container."
mapfile -t TARGET_NON_DB_CONTAINERS < <(
  docker ps -a --format '{{.Names}}' | grep "_${TARGET_PROJECT_ID}$" | grep -v "^supabase_db_" || true
)
if (( ${#TARGET_NON_DB_CONTAINERS[@]} > 0 )); then
  docker stop "${TARGET_NON_DB_CONTAINERS[@]}" >/dev/null
fi

echo "Copying the database backup into the target database container."
docker cp "$SOURCE_DB_CONTAINER:$DUMP_FILE" "$TARGET_DB_CONTAINER:/tmp/kp-full-supabase-recovery.dump"

TARGET_DB_PASSWORD="$(docker exec "$TARGET_DB_CONTAINER" printenv POSTGRES_PASSWORD)"
if [[ -z "$TARGET_DB_PASSWORD" ]]; then
  echo "ERROR: target disposable Supabase database has no local POSTGRES_PASSWORD." >&2
  exit 1
fi

echo "Replacing only the target disposable database with the recovered source database."
docker exec -e PGPASSWORD="$TARGET_DB_PASSWORD" "$TARGET_DB_CONTAINER" \
  dropdb -h 127.0.0.1 -U supabase_admin --maintenance-db=template1 --force postgres
docker exec -e PGPASSWORD="$TARGET_DB_PASSWORD" "$TARGET_DB_CONTAINER" \
  createdb -h 127.0.0.1 -U supabase_admin --template=template0 postgres
docker exec -e PGPASSWORD="$TARGET_DB_PASSWORD" "$TARGET_DB_CONTAINER" \
  pg_restore -h 127.0.0.1 -U supabase_admin --exit-on-error \
  --dbname=postgres /tmp/kp-full-supabase-recovery.dump

echo "Copying actual Storage object files into the independent target Storage container."
TARGET_STORAGE_PATH="$(docker exec "$TARGET_STORAGE_CONTAINER" printenv FILE_STORAGE_BACKEND_PATH)"
if [[ -z "$TARGET_STORAGE_PATH" ]]; then
  echo "ERROR: target Storage container does not expose FILE_STORAGE_BACKEND_PATH." >&2
  exit 1
fi
docker cp "$SOURCE_STORAGE_CONTAINER:$SOURCE_STORAGE_PATH/." "$TARGET_STORAGE_CONTAINER:$TARGET_STORAGE_PATH/"

echo "Restarting the target Supabase services against the restored database and object files."
supabase start --workdir "$TARGET_WORKDIR"
eval "$(supabase status --workdir "$TARGET_WORKDIR" -o env)"
TARGET_API_URL="$API_URL"
TARGET_ANON_KEY="$ANON_KEY"
TARGET_SERVICE_ROLE_KEY="$SERVICE_ROLE_KEY"

for attempt in $(seq 1 40); do
  if curl --silent --show-error --fail "$TARGET_API_URL/auth/v1/health" >/dev/null 2>&1; then
    break
  fi
  if [[ "$attempt" == "40" ]]; then
    echo "ERROR: restored target Auth API did not become healthy." >&2
    exit 1
  fi
  sleep 3
done

echo "Verifying restored Auth identities, creator/member/catalogue relationships and Storage object bytes through target Supabase APIs."
SUPABASE_URL="$TARGET_API_URL" SUPABASE_ANON_KEY="$TARGET_ANON_KEY" \
  SUPABASE_SERVICE_ROLE_KEY="$TARGET_SERVICE_ROLE_KEY" \
  node scripts/test-supabase-recovery.mjs verify "$MANIFEST"

echo "Rehearsal evidence:"
echo "  Source project: $SOURCE_PROJECT_ID (local disposable stack)"
echo "  Recovery project: $TARGET_PROJECT_ID (separate local disposable stack)"
echo "  Database backup SHA-256: $DUMP_SHA256"
echo "  Database backup bytes: $DUMP_SIZE"
echo "  Storage object SHA-256: $OBJECT_SHA256"
echo "PASS: full local Supabase database and Storage-object recovery completed across independent stacks."
echo "NOTE: this validates local Supabase stack recovery only. It does not validate hosted PITR,"
echo "      provider-managed backups, production secrets, email/webhook side effects, or deployment."
