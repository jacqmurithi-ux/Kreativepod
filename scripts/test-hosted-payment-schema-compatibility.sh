#!/usr/bin/env bash
set -euo pipefail

: "\${DATABASE_URL:?DATABASE_URL is required}"
ROOT="$(cd "$(dirname "\${BASH_SOURCE[0]}")/.." && pwd)"
ARTIFACT_DIR="\${ARTIFACT_DIR:-$ROOT/compatibility-artifacts}"
mkdir -p "$ARTIFACT_DIR"
LOG="$ARTIFACT_DIR/postgres-17.12-compatibility.log"
exec > >(tee "$LOG") 2>&1

echo "=== KREATIVE POD PR #47 PostgreSQL 17.12 compatibility rehearsal ==="
psql "$DATABASE_URL" -X -v ON_ERROR_STOP=1 -c "select version(), current_setting('server_version') as server_version;"
psql "$DATABASE_URL" -X -v ON_ERROR_STOP=1 -f "$ROOT/scripts/fixtures/hosted-payment-schema-baseline.sql"

for migration in \
  supabase/migrations/20261227280000_paystack_payment_attempt_workflow.sql \
  supabase/migrations/20261227290000_payment_reconciliation_recovery.sql \
  supabase/migrations/20261227330000_capture_verified_paystack_processing_charge.sql
do
  echo "=== Applying $migration ==="
  psql "$DATABASE_URL" -X -v ON_ERROR_STOP=1 -f "$ROOT/$migration"
done

echo "=== Structural and privilege assertions ==="
psql "$DATABASE_URL" -X -v ON_ERROR_STOP=1 <<'SQL'
do $$
declare
  missing text;
  fn_count integer;
  charge_acl text[];
begin
  if current_setting('server_version_num')::integer / 10000 <> 17
     or current_setting('server_version') not like '17.12%' then
    raise exception 'Expected PostgreSQL 17.12 exactly; got %', current_setting('server_version');
  end if;

  with required(table_name,column_name) as (values
    ('kp_payment_attempts','authorization_url'),
    ('kp_payment_attempts','provider_transaction_id'),
    ('kp_payment_attempts','verified_at'),
    ('kp_payment_attempts','provider_charge_minor'),
    ('kp_payment_attempts','provider_charge_verified_at'),
    ('kp_payment_webhook_events','processing_started_at')
  )
  select string_agg(r.table_name||'.'||r.column_name, ', ')
    into missing
  from required r
  where not exists (
    select 1 from information_schema.columns c
    where c.table_schema='public' and c.table_name=r.table_name
      and c.column_name=r.column_name
  );
  if missing is not null then raise exception 'Missing expected columns: %', missing; end if;

  select count(*) into fn_count
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname in (
    'kp_payment_order_authorize','kp_payment_attempt_create',
    'kp_payment_attempt_mark_initialized','kp_payment_attempt_apply_verification',
    'kp_payment_webhook_claim','kp_payment_customer_status',
    'kp_inventory_expire_pickup_reservations',
    'kp_payment_attempt_apply_verification_with_charge'
  );
  if fn_count <> 8 then raise exception 'Expected 8 workflow functions; found %', fn_count; end if;

  if not exists (
    select 1 from pg_trigger
    where tgrelid='public.kp_payment_attempts'::regclass
      and tgname='kp_payment_attempt_transition_guard' and not tgisinternal
  ) then raise exception 'Payment attempt transition guard trigger is missing'; end if;

  if not exists (
    select 1 from pg_index i
    where i.indrelid='public.kp_payment_webhook_events'::regclass
      and i.indisvalid and pg_get_indexdef(i.indexrelid) like '%processing_started_at%'
  ) then raise exception 'Webhook recovery index is missing'; end if;

  select coalesce(proacl, acldefault('f',proowner)) into charge_acl
  from pg_proc where oid =
    'public.kp_payment_attempt_apply_verification_with_charge(text,text,bigint,text,numeric,bigint)'::regprocedure;
  if has_function_privilege('anon',
       'public.kp_payment_attempt_apply_verification_with_charge(text,text,bigint,text,numeric,bigint)','EXECUTE')
     or has_function_privilege('authenticated',
       'public.kp_payment_attempt_apply_verification_with_charge(text,text,bigint,text,numeric,bigint)','EXECUTE')
     or not has_function_privilege('service_role',
       'public.kp_payment_attempt_apply_verification_with_charge(text,text,bigint,text,numeric,bigint)','EXECUTE') then
    raise exception 'Charge-capture RPC execute grants are not service_role-only';
  end if;

  if exists (select 1 from pg_class where oid='public.kp_payment_attempts'::regclass
      and relrowsecurity is false) then
    raise exception 'Payment-attempt RLS was unexpectedly disabled';
  end if;
end $$;

select current_setting('server_version') as postgres_version,
       count(*) filter (where table_name='kp_payment_attempts') as payment_attempt_table_count
from information_schema.tables
where table_schema='public' and table_name in ('kp_payment_attempts','kp_payment_webhook_events');

select table_name,column_name,data_type,is_nullable
from information_schema.columns
where table_schema='public'
  and table_name in ('kp_payment_attempts','kp_payment_webhook_events')
order by table_name,ordinal_position;

select p.proname, pg_get_function_identity_arguments(p.oid) as arguments,
       p.prosecdef as security_definer,
       has_function_privilege('anon',p.oid,'EXECUTE') as anon_execute,
       has_function_privilege('authenticated',p.oid,'EXECUTE') as authenticated_execute,
       has_function_privilege('service_role',p.oid,'EXECUTE') as service_role_execute
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and p.proname like 'kp_payment_%'
order by p.proname;
SQL

pg_dump "$DATABASE_URL" --schema-only --no-owner --no-privileges > "$ARTIFACT_DIR/resulting-schema.sql"
sha256sum "$ROOT/scripts/fixtures/hosted-payment-schema-baseline.sql" \
  "$ROOT/supabase/migrations/20261227280000_paystack_payment_attempt_workflow.sql" \
  "$ROOT/supabase/migrations/20261227290000_payment_reconciliation_recovery.sql" \
  "$ROOT/supabase/migrations/20261227330000_capture_verified_paystack_processing_charge.sql" \
  "$ARTIFACT_DIR/resulting-schema.sql" > "$ARTIFACT_DIR/SHA256SUMS"
echo "COMPATIBILITY_REHEARSAL=PASSED"
