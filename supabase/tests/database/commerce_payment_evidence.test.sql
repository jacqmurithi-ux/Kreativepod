begin;
select plan(18);

select has_table('public','kp_payment_attempts','payment attempt records exist');
select has_table('public','kp_payment_webhook_events','payment webhook evidence exists');
select has_table('public','kp_idempotency_keys','idempotency registry exists');
select ok((select relrowsecurity from pg_class where oid='public.kp_payment_attempts'::regclass),'payment attempts enforce RLS');
select ok((select relrowsecurity from pg_class where oid='public.kp_payment_webhook_events'::regclass),'webhook evidence enforces RLS');
select ok((select relrowsecurity from pg_class where oid='public.kp_idempotency_keys'::regclass),'idempotency records enforce RLS');
select ok(not has_table_privilege('anon','public.kp_payment_attempts','SELECT'),'anonymous users cannot read payment attempts');
select ok(not has_table_privilege('authenticated','public.kp_payment_attempts','SELECT'),'customers cannot read raw payment attempts');
select ok(not has_table_privilege('authenticated','public.kp_payment_attempts','INSERT'),'clients cannot create payment attempts');
select ok(not has_table_privilege('authenticated','public.kp_payment_webhook_events','INSERT'),'clients cannot forge webhook evidence');
select ok(not has_table_privilege('authenticated','public.kp_idempotency_keys','SELECT'),'clients cannot inspect idempotency records');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_payment_attempts'::regclass and conname='kp_payment_attempts_id_order_uq'),'payment attempt supports order-consistent composite references');
select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='kp_payment_attempts_provider_reference_uq'),'provider references are unique when present');
select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='kp_payment_attempts_one_active_order_uq'),'only one active payment attempt per order');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_payment_webhook_events'::regclass and conname='kp_payment_webhook_provider_event_uq'),'provider event delivery is deduplicated');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_idempotency_keys'::regclass and conname='kp_idempotency_scope_key_uq'),'idempotency keys are unique per scope');
select ok(not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname ilike '%paystack%'),'this wave exposes no payment-provider RPC');
select ok(to_regprocedure('public.kp_payment_webhook_claim(text,interval)') is not null
  and has_function_privilege('service_role','public.kp_payment_webhook_claim(text,interval)','EXECUTE')
  and not has_function_privilege('anon','public.kp_payment_webhook_claim(text,interval)','EXECUTE')
  and not has_function_privilege('authenticated','public.kp_payment_webhook_claim(text,interval)','EXECUTE'),
  'webhook recovery claim is exposed only to the trusted service role');

select * from finish();
rollback;
