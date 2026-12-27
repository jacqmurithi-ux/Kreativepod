begin;
select plan(33);

select has_column('public','kp_payment_attempts','authorization_url','checkout URL is stored only on the private payment attempt record');
select has_column('public','kp_payment_attempts','provider_transaction_id','provider transaction ID is stored without JavaScript integer truncation');
select has_column('public','kp_payment_attempts','verified_at','server verification timestamp is retained');
select has_column('public','kp_payment_attempts','provider_charge_minor','actual provider processing charge is captured separately from merchandise amount');
select has_function('public','kp_payment_attempt_apply_verification_with_charge',
  array['text','text','bigint','text','numeric','bigint'],
  'atomic verification and actual provider-charge capture RPC exists');

select has_function('public','kp_payment_order_authorize',
  array['uuid','text','text','uuid'],'server-only order ownership and guest-secret authorization exists');
select has_function('public','kp_payment_attempt_create',
  array['uuid','text'],'idempotent payment attempt creation exists');
select has_function('public','kp_payment_attempt_mark_initialized',
  array['uuid','text','text','text'],'provider initialization result recorder exists');
select has_function('public','kp_payment_attempt_apply_verification',
  array['text','text','bigint','text','numeric'],'verified provider result reconciler exists');

select ok((select relrowsecurity from pg_class where oid='public.kp_payment_attempts'::regclass),
  'payment attempt RLS remains enabled');
select ok((select relrowsecurity from pg_class where oid='public.kp_payment_webhook_events'::regclass),
  'webhook evidence RLS remains enabled');
select ok(not has_table_privilege('anon','public.kp_payment_attempts','SELECT')
  and not has_table_privilege('authenticated','public.kp_payment_attempts','SELECT'),
  'browser roles cannot read raw payment attempt records');
select ok(not has_table_privilege('anon','public.kp_payment_attempts','UPDATE')
  and not has_table_privilege('authenticated','public.kp_payment_attempts','UPDATE'),
  'browser roles cannot mutate payment attempt state');
select ok(has_table_privilege('service_role','public.kp_payment_attempts','SELECT'),
  'trusted Edge Function service role can inspect attempts');
select ok(has_table_privilege('service_role','public.kp_payment_webhook_events','INSERT')
  and has_table_privilege('service_role','public.kp_payment_webhook_events','UPDATE'),
  'trusted Edge Function service role can persist and reconcile webhook evidence');

select ok(has_function_privilege('service_role',
  'public.kp_payment_attempt_apply_verification_with_charge(text,text,bigint,text,numeric,bigint)','EXECUTE')
  and not has_function_privilege('anon',
  'public.kp_payment_attempt_apply_verification_with_charge(text,text,bigint,text,numeric,bigint)','EXECUTE')
  and not has_function_privilege('authenticated',
  'public.kp_payment_attempt_apply_verification_with_charge(text,text,bigint,text,numeric,bigint)','EXECUTE'),
  'only service role can apply verification with processor charge evidence');

select ok((select pg_get_functiondef(
  'public.kp_payment_attempt_apply_verification_with_charge(text,text,bigint,text,numeric,bigint)'::regprocedure)
  ilike '%verified provider charge conflicts%'
  and pg_get_functiondef(
  'public.kp_payment_attempt_apply_verification_with_charge(text,text,bigint,text,numeric,bigint)'::regprocedure)
  ilike '%provider_charge_minor%'
  and pg_get_functiondef(
  'public.kp_payment_attempt_apply_verification_with_charge(text,text,bigint,text,numeric,bigint)'::regprocedure)
  ilike '%kp_payment_attempt_apply_verification%'),
  'provider charge capture is idempotent and cannot overwrite conflicting verified evidence');

select ok((select prosecdef from pg_proc
  where oid='public.kp_payment_order_authorize(uuid,text,text,uuid)'::regprocedure),
  'order authorization runs in a trusted database function');
select ok((select proconfig @> array['search_path=pg_catalog, public'] from pg_proc
  where oid='public.kp_payment_attempt_apply_verification(text,text,bigint,text,numeric)'::regprocedure),
  'payment verification pins its search path');

select ok(has_function_privilege('service_role',
  'public.kp_payment_order_authorize(uuid,text,text,uuid)','EXECUTE')
  and has_function_privilege('service_role',
  'public.kp_payment_attempt_create(uuid,text)','EXECUTE')
  and has_function_privilege('service_role',
  'public.kp_payment_attempt_mark_initialized(uuid,text,text,text)','EXECUTE')
  and has_function_privilege('service_role',
  'public.kp_payment_attempt_apply_verification(text,text,bigint,text,numeric)','EXECUTE'),
  'trusted service role alone can execute payment workflow commands');
select ok(not has_function_privilege('anon',
  'public.kp_payment_attempt_create(uuid,text)','EXECUTE')
  and not has_function_privilege('authenticated',
  'public.kp_payment_attempt_create(uuid,text)','EXECUTE')
  and not has_function_privilege('anon',
  'public.kp_payment_attempt_apply_verification(text,text,bigint,text,numeric)','EXECUTE')
  and not has_function_privilege('authenticated',
  'public.kp_payment_attempt_apply_verification(text,text,bigint,text,numeric)','EXECUTE'),
  'browser roles cannot create attempts or forge verification evidence');

select ok(exists(select 1 from pg_trigger
  where tgrelid='public.kp_payment_attempts'::regclass
    and tgname='kp_payment_attempt_transition_guard' and not tgisinternal),
  'payment attempt immutable identity and state-transition trigger exists');

select ok((select pg_get_functiondef('public.kp_payment_attempt_create(uuid,text)'::regprocedure)
  ilike '%for update%' and pg_get_functiondef('public.kp_payment_attempt_create(uuid,text)'::regprocedure)
  ilike '%total_minor%' and pg_get_functiondef('public.kp_payment_attempt_create(uuid,text)'::regprocedure)
  ilike '%request_fingerprint%'),
  'attempt amount is taken from the locked order total and request is fingerprinted');
select ok((select pg_get_functiondef('public.kp_payment_order_authorize(uuid,text,text,uuid)'::regprocedure)
  ilike '%guest_access_secret_hash%' and pg_get_functiondef('public.kp_payment_order_authorize(uuid,text,text,uuid)'::regprocedure)
  ilike '%customer_user_id%'),
  'member ownership or guest access-secret hash is required before payment');
select ok((select pg_get_functiondef('public.kp_payment_attempt_apply_verification(text,text,bigint,text,numeric)'::regprocedure)
  ilike '%p_amount_minor <> v_attempt.amount_minor%'
  and pg_get_functiondef('public.kp_payment_attempt_apply_verification(text,text,bigint,text,numeric)'::regprocedure)
  ilike '%upper(p_currency) <> v_attempt.currency%'
  and pg_get_functiondef('public.kp_payment_attempt_apply_verification(text,text,bigint,text,numeric)'::regprocedure)
  ilike '%provider_reference = p_provider_reference%'),
  'provider reference, exact amount and KES currency are reconciled server-side');
select ok((select pg_get_functiondef('public.kp_payment_attempt_apply_verification(text,text,bigint,text,numeric)'::regprocedure)
  ilike '%commerce.payment.succeeded%' and pg_get_functiondef('public.kp_payment_attempt_apply_verification(text,text,bigint,text,numeric)'::regprocedure)
  ilike '%kp_commerce_audit_events%' and pg_get_functiondef('public.kp_payment_attempt_apply_verification(text,text,bigint,text,numeric)'::regprocedure)
  ilike '%kp_outbox_events%'),
  'verified success creates audit and outbox evidence');
select ok((select pg_get_functiondef('public.kp_payment_attempt_apply_verification(text,text,bigint,text,numeric)'::regprocedure)
  not ilike '%insert into public.kp_fulfilments%'
  and pg_get_functiondef('public.kp_payment_attempt_apply_verification(text,text,bigint,text,numeric)'::regprocedure)
  not ilike '%creator_earnings%'
  and pg_get_functiondef('public.kp_payment_attempt_apply_verification(text,text,bigint,text,numeric)'::regprocedure)
  not ilike '%kp_payouts%'),
  'payment verification does not trigger fulfilment, earnings or payouts');
select ok((select pg_get_functiondef('public.kp_payment_attempt_mark_initialized(uuid,text,text,text)'::regprocedure)
  ilike '%checkout.paystack.com%' and pg_get_functiondef('public.kp_payment_attempt_mark_initialized(uuid,text,text,text)'::regprocedure)
  ilike '%authorization_url%'),
  'only Paystack hosted checkout URLs are recorded');

select ok((select pg_get_functiondef('public.kp_payment_attempt_create(uuid,text)'::regprocedure)
  ilike '%order by r.id for update%'
  and pg_get_functiondef('public.kp_payment_attempt_apply_verification(text,text,bigint,text,numeric)'::regprocedure)
  ilike '%order by r.id for update%'
  and pg_get_functiondef('public.kp_payment_order_authorize(uuid,text,text,uuid)'::regprocedure)
  ilike '%order by r.id for update%'),
  'payment initialization and verification lock inventory reservations before the order to serialize safely with expiry');

select ok((select pg_get_functiondef('public.kp_payment_attempt_create(uuid,text)'::regprocedure)
  ilike '%kp_commerce_audit_events%' and pg_get_functiondef('public.kp_payment_attempt_create(uuid,text)'::regprocedure)
  ilike '%paystack_payment_attempt_created%'),
  'payment attempt creation is recorded in the append-only commerce audit');
select ok(not has_function_privilege('anon',
  'public.kp_guard_payment_attempt_transition()','EXECUTE')
  and not has_function_privilege('authenticated',
  'public.kp_guard_payment_attempt_transition()','EXECUTE'),
  'payment transition trigger function is not directly executable by browser roles');

select ok((select pg_get_functiondef('public.kp_payment_attempt_create(uuid,text)'::regprocedure)
  ilike '%A browser reload may lose its idempotency key%'
  and pg_get_functiondef('public.kp_payment_attempt_create(uuid,text)'::regprocedure)
  ilike '%order by a.created_at desc, a.id desc limit 1 for update%'),
  'a new request key resumes the one active attempt instead of creating a duplicate charge');

select ok((select pg_get_functiondef('public.kp_payment_attempt_create(uuid,text)'::regprocedure)
  ilike '%v_attempt.request_fingerprint <> v_fingerprint%'),
  'resumed active attempt must match the current immutable order amount and currency fingerprint');

select * from finish();
rollback;
