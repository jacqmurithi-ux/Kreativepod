begin;
select plan(21);

select has_table('public','kp_digital_assets','digital asset metadata exists');
select has_table('public','kp_digital_entitlements','digital entitlements exist');
select has_table('public','kp_digital_access_events','digital access audit exists');
select ok((select relrowsecurity from pg_class where oid='public.kp_digital_assets'::regclass),'digital assets enforce RLS');
select ok((select relrowsecurity from pg_class where oid='public.kp_digital_entitlements'::regclass),'digital entitlements enforce RLS');
select ok((select relrowsecurity from pg_class where oid='public.kp_digital_access_events'::regclass),'digital access events enforce RLS');
select ok(not has_table_privilege('anon','public.kp_digital_assets','SELECT'),'digital assets are not public');
select ok(not has_table_privilege('authenticated','public.kp_digital_entitlements','SELECT'),'customers cannot read raw entitlement credentials');
select ok(not has_table_privilege('authenticated','public.kp_digital_entitlements','INSERT'),'clients cannot grant entitlements');
select ok(not has_table_privilege('authenticated','public.kp_digital_entitlements','UPDATE'),'clients cannot change entitlement state');
select ok(not has_table_privilege('authenticated','public.kp_digital_access_events','INSERT'),'clients cannot forge access events');
select ok(not has_table_privilege('authenticated','public.kp_digital_access_events','UPDATE'),'access events are immutable to clients');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_digital_assets'::regclass and conname='kp_digital_assets_product_creator_fk'),'asset product belongs to creator');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_digital_assets'::regclass and conname='kp_digital_assets_variant_product_fk'),'asset variant belongs to product');
select ok(exists(select 1 from pg_index i join pg_class x on x.oid=i.indexrelid where x.relname='kp_digital_assets_one_active_product_level_uq' and i.indisunique and i.indnkeyatts=1 and pg_get_expr(i.indpred,i.indrelid) like '%variant_id IS NULL%' and pg_get_expr(i.indpred,i.indrelid) like '%status = ''active''%'),'only one active product-level digital asset is permitted');
select ok(exists(select 1 from pg_index i join pg_class x on x.oid=i.indexrelid where x.relname='kp_digital_assets_one_active_variant_uq' and i.indisunique and i.indnkeyatts=2 and pg_get_indexdef(i.indexrelid,1,true)='product_id' and pg_get_indexdef(i.indexrelid,2,true)='variant_id'),'only one active digital asset is permitted per variant');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_digital_entitlements'::regclass and conname='kp_digital_entitlements_order_creator_fk'),'entitlement order item belongs to creator');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_digital_entitlements'::regclass and conname='kp_digital_entitlements_asset_creator_fk'),'entitlement asset belongs to creator');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_digital_entitlements'::regclass and conname='kp_digital_entitlements_identity_xor'),'entitlement identity is exclusive');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_digital_access_events'::regclass and conname='kp_digital_access_request_event_uq'),'access events are retry safe');
select ok(not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname ilike '%digital_download%'),'no digital download issuer is enabled');

select * from finish();
rollback;
