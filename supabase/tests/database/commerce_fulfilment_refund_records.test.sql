begin;
select plan(26);

select has_table('public','kp_fulfilments','fulfilment groups exist');
select has_table('public','kp_fulfilment_items','fulfilment item allocations exist');
select has_table('public','kp_refunds','refund records exist');
select has_table('public','kp_refund_items','refund item allocations exist');

select ok((select relrowsecurity from pg_class where oid='public.kp_fulfilments'::regclass),'fulfilments enforce RLS');
select ok((select relrowsecurity from pg_class where oid='public.kp_fulfilment_items'::regclass),'fulfilment items enforce RLS');
select ok((select relrowsecurity from pg_class where oid='public.kp_refunds'::regclass),'refunds enforce RLS');
select ok((select relrowsecurity from pg_class where oid='public.kp_refund_items'::regclass),'refund items enforce RLS');

select ok(not has_table_privilege('authenticated','public.kp_fulfilments','INSERT'),'clients cannot create fulfilments');
select ok(not has_table_privilege('authenticated','public.kp_fulfilment_items','UPDATE'),'clients cannot change fulfilment allocations');
select ok(not has_table_privilege('authenticated','public.kp_refunds','INSERT'),'clients cannot create refund records');
select ok(not has_table_privilege('authenticated','public.kp_refunds','UPDATE'),'clients cannot approve or execute refunds');
select ok(not has_table_privilege('authenticated','public.kp_refund_items','INSERT'),'clients cannot allocate refunds');

select ok(exists(select 1 from pg_constraint where conrelid='public.kp_fulfilment_items'::regclass and conname='kp_fulfilment_items_fulfilment_owner_fk'),'fulfilment item belongs to same creator/order group');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_fulfilment_items'::regclass and conname='kp_fulfilment_items_order_item_owner_fk'),'fulfilment item references same creator/order item');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_refunds'::regclass and conname='kp_refunds_payment_order_fk'),'refund payment attempt belongs to same order');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_refund_items'::regclass and conname='kp_refund_items_refund_order_fk'),'refund item belongs to same refund order');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_refund_items'::regclass and conname='kp_refund_items_order_item_order_fk'),'refund item belongs to same order item');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_refunds'::regclass and conname='kp_refunds_approval_separation'),'refund requester cannot approve own request');
select ok(exists(select 1 from pg_policy where polrelid='public.kp_fulfilments'::regclass and polname='kp_fulfilments_provider_staff_read'),'assigned provider staff can read assigned fulfilments');
select ok(exists(select 1 from pg_policy where polrelid='public.kp_fulfilment_items'::regclass and polname='kp_fulfilment_items_provider_staff_read'),'assigned provider staff can read fulfilment items');
select ok(exists(select 1 from pg_policy where polrelid='public.kp_order_status_events'::regclass and polname='kp_order_status_events_creator_read'),'creators can read events for their order items');
select ok(exists(select 1 from pg_policy where polrelid='public.kp_refund_items'::regclass and polname='kp_refund_items_creator_read'),'creators can read refund allocations for their own items');
select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='kp_fulfilments_creator_status_idx'),'creator fulfilment lookup is indexed');
select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='kp_refunds_status_created_idx'),'refund processing lookup is indexed');
select ok(not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname ilike '%refund_execute%'),'no provider refund execution function is enabled');

select * from finish();
rollback;
