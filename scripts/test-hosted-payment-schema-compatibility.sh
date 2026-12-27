#!/usr/bin/env bash
set -euo pipefail

: "${DATABASE_URL:?DATABASE_URL is required}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ARTIFACT_DIR="${ARTIFACT_DIR:-$ROOT/compatibility-artifacts}"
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

  -- Match the wider hosted commerce dependency surface, not just the two
  -- payment tables. These checks catch drift hidden by an oversimplified fixture.
  if not exists (
    select 1 from pg_attribute
    where attrelid='public.kp_orders'::regclass and attname='total_minor'
      and attgenerated='s' and not attisdropped
  ) then raise exception 'Hosted order total_minor generated column is missing'; end if;
  if exists (
    select 1 from information_schema.columns
    where table_schema='public' and table_name='kp_orders' and column_name='delivery_fee_minor'
  ) then raise exception 'Unexpected delivery_fee_minor column: fixture does not match hosted orders'; end if;
  if not exists (
    select 1 from information_schema.columns
    where table_schema='public' and table_name='kp_orders' and column_name='guest_contact_name'
  ) or not exists (
    select 1 from information_schema.columns
    where table_schema='public' and table_name='kp_orders' and column_name='guest_phone'
  ) then raise exception 'Hosted guest order identity columns are missing'; end if;

  if not exists (
    select 1 from pg_attribute
    where attrelid='public.kp_order_items'::regclass and attname='merchandise_total_minor'
      and attgenerated='s' and not attisdropped
  ) then raise exception 'Hosted order-item merchandise_total_minor generated column is missing'; end if;
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.kp_order_items'::regclass
      and conname='kp_order_items_discount_policy_creator_fk'
  ) then raise exception 'Hosted discount-policy composite FK is missing'; end if;

  if not exists (
    select 1 from pg_policies
    where schemaname='public' and tablename='kp_orders'
      and policyname='kp_orders_customer_read' and cmd='SELECT'
  ) then raise exception 'Hosted order customer-read policy is missing'; end if;
  if (select count(*) from pg_policies
      where schemaname='public' and tablename='kp_order_items') <> 2 then
    raise exception 'Hosted order-item policy count differs from expected 2';
  end if;
  if not exists (
    select 1 from pg_policies
    where schemaname='public' and tablename='kp_commerce_audit_events'
      and policyname='kp_audit_admin_read' and cmd='SELECT'
  ) then raise exception 'Hosted audit admin-read policy is missing'; end if;
  if (select count(*) from pg_policies
      where schemaname='public' and tablename='kp_payment_attempts') <> 0
     or (select count(*) from pg_policies
      where schemaname='public' and tablename='kp_payment_webhook_events') <> 0 then
    raise exception 'Payment evidence tables unexpectedly expose browser RLS policies';
  end if;
  if (select count(*) from pg_policies
      where schemaname='public' and tablename='inventory') <> 2 then
    raise exception 'Hosted inventory policy count differs from expected 2';
  end if;

  -- Exact hosted column counts for the payment workflow's eight-table surface.
  if (select count(*) from information_schema.columns where table_schema='public' and table_name='kp_orders') <> 18
     or (select count(*) from information_schema.columns where table_schema='public' and table_name='kp_order_items') <> 17
     or (select count(*) from information_schema.columns where table_schema='public' and table_name='kp_inventory_reservations') <> 11
     or (select count(*) from information_schema.columns where table_schema='public' and table_name='inventory') <> 4
     or (select count(*) from information_schema.columns where table_schema='public' and table_name='kp_payment_attempts') <> 13
     or (select count(*) from information_schema.columns where table_schema='public' and table_name='kp_payment_webhook_events') <> 12
     or (select count(*) from information_schema.columns where table_schema='public' and table_name='kp_commerce_audit_events') <> 12
     or (select count(*) from information_schema.columns where table_schema='public' and table_name='kp_outbox_events') <> 13 then
    raise exception 'Hosted commerce dependency column counts do not match catalog baseline';
  end if;

  if not has_table_privilege('authenticated','public.kp_orders','SELECT')
     or not has_table_privilege('authenticated','public.kp_order_items','SELECT')
     or not has_table_privilege('authenticated','public.kp_commerce_audit_events','SELECT')
     or has_table_privilege('anon','public.kp_orders','SELECT')
     or has_table_privilege('anon','public.kp_order_items','SELECT')
     or has_table_privilege('anon','public.kp_commerce_audit_events','SELECT') then
    raise exception 'Hosted order, order-item or audit table read grants differ';
  end if;

  if has_table_privilege('anon','public.kp_payment_attempts','SELECT')
     or has_table_privilege('authenticated','public.kp_payment_attempts','SELECT')
     or has_table_privilege('anon','public.kp_payment_webhook_events','SELECT')
     or has_table_privilege('authenticated','public.kp_payment_webhook_events','SELECT')
     or not has_table_privilege('service_role','public.kp_payment_attempts','SELECT')
     or not has_table_privilege('service_role','public.kp_payment_webhook_events','SELECT')
     or not has_table_privilege('service_role','public.kp_payment_webhook_events','INSERT')
     or not has_table_privilege('service_role','public.kp_payment_webhook_events','UPDATE') then
    raise exception 'Hosted payment table grants differ from service-role-only baseline';
  end if;

  if has_table_privilege('anon','public.kp_inventory_reservations','SELECT')
     or has_table_privilege('authenticated','public.kp_inventory_reservations','SELECT')
     or has_table_privilege('anon','public.kp_outbox_events','SELECT')
     or has_table_privilege('authenticated','public.kp_outbox_events','SELECT')
     or has_table_privilege('anon','public.kp_commerce_audit_events','INSERT')
     or has_table_privilege('authenticated','public.kp_commerce_audit_events','INSERT')
     or has_table_privilege('anon','public.kp_commerce_audit_events','UPDATE')
     or has_table_privilege('authenticated','public.kp_commerce_audit_events','UPDATE') then
    raise exception 'Hosted reservation, outbox or audit write isolation differs';
  end if;

  if not has_table_privilege('anon','public.inventory','SELECT')
     or not has_table_privilege('authenticated','public.inventory','SELECT') then
    raise exception 'Hosted public inventory read grants differ';
  end if;

  if not has_function_privilege('service_role',
       'public.kp_inventory_expire_pickup_reservations(integer)','EXECUTE')
     or has_function_privilege('anon',
       'public.kp_inventory_expire_pickup_reservations(integer)','EXECUTE')
     or has_function_privilege('authenticated',
       'public.kp_inventory_expire_pickup_reservations(integer)','EXECUTE') then
    raise exception 'Reservation expiry worker grants differ from service-role-only baseline';
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid='public.kp_outbox_events'::regclass
      and conname='kp_outbox_delivery_timestamp_check'
  ) then raise exception 'Hosted outbox delivery timestamp constraint is missing'; end if;
  if not exists (
    select 1 from pg_index i
    where i.indrelid='public.kp_outbox_events'::regclass
      and i.indisvalid and pg_get_indexdef(i.indexrelid) like '%dedupe_key%'
  ) then raise exception 'Hosted outbox dedupe index is missing'; end if;
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.kp_commerce_audit_events'::regclass
      and conname='kp_commerce_audit_events_actor_type_check'
  ) then raise exception 'Hosted audit actor-type constraint is missing'; end if;
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.kp_inventory_reservations'::regclass
      and conname='kp_inventory_reservations_item_order_fk'
  ) then raise exception 'Hosted reservation composite order FK is missing'; end if;
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.inventory'::regclass and conname='inventory_check'
  ) then raise exception 'Hosted inventory reserved-quantity constraint is missing'; end if;

  foreach missing in array array[
    'kp_orders','kp_order_items','kp_inventory_reservations','inventory',
    'kp_payment_attempts','kp_payment_webhook_events','kp_commerce_audit_events','kp_outbox_events'
  ] loop
    if not exists (
      select 1 from information_schema.tables
      where table_schema='public' and table_name=missing
    ) then raise exception 'Required hosted dependency table is missing: %', missing; end if;
  end loop;

  if not exists (
    select 1 from pg_index i
    where i.indrelid='public.kp_payment_webhook_events'::regclass
      and i.indisvalid and pg_get_indexdef(i.indexrelid) like '%processing_started_at%'
  ) then raise exception 'Webhook recovery index is missing'; end if;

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
  "$ROOT/supabase/migrations/20261227100000_commerce_cart_order_foundation.sql" \
  "$ROOT/supabase/migrations/20261227103000_commerce_order_items_reservations.sql" \
  "$ROOT/supabase/migrations/20261227110000_commerce_payment_evidence.sql" \
  "$ROOT/supabase/migrations/20261227113000_commerce_event_provider_roots.sql" \
  "$ROOT/supabase/migrations/20261227280000_paystack_payment_attempt_workflow.sql" \
  "$ROOT/supabase/migrations/20261227290000_payment_reconciliation_recovery.sql" \
  "$ROOT/supabase/migrations/20261227330000_capture_verified_paystack_processing_charge.sql" \
  "$ARTIFACT_DIR/resulting-schema.sql" > "$ARTIFACT_DIR/SHA256SUMS"
echo "COMPATIBILITY_REHEARSAL=PASSED"
