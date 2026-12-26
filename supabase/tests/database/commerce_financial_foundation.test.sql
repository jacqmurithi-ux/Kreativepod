begin;
select plan(32);

select has_table('public','kp_ledger_accounts','ledger account registry exists');
select has_table('public','kp_ledger_transactions','ledger transaction registry exists');
select has_table('public','kp_ledger_entries','ledger entries exist');
select has_table('public','kp_creator_financial_accounts','creator financial accounts exist');
select has_table('public','kp_creator_earning_entries','creator earning entries exist');
select has_table('public','kp_creator_balance_snapshots','creator balance projections exist');
select has_table('public','kp_creator_earning_events','creator earning events exist');
select has_table('public','kp_creator_discount_policies','creator discount policies exist');
select has_table('public','kp_platform_fee_policies','platform fee policy registry exists');
select has_table('public','kp_platform_fee_entries','platform fee assessment records exist');
select has_table('public','kp_commission_policies','commission remains separately governed');
select has_table('public','kp_commission_entries','commission entry registry exists');

select ok(not has_table_privilege('authenticated','public.kp_ledger_accounts','INSERT'),'clients cannot create ledger accounts');
select ok(not has_table_privilege('authenticated','public.kp_ledger_entries','INSERT'),'clients cannot post ledger entries');
select ok(not has_table_privilege('authenticated','public.kp_creator_earning_entries','INSERT'),'clients cannot post creator earnings');
select ok(not has_table_privilege('authenticated','public.kp_creator_earning_entries','UPDATE'),'earning entries are not client mutable');
select ok(not has_table_privilege('authenticated','public.kp_platform_fee_entries','INSERT'),'clients cannot assess platform fees');
select ok(not has_table_privilege('authenticated','public.kp_commission_entries','INSERT'),'clients cannot post commission');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_ledger_entries'::regclass and conname='kp_ledger_entries_pkey'),'ledger entries have primary key');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_ledger_entries'::regclass and conname='kp_ledger_entries_account_creator_fk'),'creator-attributed ledger entries match account ownership');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_creator_earning_entries'::regclass and conname='kp_creator_earning_account_creator_fk'),'earning account belongs to creator');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_platform_fee_entries'::regclass and conname='kp_platform_fee_account_creator_fk'),'fee account belongs to creator');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_platform_fee_entries'::regclass and conname='kp_platform_fee_one_per_item_uq'),'platform fee assessed at most once per item');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_platform_fee_entries'::regclass and conname='kp_platform_fee_base_check'),'platform fee base excludes approved POD cost');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_creator_financial_accounts'::regclass and conname='kp_creator_financial_accounts_id_creator_uq'),'creator financial account composite key exists');
select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='kp_creator_discount_one_approved_creator_uq'),'only one approved creator-wide discount policy can be current');
select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='kp_creator_discount_one_approved_product_uq'),'only one approved product discount policy can be current');
select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='kp_platform_fee_one_approved_policy_uq'),'only one approved platform fee policy can be current per key');
select ok(not exists(select 1 from public.kp_ledger_accounts),'no chart-of-accounts rows seeded');
select ok(not exists(select 1 from public.kp_platform_fee_policies where status='approved'),'no platform fee policy activated');
select ok(not exists(select 1 from public.kp_commission_policies where status='approved'),'commission remains disabled');
select ok(not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname ilike '%ledger_post%'),'no ledger posting RPC is enabled');

select * from finish();
rollback;
