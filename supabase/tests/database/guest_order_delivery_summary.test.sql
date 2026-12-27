begin;
select plan(8);

select has_function('public','kp_guest_order_lookup',array['text','text'],
  'guest order lookup remains available');
select ok((select prosecdef from pg_proc
  where oid='public.kp_guest_order_lookup(text,text)'::regprocedure),
  'guest lookup remains SECURITY DEFINER');
select ok((select proconfig @> array['search_path=pg_catalog, public'] from pg_proc
  where oid='public.kp_guest_order_lookup(text,text)'::regprocedure),
  'guest lookup pins its search path');
select ok(has_function_privilege('anon',
  'public.kp_guest_order_lookup(text,text)','EXECUTE')
  and not has_function_privilege('authenticated',
  'public.kp_guest_order_lookup(text,text)','EXECUTE'),
  'only the anonymous credential-mediated route can invoke guest lookup');
select ok((select pg_get_function_result('public.kp_guest_order_lookup(text,text)'::regprocedure)
  ilike '%delivery_fee_minor bigint%' and pg_get_function_result('public.kp_guest_order_lookup(text,text)'::regprocedure)
  ilike '%delivery_method text%'),
  'lookup returns the stored delivery fee and method');
select ok((select pg_get_functiondef('public.kp_guest_order_lookup(text,text)'::regprocedure)
  ilike '%guest_access_secret_hash%' and pg_get_functiondef('public.kp_guest_order_lookup(text,text)'::regprocedure)
  ilike '%merchandise_subtotal_minor%'),
  'lookup still requires the order access secret and returns merchandise subtotal');
select ok((select pg_get_functiondef('public.kp_guest_order_lookup(text,text)'::regprocedure)
  not ilike '%address_snapshot%' and pg_get_functiondef('public.kp_guest_order_lookup(text,text)'::regprocedure)
  not ilike '%guest_email%' and pg_get_functiondef('public.kp_guest_order_lookup(text,text)'::regprocedure)
  not ilike '%guest_phone%'),
  'lookup does not expose address or guest contact snapshots');
select ok(not has_table_privilege('anon','public.kp_orders','SELECT')
  and not has_table_privilege('anon','public.kp_delivery_quotes','SELECT'),
  'guest browser has no direct access to order or delivery quote tables');

select * from finish();
rollback;
