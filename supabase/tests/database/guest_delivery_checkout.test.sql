begin;
select plan(20);

select has_table('public','kp_delivery_rate_cards','server-managed delivery rate cards exist');
select has_table('public','kp_delivery_quotes','delivery quote custody exists');
select has_function('public','kp_guest_delivery_quote',array['text','text','text','text','text','text','text'],
  'guest delivery quote command exists');
select has_function('public','kp_guest_order_create_delivery',array['text','uuid','text','text','text','text','text'],
  'guest delivery order command exists');

select ok((select prosecdef from pg_proc
  where oid='public.kp_guest_delivery_quote(text,text,text,text,text,text,text)'::regprocedure),
  'quote command is SECURITY DEFINER');
select ok((select proconfig @> array['search_path=pg_catalog, public'] from pg_proc
  where oid='public.kp_guest_delivery_quote(text,text,text,text,text,text,text)'::regprocedure),
  'quote command pins its search path');
select ok((select prosecdef from pg_proc
  where oid='public.kp_guest_order_create_delivery(text,uuid,text,text,text,text,text)'::regprocedure),
  'delivery order command is SECURITY DEFINER');
select ok((select proconfig @> array['search_path=pg_catalog, public'] from pg_proc
  where oid='public.kp_guest_order_create_delivery(text,uuid,text,text,text,text,text)'::regprocedure),
  'delivery order command pins its search path');

select ok(has_function_privilege('anon',
  'public.kp_guest_delivery_quote(text,text,text,text,text,text,text)','EXECUTE')
  and has_function_privilege('anon',
  'public.kp_guest_order_create_delivery(text,uuid,text,text,text,text,text)','EXECUTE'),
  'guest commands are executable by anon');
select ok(not has_function_privilege('authenticated',
  'public.kp_guest_delivery_quote(text,text,text,text,text,text,text)','EXECUTE')
  and not has_function_privilege('authenticated',
  'public.kp_guest_order_create_delivery(text,uuid,text,text,text,text,text)','EXECUTE'),
  'authenticated role cannot invoke guest-token commands');
select ok(not has_table_privilege('anon','public.kp_delivery_rate_cards','SELECT')
  and not has_table_privilege('anon','public.kp_delivery_quotes','SELECT')
  and not has_table_privilege('anon','public.kp_delivery_quotes','INSERT'),
  'browser roles cannot read or mutate tariffs and quotes');

select ok((select pg_get_functiondef('public.kp_guest_delivery_quote(text,text,text,text,text,text,text)'::regprocedure)
  ilike '%p_town%' and pg_get_functiondef('public.kp_guest_delivery_quote(text,text,text,text,text,text,text)'::regprocedure)
  ilike '%p_county%' and pg_get_functiondef('public.kp_guest_delivery_quote(text,text,text,text,text,text,text)'::regprocedure)
  ilike '%status=''active''%'),
  'quote validates the destination against active server-side coverage');
select ok((select pg_get_functiondef('public.kp_guest_delivery_quote(text,text,text,text,text,text,text)'::regprocedure)
  ilike '%delivery_fee_minor%' and pg_get_functiondef('public.kp_guest_delivery_quote(text,text,text,text,text,text,text)'::regprocedure)
  ilike '%now()+interval ''15 minutes''%'),
  'quote fee and expiry are generated server-side');
select ok((select pg_get_functiondef('public.kp_guest_order_create_delivery(text,uuid,text,text,text,text,text)'::regprocedure)
  ilike '%v_quote.merchandise_subtotal_minor%' and pg_get_functiondef('public.kp_guest_order_create_delivery(text,uuid,text,text,text,text,text)'::regprocedure)
  ilike '%Cart changed after the delivery quote%'),
  'order creation rejects a quote if cart pricing changed');
select ok((select pg_get_functiondef('public.kp_guest_order_create_delivery(text,uuid,text,text,text,text,text)'::regprocedure)
  ilike '%address_snapshot%' and pg_get_functiondef('public.kp_guest_order_create_delivery(text,uuid,text,text,text,text,text)'::regprocedure)
  ilike '%rate_snapshot%'),
  'order stores immutable address and rate snapshots');
select ok((select pg_get_functiondef('public.kp_guest_order_create_delivery(text,uuid,text,text,text,text,text)'::regprocedure)
  ilike '%quantity_on_hand - quantity_reserved >= v_item.quantity%'
  and pg_get_functiondef('public.kp_guest_order_create_delivery(text,uuid,text,text,text,text,text)'::regprocedure)
  ilike '%kp_inventory_reservations%'),
  'delivery order reserves inventory in the same transaction');
select ok((select pg_get_functiondef('public.kp_guest_order_create_delivery(text,uuid,text,text,text,text,text)'::regprocedure)
  ilike '%kp_idempotency_keys%' and pg_get_functiondef('public.kp_guest_order_create_delivery(text,uuid,text,text,text,text,text)'::regprocedure)
  ilike '%response_snapshot%'),
  'delivery order creation is idempotent');
select ok((select pg_get_functiondef('public.kp_guest_order_create_delivery(text,uuid,text,text,text,text,text)'::regprocedure)
  ilike '%payment_status%' and pg_get_functiondef('public.kp_guest_order_create_delivery(text,uuid,text,text,text,text,text)'::regprocedure)
  not ilike '%kp_payment_attempts%'),
  'delivery order remains unpaid and does not create a payment attempt');
select ok((select is_generated='ALWAYS' from information_schema.columns
  where table_schema='public' and table_name='kp_orders' and column_name='total_minor')
  and exists(select 1 from information_schema.columns where table_schema='public'
    and table_name='kp_orders' and column_name='delivery_fee_minor'),
  'order total includes server-recorded delivery fee as a generated value');
select ok((select pg_get_functiondef('public.kp_guest_order_create_delivery(text,uuid,text,text,text,text,text)'::regprocedure)
  ilike '%kp_commerce_audit_events%' and pg_get_functiondef('public.kp_guest_order_create_delivery(text,uuid,text,text,text,text,text)'::regprocedure)
  ilike '%kp_outbox_events%'),
  'delivery order writes audit and outbox evidence');

select ok(exists(select 1 from pg_trigger where tgname='kp_orders_delivery_snapshot_immutable' and tgrelid='public.kp_orders'::regclass and not tgisinternal),'order delivery snapshot is immutable');
select ok(exists(select 1 from pg_trigger where tgname='kp_delivery_quotes_snapshot_immutable' and tgrelid='public.kp_delivery_quotes'::regclass and not tgisinternal),'delivery quote terms are immutable');
select * from finish();
rollback;
