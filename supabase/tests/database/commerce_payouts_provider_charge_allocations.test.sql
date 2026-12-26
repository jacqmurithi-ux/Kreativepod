begin;
select plan(31);

select has_table('public','kp_payout_destinations','payout destinations exist');
select has_table('public','kp_payout_batches','payout batches exist');
select has_table('public','kp_payout_items','payout items exist');
select has_table('public','kp_payout_events','payout events exist');
select has_table('public','kp_provider_charge_allocations','provider charge allocations exist');

select ok((select relrowsecurity from pg_class where oid='public.kp_payout_destinations'::regclass),'payout destinations enforce RLS');
select ok((select relrowsecurity from pg_class where oid='public.kp_payout_batches'::regclass),'payout batches enforce RLS');
select ok((select relrowsecurity from pg_class where oid='public.kp_payout_items'::regclass),'payout items enforce RLS');
select ok((select relrowsecurity from pg_class where oid='public.kp_payout_events'::regclass),'payout events enforce RLS');
select ok((select relrowsecurity from pg_class where oid='public.kp_provider_charge_allocations'::regclass),'provider charge allocations enforce RLS');

select ok(not has_table_privilege('authenticated','public.kp_payout_destinations','SELECT'),'clients cannot read protected payout destination references');
select ok(not has_table_privilege('authenticated','public.kp_payout_destinations','UPDATE'),'clients cannot verify payout destinations');
select ok(not has_table_privilege('authenticated','public.kp_payout_batches','INSERT'),'clients cannot create payout batches');
select ok(not has_table_privilege('authenticated','public.kp_payout_items','UPDATE'),'clients cannot execute payouts');
select ok(not has_table_privilege('authenticated','public.kp_payout_events','INSERT'),'clients cannot forge payout events');
select ok(not has_table_privilege('authenticated','public.kp_provider_charge_allocations','INSERT'),'clients cannot allocate provider charges');
select ok(exists(select 1 from pg_policy where polrelid='public.kp_payout_batches'::regclass and polname='kp_payout_batches_admin_read'),'payout batches are admin readable');
select ok(exists(select 1 from pg_policy where polrelid='public.kp_payout_items'::regclass and polname='kp_payout_items_admin_read'),'payout items are admin readable');
select ok(exists(select 1 from pg_policy where polrelid='public.kp_payout_events'::regclass and polname='kp_payout_events_admin_read'),'payout events are admin readable');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_payout_destinations'::regclass and conname='kp_payout_destinations_account_creator_fk'),'destination belongs to creator account');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_payout_items'::regclass and conname='kp_payout_items_account_creator_fk'),'payout item belongs to creator account');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_payout_items'::regclass and conname='kp_payout_items_destination_owner_fk'),'payout destination belongs to same account and creator');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_payout_batches'::regclass and conname='kp_payout_batches_maker_checker'),'payout batch enforces maker checker');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_payout_items'::regclass and conname='kp_payout_items_net_nonnegative'),'payout transfer charge cannot exceed eligible payout');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_provider_charge_allocations'::regclass and conname='kp_provider_charge_payment_order_fk'),'provider charge belongs to payment order');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_provider_charge_allocations'::regclass and conname='kp_provider_charge_item_order_creator_fk'),'provider charge item belongs to creator');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_provider_charge_allocations'::regclass and conname='kp_provider_charge_payment_item_uq'),'provider charge allocation is unique per paid item');
select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='kp_payout_destinations_one_default_uq'),'one default verified destination per account');
select ok(not exists(select 1 from public.kp_payout_batches),'no payout batch is created by migration');
select ok(not exists(select 1 from public.kp_payout_items),'no payout is created by migration');
select ok(not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname ilike '%payout_execute%'),'no payout execution RPC is enabled');

select * from finish();
rollback;
