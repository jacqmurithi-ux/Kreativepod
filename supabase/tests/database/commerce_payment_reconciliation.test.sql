begin;
select plan(12);

select has_column('public','kp_payment_webhook_events','processing_started_at',
  'webhook processing lease timestamp is persisted');
select has_function('public','kp_payment_webhook_claim',array['text','interval'],
  'atomic webhook claim function exists');
select has_function('public','kp_payment_customer_status',array['uuid','text','text','uuid'],
  'customer-safe payment status projection exists');

select ok(has_function_privilege('service_role',
  'public.kp_payment_webhook_claim(text,interval)','EXECUTE')
  and not has_function_privilege('anon',
  'public.kp_payment_webhook_claim(text,interval)','EXECUTE')
  and not has_function_privilege('authenticated',
  'public.kp_payment_webhook_claim(text,interval)','EXECUTE'),
  'only trusted service role can claim webhook work');

select ok(has_function_privilege('service_role',
  'public.kp_payment_customer_status(uuid,text,text,uuid)','EXECUTE')
  and not has_function_privilege('anon',
  'public.kp_payment_customer_status(uuid,text,text,uuid)','EXECUTE')
  and not has_function_privilege('authenticated',
  'public.kp_payment_customer_status(uuid,text,text,uuid)','EXECUTE'),
  'customer status RPC remains behind trusted authorization boundary');

select ok((select pg_get_functiondef('public.kp_payment_webhook_claim(text,interval)'::regprocedure)
  ilike '%processing_status in (''received'',''failed'')%'
  and pg_get_functiondef('public.kp_payment_webhook_claim(text,interval)'::regprocedure)
  ilike '%processing_started_at%'
  and pg_get_functiondef('public.kp_payment_webhook_claim(text,interval)'::regprocedure)
  ilike '%returning e.id%'),
  'webhook retry claim is a single atomic compare-and-set update');

select ok((select pg_get_functiondef('public.kp_payment_webhook_claim(text,interval)'::regprocedure)
  ilike '%coalesce(e.processing_started_at, e.received_at)%'
  and pg_get_functiondef('public.kp_payment_webhook_claim(text,interval)'::regprocedure)
  ilike '%interval%'),
  'stale processing leases from before the new lease column remain recoverable');

select ok((select pg_get_functiondef('public.kp_payment_customer_status(uuid,text,text,uuid)'::regprocedure)
  ilike '%guest_access_secret_hash%'
  and pg_get_functiondef('public.kp_payment_customer_status(uuid,text,text,uuid)'::regprocedure)
  ilike '%customer_user_id%'),
  'customer status requires member ownership or the guest access-secret hash');

select ok((select pg_get_functiondef('public.kp_payment_customer_status(uuid,text,text,uuid)'::regprocedure)
  ilike '%kp_payment_attempts%'
  and pg_get_functiondef('public.kp_payment_customer_status(uuid,text,text,uuid)'::regprocedure)
  ilike '%reservation_active%'
  and pg_get_functiondef('public.kp_payment_customer_status(uuid,text,text,uuid)'::regprocedure)
  ilike '%verified_at%'),
  'customer status includes payment attempt history and reservation state');

select ok((select pg_get_functiondef('public.kp_payment_customer_status(uuid,text,text,uuid)'::regprocedure)
  not ilike '%customer_email%'
  and pg_get_functiondef('public.kp_payment_customer_status(uuid,text,text,uuid)'::regprocedure)
  not ilike '%''guest_access_secret_hash''%'),
  'customer status projection does not return contact details or access secrets');

select ok((select pg_get_functiondef('public.kp_inventory_expire_pickup_reservations(integer)'::regprocedure)
  ilike '%payment_status in (''unpaid'',''failed'')%'
  and pg_get_functiondef('public.kp_inventory_expire_pickup_reservations(integer)'::regprocedure)
  not ilike '%delivery_method = ''pickup''%'),
  'failed unpaid pickup and delivery orders remain eligible for reservation expiry');

select ok((select pg_get_functiondef('public.kp_payment_attempt_apply_verification(text,text,bigint,text,numeric)'::regprocedure)
  ilike '%manual reconciliation is required%'
  and pg_get_functiondef('public.kp_payment_attempt_apply_verification(text,text,bigint,text,numeric)'::regprocedure)
  ilike '%expires_at > now()%'),
  'late success after reservation expiry is held for manual reconciliation');

select * from finish();
rollback;
