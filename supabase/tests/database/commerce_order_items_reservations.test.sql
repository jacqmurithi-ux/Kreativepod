begin;
select plan(18);

select has_table('public','kp_order_items','order item snapshots exist');
select has_table('public','kp_inventory_reservations','inventory reservation records exist');
select ok((select relrowsecurity from pg_class where oid='public.kp_order_items'::regclass),'order items enforce RLS');
select ok((select relrowsecurity from pg_class where oid='public.kp_inventory_reservations'::regclass),'reservations enforce RLS');
select ok(not has_table_privilege('anon','public.kp_order_items','SELECT'),'anonymous users cannot read order items');
select ok(not has_table_privilege('authenticated','public.kp_order_items','INSERT'),'clients cannot create order items');
select ok(not has_table_privilege('authenticated','public.kp_order_items','UPDATE'),'clients cannot rewrite order snapshots');
select ok(not has_table_privilege('authenticated','public.kp_inventory_reservations','SELECT'),'clients cannot inspect raw reservations');
select ok(not has_table_privilege('authenticated','public.kp_inventory_reservations','INSERT'),'clients cannot create reservations');
select ok(not has_table_privilege('authenticated','public.kp_inventory_reservations','UPDATE'),'clients cannot mutate reservations');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_order_items'::regclass and conname='kp_order_items_product_creator_fk'),'order item product must belong to its creator');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_order_items'::regclass and conname='kp_order_items_variant_product_fk'),'order item variant must belong to its product');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_order_items'::regclass and conname='kp_order_items_snapshot_arithmetic'),'order item snapshot arithmetic is constrained');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_inventory_reservations'::regclass and conname='kp_inventory_reservations_item_order_fk'),'reservation must match the order item order');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_inventory_reservations'::regclass and conname='kp_inventory_reservations_item_variant_fk'),'reservation variant must match the order item');
select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='kp_inventory_reservations_one_live_item_uq'),'one live reservation per order item is enforced');
select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='kp_inventory_reservations_variant_status_expiry_idx'),'reservation expiry worker lookup is indexed');

select ok(exists(select 1 from pg_constraint where conrelid='public.kp_order_items'::regclass and conname='kp_order_items_discount_policy_creator_fk'),'discount policy is constrained to the order-item creator');

select * from finish();
rollback;
