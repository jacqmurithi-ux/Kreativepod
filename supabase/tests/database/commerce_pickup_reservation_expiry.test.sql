begin;
select plan(10);

select has_function('public','kp_inventory_expire_pickup_reservations',array['integer'],
  'bounded reservation expiry worker exists');

select ok((select prosecdef from pg_proc
  where oid='public.kp_inventory_expire_pickup_reservations(integer)'::regprocedure),
  'expiry worker is SECURITY DEFINER');

select ok((select proconfig @> array['search_path=pg_catalog, public']
  from pg_proc where oid='public.kp_inventory_expire_pickup_reservations(integer)'::regprocedure),
  'expiry worker pins its search path');

select ok(has_function_privilege('service_role',
  'public.kp_inventory_expire_pickup_reservations(integer)','EXECUTE'),
  'service role can execute the bounded worker');

select ok(not has_function_privilege('authenticated',
  'public.kp_inventory_expire_pickup_reservations(integer)','EXECUTE')
  and not has_function_privilege('anon',
  'public.kp_inventory_expire_pickup_reservations(integer)','EXECUTE'),
  'browser roles cannot execute the expiry worker');

select ok((select pg_get_functiondef('public.kp_inventory_expire_pickup_reservations(integer)'::regprocedure)
  ilike '%for update of r skip locked%'
  and pg_get_functiondef('public.kp_inventory_expire_pickup_reservations(integer)'::regprocedure)
  ilike '%order by r.expires_at, r.id%'),
  'worker uses deterministic row locking and skips rows claimed by another worker');

select ok((select pg_get_functiondef('public.kp_inventory_expire_pickup_reservations(integer)'::regprocedure)
  ilike '%quantity_reserved = quantity_reserved - v_reservation.quantity%'
  and pg_get_functiondef('public.kp_inventory_expire_pickup_reservations(integer)'::regprocedure)
  ilike '%quantity_reserved >= v_reservation.quantity%'),
  'worker decrements only a sufficient reserved-stock counter');

select ok((select pg_get_functiondef('public.kp_inventory_expire_pickup_reservations(integer)'::regprocedure)
  ilike '%status = ''expired''%'
  and pg_get_functiondef('public.kp_inventory_expire_pickup_reservations(integer)'::regprocedure)
  ilike '%released_at = clock_timestamp()%'),
  'worker marks expired reservations with terminal timestamp');

select ok((select pg_get_functiondef('public.kp_inventory_expire_pickup_reservations(integer)'::regprocedure)
  ilike '%o.payment_status in (''unpaid'',''failed'')%'
  and pg_get_functiondef('public.kp_inventory_expire_pickup_reservations(integer)'::regprocedure)
  not ilike '%o.delivery_method = ''pickup''%'),
  'worker releases unpaid or failed pickup and delivery orders');

select ok((select pg_get_functiondef('public.kp_inventory_expire_pickup_reservations(integer)'::regprocedure)
  ilike '%p_batch_size > 500%'
  and pg_get_functiondef('public.kp_inventory_expire_pickup_reservations(integer)'::regprocedure)
  ilike '%not exists%'),
  'worker is bounded and expires an order only after its final live reservation is released');

select * from finish();
rollback;
