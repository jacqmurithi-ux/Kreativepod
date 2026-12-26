begin;
select plan(23);

select has_table('public','kp_carts','cart headers exist');
select has_table('public','kp_cart_items','cart items exist');
select has_table('public','kp_orders','order headers exist');

select ok((select relrowsecurity from pg_class where oid='public.kp_carts'::regclass),'carts enforce RLS');
select ok((select relrowsecurity from pg_class where oid='public.kp_cart_items'::regclass),'cart items enforce RLS');
select ok((select relrowsecurity from pg_class where oid='public.kp_orders'::regclass),'orders enforce RLS');

select ok(not has_table_privilege('anon','public.kp_carts','SELECT'),'anonymous users cannot read carts');
select ok(not has_table_privilege('anon','public.kp_orders','SELECT'),'anonymous users cannot read orders');
select ok(not has_table_privilege('authenticated','public.kp_carts','INSERT'),'clients cannot create carts directly');
select ok(not has_table_privilege('authenticated','public.kp_cart_items','INSERT'),'clients cannot mutate cart items directly');
select ok(not has_table_privilege('authenticated','public.kp_orders','INSERT'),'clients cannot create orders directly');
select ok(not has_table_privilege('authenticated','public.kp_orders','UPDATE'),'clients cannot mutate order headers');

select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='kp_carts_one_active_user_uq'),'one active cart per signed-in customer is enforced');
select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='kp_carts_one_active_guest_uq'),'one active cart per guest token hash is enforced');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_cart_items'::regclass and conname='kp_cart_items_variant_product_fk'),'cart variant must belong to selected product');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_carts'::regclass and conname='kp_carts_identity_xor'),'cart identity is exclusive');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_orders'::regclass and conname='kp_orders_identity_xor'),'order identity is exclusive');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_orders'::regclass and conname='kp_orders_total_nonnegative'),'order discount cannot exceed subtotal');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_orders'::regclass and conname='kp_orders_delivery_snapshot'),'delivery orders require a location snapshot');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_orders'::regclass and conname='kp_orders_pkey'),'order header has a primary key');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_cart_items'::regclass and conname='kp_cart_items_cart_variant_uq'),'cart cannot contain duplicate variant rows');

select ok(not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname ilike '%checkout%'),'this wave does not expose checkout functions');
select ok((select count(*) = 3 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relname in ('kp_payment_attempts','kp_ledger_transactions','kp_payout_batches')),'payment, ledger and payout tables are defined in their later migration slices');

select * from finish();
rollback;
