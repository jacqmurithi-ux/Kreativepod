begin;
select plan(30);

select has_table('public','kp_customer_addresses','customer address records exist');
select has_table('public','kp_order_status_events','order status event records exist');
select has_table('public','kp_product_fulfilment_options','product fulfilment options exist');
select has_table('public','kp_production_jobs','production jobs exist');
select has_table('public','kp_production_quotes','production quotes exist');
select has_table('public','kp_fulfilment_handoffs','typed fulfilment handoffs exist');

select ok((select relrowsecurity from pg_class where oid='public.kp_customer_addresses'::regclass),'addresses enforce RLS');
select ok((select relrowsecurity from pg_class where oid='public.kp_order_status_events'::regclass),'order status events enforce RLS');
select ok((select relrowsecurity from pg_class where oid='public.kp_product_fulfilment_options'::regclass),'fulfilment options enforce RLS');
select ok((select relrowsecurity from pg_class where oid='public.kp_production_jobs'::regclass),'production jobs enforce RLS');
select ok((select relrowsecurity from pg_class where oid='public.kp_production_quotes'::regclass),'production quotes enforce RLS');
select ok((select relrowsecurity from pg_class where oid='public.kp_fulfilment_handoffs'::regclass),'handoffs enforce RLS');

select ok(not has_table_privilege('authenticated','public.kp_order_status_events','INSERT'),'clients cannot forge order status events');
select ok(not has_table_privilege('authenticated','public.kp_production_jobs','UPDATE'),'clients cannot change production state directly');
select ok(not has_table_privilege('authenticated','public.kp_production_quotes','INSERT'),'clients cannot submit provider quotes directly');
select ok(not has_table_privilege('authenticated','public.kp_fulfilment_handoffs','UPDATE'),'handoff evidence is not client mutable');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_production_jobs'::regclass and conname='kp_production_jobs_service_provider_fk'),'production service belongs to same provider');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_production_jobs'::regclass and conname='kp_production_jobs_accepted_quote_fk'),'accepted quote must belong to same job');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_production_quotes'::regclass and conname='kp_production_quotes_job_id_uq'),'quote exposes job-scoped candidate key');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_fulfilment_handoffs'::regclass and conname='kp_fulfilment_handoffs_fulfilment_owner_fk'),'handoff fulfilment matches order and creator');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_fulfilment_handoffs'::regclass and conname='kp_fulfilment_handoffs_production_job_fk'),'handoff production job matches order item');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_fulfilment_handoffs'::regclass and conname='kp_fulfilment_handoffs_from_party_xor'),'handoff source is exactly one typed party');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_fulfilment_handoffs'::regclass and conname='kp_fulfilment_handoffs_to_party_xor'),'handoff destination is exactly one typed party');
select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='kp_product_fulfilment_options_one_default_uq'),'one active default fulfilment option per product');
select ok(not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname ilike '%production_allocate%'),'no production allocator is enabled');
select ok(not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname ilike '%handoff_confirm%'),'no custody confirmation function is enabled');
select ok(not exists(select 1 from public.kp_production_jobs),'no production jobs are activated by migration');

select ok(exists(select 1 from pg_policy where polrelid='public.kp_production_jobs'::regclass and polname='kp_production_jobs_provider_staff_read'),'assigned provider staff can read production jobs');
select ok(exists(select 1 from pg_policy where polrelid='public.kp_production_quotes'::regclass and polname='kp_production_quotes_provider_staff_read'),'assigned provider staff can read their submitted quotes');
select ok(exists(select 1 from pg_policy where polrelid='public.kp_fulfilment_handoffs'::regclass and polname='kp_fulfilment_handoffs_provider_staff_read'),'assigned provider staff can read provider handoffs');

select * from finish();
rollback;
