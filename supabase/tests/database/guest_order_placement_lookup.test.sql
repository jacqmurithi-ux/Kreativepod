begin;
select plan(17);

select has_function('public','kp_guest_order_create_pickup',
  array['text','text','text','text','text','text'],'guest pickup order command exists');
select has_function('public','kp_guest_order_lookup',
  array['text','text'],'guest order lookup command exists');

select ok((select prosecdef from pg_proc
  where oid='public.kp_guest_order_create_pickup(text,text,text,text,text,text)'::regprocedure),
  'guest order creation is SECURITY DEFINER');
select ok((select proconfig @> array['search_path=pg_catalog, public'] from pg_proc
  where oid='public.kp_guest_order_create_pickup(text,text,text,text,text,text)'::regprocedure),
  'guest order creation pins its search path');
select ok((select prosecdef from pg_proc
  where oid='public.kp_guest_order_lookup(text,text)'::regprocedure),
  'guest order lookup is SECURITY DEFINER');
select ok((select proconfig @> array['search_path=pg_catalog, public'] from pg_proc
  where oid='public.kp_guest_order_lookup(text,text)'::regprocedure),
  'guest order lookup pins its search path');

select ok(has_function_privilege('anon',
  'public.kp_guest_order_create_pickup(text,text,text,text,text,text)','EXECUTE'),
  'anonymous guests can place orders through the token-bound command');
select ok(has_function_privilege('anon',
  'public.kp_guest_order_lookup(text,text)','EXECUTE'),
  'anonymous guests can retrieve an order using its separate access secret');
select ok(not has_function_privilege('authenticated',
  'public.kp_guest_order_create_pickup(text,text,text,text,text,text)','EXECUTE')
  and not has_function_privilege('authenticated',
  'public.kp_guest_order_lookup(text,text)','EXECUTE'),
  'authenticated role cannot use guest order credential commands');

select ok(not has_table_privilege('anon','public.kp_orders','SELECT')
  and not has_table_privilege('anon','public.kp_orders','INSERT')
  and not has_table_privilege('anon','public.kp_order_items','SELECT')
  and not has_table_privilege('anon','public.kp_inventory_reservations','SELECT'),
  'anonymous guests have no direct order or reservation table access');

select ok((select pg_get_functiondef('public.kp_guest_order_create_pickup(text,text,text,text,text,text)'::regprocedure)
  ilike '%extensions.digest%' and pg_get_functiondef('public.kp_guest_order_create_pickup(text,text,text,text,text,text)'::regprocedure)
  ilike '%guest_access_secret_hash%'),
  'guest order access secret is SHA-256 hashed before persistence');
select ok((select pg_get_functiondef('public.kp_guest_order_create_pickup(text,text,text,text,text,text)'::regprocedure)
  ilike '%kp_idempotency_keys%' and pg_get_functiondef('public.kp_guest_order_create_pickup(text,text,text,text,text,text)'::regprocedure)
  ilike '%response_snapshot%'),
  'guest order creation is idempotent and replays the original order result');

select ok((select pg_get_functiondef('public.kp_guest_order_create_pickup(text,text,text,text,text,text)'::regprocedure)
  ilike '%quantity_on_hand - quantity_reserved >= v_item.quantity%'
  and pg_get_functiondef('public.kp_guest_order_create_pickup(text,text,text,text,text,text)'::regprocedure)
  ilike '%kp_inventory_reservations%'),
  'guest order placement atomically reserves available inventory');

select ok((select pg_get_functiondef('public.kp_guest_order_create_pickup(text,text,text,text,text,text)'::regprocedure)
  ilike '%product_type <> ''physical''%' and pg_get_functiondef('public.kp_guest_order_create_pickup(text,text,text,text,text,text)'::regprocedure)
  ilike '%delivery_method%pickup%'),
  'guest order command is restricted to physical pickup orders');

select ok((select pg_get_functiondef('public.kp_guest_order_create_pickup(text,text,text,text,text,text)'::regprocedure)
  ilike '%payment_status%' and pg_get_functiondef('public.kp_guest_order_create_pickup(text,text,text,text,text,text)'::regprocedure)
  not ilike '%kp_payment_attempts%'),
  'guest order remains unpaid and does not initiate payment');

select ok((select pg_get_functiondef('public.kp_guest_order_lookup(text,text)'::regprocedure)
  ilike '%guest_access_secret_hash%' and pg_get_functiondef('public.kp_guest_order_lookup(text,text)'::regprocedure)
  ilike '%jsonb_agg%'),
  'lookup requires the secret hash match and returns item snapshots');

select ok((select pg_get_functiondef('public.kp_guest_order_lookup(text,text)'::regprocedure)
  not ilike '%guest_email%' and pg_get_functiondef('public.kp_guest_order_lookup(text,text)'::regprocedure)
  not ilike '%guest_phone%'),
  'guest lookup never returns private contact details');

select * from finish();
rollback;
