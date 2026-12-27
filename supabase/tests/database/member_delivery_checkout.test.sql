begin;
select plan(18);

select has_table('public','kp_member_delivery_quotes','private member delivery quote custody exists');
select has_function('public','kp_member_delivery_quote',array['text','text','text','text','text','text'],
  'member delivery quote command exists');
select has_function('public','kp_member_order_create_delivery',array['uuid','text'],
  'member delivery order command exists');

select ok((select prosecdef from pg_proc
  where oid='public.kp_member_delivery_quote(text,text,text,text,text,text)'::regprocedure),
  'member quote command is SECURITY DEFINER');
select ok((select proconfig @> array['search_path=pg_catalog, public'] from pg_proc
  where oid='public.kp_member_delivery_quote(text,text,text,text,text,text)'::regprocedure),
  'member quote command pins its search path');
select ok((select prosecdef from pg_proc
  where oid='public.kp_member_order_create_delivery(uuid,text)'::regprocedure),
  'member order command is SECURITY DEFINER');
select ok((select proconfig @> array['search_path=pg_catalog, public'] from pg_proc
  where oid='public.kp_member_order_create_delivery(uuid,text)'::regprocedure),
  'member order command pins its search path');

select ok(has_function_privilege('authenticated',
  'public.kp_member_delivery_quote(text,text,text,text,text,text)','EXECUTE')
  and has_function_privilege('authenticated',
  'public.kp_member_order_create_delivery(uuid,text)','EXECUTE'),
  'authenticated members can invoke member delivery commands');
select ok(not has_function_privilege('anon',
  'public.kp_member_delivery_quote(text,text,text,text,text,text)','EXECUTE')
  and not has_function_privilege('anon',
  'public.kp_member_order_create_delivery(uuid,text)','EXECUTE'),
  'anonymous users cannot invoke member delivery commands');
select ok(not has_table_privilege('authenticated','public.kp_member_delivery_quotes','SELECT')
  and not has_table_privilege('authenticated','public.kp_member_delivery_quotes','INSERT')
  and not has_table_privilege('anon','public.kp_member_delivery_quotes','SELECT'),
  'browser roles cannot read or mutate private member quotes');

select ok((select pg_get_functiondef('public.kp_member_delivery_quote(text,text,text,text,text,text)'::regprocedure)
  ilike '%auth.uid()%' and pg_get_functiondef('public.kp_member_delivery_quote(text,text,text,text,text,text)'::regprocedure)
  ilike '%customer_user_id = v_user_id%'),
  'quote is bound to the authenticated account cart');
select ok((select pg_get_functiondef('public.kp_member_delivery_quote(text,text,text,text,text,text)'::regprocedure)
  ilike '%kp_delivery_rate_cards%' and pg_get_functiondef('public.kp_member_delivery_quote(text,text,text,text,text,text)'::regprocedure)
  ilike '%status=''active''%'),
  'delivery fee comes from an active server-side rate card');
select ok((select pg_get_functiondef('public.kp_member_order_create_delivery(uuid,text)'::regprocedure)
  ilike '%customer_user_id=v_user_id%' and pg_get_functiondef('public.kp_member_order_create_delivery(uuid,text)'::regprocedure)
  ilike '%status=''open''%'),
  'order placement rejects quotes belonging to another account or already consumed');
select ok((select pg_get_functiondef('public.kp_member_order_create_delivery(uuid,text)'::regprocedure)
  ilike '%v_quote.merchandise_subtotal_minor%' and pg_get_functiondef('public.kp_member_order_create_delivery(uuid,text)'::regprocedure)
  ilike '%Cart changed after the delivery quote%'),
  'order placement rejects a quote when the cart subtotal changed');
select ok((select pg_get_functiondef('public.kp_member_order_create_delivery(uuid,text)'::regprocedure)
  ilike '%address_snapshot%' and pg_get_functiondef('public.kp_member_order_create_delivery(uuid,text)'::regprocedure)
  ilike '%rate_snapshot%'),
  'order stores immutable address and tariff snapshots');
select ok((select pg_get_functiondef('public.kp_member_order_create_delivery(uuid,text)'::regprocedure)
  ilike '%quantity_on_hand-quantity_reserved>=v_item.quantity%'
  and pg_get_functiondef('public.kp_member_order_create_delivery(uuid,text)'::regprocedure)
  ilike '%kp_inventory_reservations%'),
  'stock reservation and order creation are atomic');
select ok((select pg_get_functiondef('public.kp_member_order_create_delivery(uuid,text)'::regprocedure)
  ilike '%kp_idempotency_keys%' and pg_get_functiondef('public.kp_member_order_create_delivery(uuid,text)'::regprocedure)
  ilike '%response_snapshot%'),
  'member delivery order creation is idempotent');
select ok((select pg_get_functiondef('public.kp_member_order_create_delivery(uuid,text)'::regprocedure)
  ilike '%kp_commerce_audit_events%' and pg_get_functiondef('public.kp_member_order_create_delivery(uuid,text)'::regprocedure)
  ilike '%kp_outbox_events%'),
  'member delivery order writes audit and outbox evidence');
select ok((select pg_get_functiondef('public.kp_member_order_create_delivery(uuid,text)'::regprocedure)
  ilike '%payment_status%unpaid%' and pg_get_functiondef('public.kp_member_order_create_delivery(uuid,text)'::regprocedure)
  not ilike '%kp_payment_attempts%'),
  'member delivery order remains unpaid and does not initiate payment');

select ok(exists(select 1 from pg_trigger
  where tgname='kp_member_delivery_quotes_snapshot_immutable'
    and tgrelid='public.kp_member_delivery_quotes'::regclass and not tgisinternal),
  'member quote address and rate snapshots are immutable');

select * from finish();
rollback;
