begin;
select plan(18);

select has_function('public','kp_order_create_pickup',array['text'],
  'pickup order command exists');

select ok((select prosecdef from pg_proc
  where oid='public.kp_order_create_pickup(text)'::regprocedure),
  'order command is SECURITY DEFINER');

select ok((select proconfig @> array['search_path=pg_catalog, public']
  from pg_proc where oid='public.kp_order_create_pickup(text)'::regprocedure),
  'order command pins its search path');

select ok(has_function_privilege('authenticated',
  'public.kp_order_create_pickup(text)','EXECUTE'),
  'authenticated members can request their own pickup order');

select ok(not has_function_privilege('anon',
  'public.kp_order_create_pickup(text)','EXECUTE'),
  'anonymous users cannot create orders');

select ok(not exists (
  select 1 from pg_proc p
  cross join lateral aclexplode(coalesce(p.proacl, acldefault('f',p.proowner))) a
  where p.oid='public.kp_order_create_pickup(text)'::regprocedure
    and a.grantee=0 and a.privilege_type='EXECUTE'
), 'PUBLIC cannot execute order creation');

select ok(not has_table_privilege('authenticated','public.kp_orders','INSERT')
  and not has_table_privilege('authenticated','public.kp_order_items','INSERT')
  and not has_table_privilege('authenticated','public.kp_inventory_reservations','INSERT'),
  'browser roles cannot bypass the transactional command');

select ok(not has_column_privilege('authenticated','public.inventory','quantity_reserved','UPDATE'),
  'browser roles cannot change reserved stock directly');

select ok((select pg_get_functiondef('public.kp_order_create_pickup(text)'::regprocedure)
  ilike '%for update%' and pg_get_functiondef('public.kp_order_create_pickup(text)'::regprocedure)
  ilike '%order by ci.variant_id%'),
  'cart and item locks use deterministic ordering');

select ok((select pg_get_functiondef('public.kp_order_create_pickup(text)'::regprocedure)
  ilike '%quantity_on_hand - quantity_reserved >= v_item.quantity%'),
  'stock reservation uses a conditional available-stock update');

select ok((select pg_get_functiondef('public.kp_order_create_pickup(text)'::regprocedure)
  ilike '%extensions.digest%' and pg_get_functiondef('public.kp_order_create_pickup(text)'::regprocedure)
  ilike '%kp_idempotency_keys%'),
  'idempotency keys are stored as SHA-256 hashes');

select ok((select pg_get_functiondef('public.kp_order_create_pickup(text)'::regprocedure)
  ilike '%response_snapshot%' and pg_get_functiondef('public.kp_order_create_pickup(text)'::regprocedure)
  ilike '%status = ''completed''%'),
  'completed duplicate requests replay their original response');

select ok((select pg_get_functiondef('public.kp_order_create_pickup(text)'::regprocedure)
  ilike '%product_type <> ''physical''%' and pg_get_functiondef('public.kp_order_create_pickup(text)'::regprocedure)
  ilike '%delivery_method%pickup%'),
  'initial order command is restricted to physical pickup orders');

select ok((select pg_get_functiondef('public.kp_order_create_pickup(text)'::regprocedure)
  ilike '%kp_inventory_reservations%' and pg_get_functiondef('public.kp_order_create_pickup(text)'::regprocedure)
  ilike '%quantity_reserved = quantity_reserved + v_item.quantity%'),
  'reservation record and inventory counter are updated in the same transaction');

select ok((select pg_get_functiondef('public.kp_order_create_pickup(text)'::regprocedure)
  ilike '%kp_commerce_audit_events%' and pg_get_functiondef('public.kp_order_create_pickup(text)'::regprocedure)
  ilike '%kp_outbox_events%'),
  'order creation writes audit and outbox evidence');

select ok((select pg_get_functiondef('public.kp_order_create_pickup(text)'::regprocedure)
  ilike '%payment_status%unpaid%' and pg_get_functiondef('public.kp_order_create_pickup(text)'::regprocedure)
  not ilike '%kp_payment_attempts%'),
  'order creation does not initiate a payment attempt');

select ok(not exists (
  select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname in
    ('kp_order_pay','kp_checkout_start','kp_payment_initiate')
), 'payment and checkout entry points remain absent');

select ok(exists (
  select 1 from pg_constraint
  where conrelid='public.kp_orders'::regclass
    and conname='kp_orders_delivery_snapshot'
), 'order schema continues to enforce pickup without a delivery snapshot');

select * from finish();
rollback;
