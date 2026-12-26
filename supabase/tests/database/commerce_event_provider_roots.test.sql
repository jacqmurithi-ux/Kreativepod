begin;
select plan(32);

select has_table('public','kp_outbox_events','transactional outbox exists');
select has_table('public','kp_commerce_audit_events','commerce audit exists');
select has_table('public','kp_fulfilment_providers','provider registry exists');
select has_table('public','kp_fulfilment_locations','provider and creator locations exist');
select has_table('public','kp_provider_services','provider service catalogue exists');
select has_table('public','kp_provider_staff_memberships','provider staff memberships exist');

select ok((select relrowsecurity from pg_class where oid='public.kp_outbox_events'::regclass),'outbox RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.kp_commerce_audit_events'::regclass),'audit RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.kp_fulfilment_providers'::regclass),'provider RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.kp_fulfilment_locations'::regclass),'location RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.kp_provider_services'::regclass),'service RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.kp_provider_staff_memberships'::regclass),'provider staff RLS enabled');

select ok(not has_table_privilege('authenticated','public.kp_outbox_events','SELECT'),'clients cannot inspect outbox');
select ok(not has_table_privilege('authenticated','public.kp_outbox_events','INSERT'),'clients cannot enqueue events');
select ok(not has_table_privilege('authenticated','public.kp_commerce_audit_events','INSERT'),'clients cannot forge audit events');
select ok(not has_table_privilege('authenticated','public.kp_commerce_audit_events','UPDATE'),'audit events are immutable to clients');
select ok(not has_table_privilege('authenticated','public.kp_provider_staff_memberships','INSERT'),'providers cannot invite staff');
select ok(not has_table_privilege('authenticated','public.kp_provider_staff_memberships','UPDATE'),'providers cannot change staff roles');
select ok(not has_table_privilege('anon','public.kp_fulfilment_providers','SELECT'),'provider registry is not public');
select ok((select pg_get_expr(adbin, adrelid) like '%[[:space:]]+%' from pg_attrdef where adrelid='public.kp_fulfilment_providers'::regclass and adnum=(select attnum from pg_attribute where attrelid='public.kp_fulfilment_providers'::regclass and attname='provider_name_normalized')),'provider names normalize all whitespace runs');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_fulfilment_locations'::regclass and conname='kp_fulfilment_locations_owner_xor'),'location has exactly one owner');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_fulfilment_locations'::regclass and conname='kp_fulfilment_locations_owner_type'),'location type matches owner mode');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_provider_staff_memberships'::regclass and conname='kp_provider_staff_provider_user_uq'),'provider staff identity is unique');
select ok(exists(select 1 from pg_constraint where conrelid='public.kp_provider_services'::regclass and conname='kp_provider_services_id_provider_uq'),'service has provider composite key');
select ok(exists(select 1 from pg_policy where polrelid='public.kp_fulfilment_providers'::regclass and polname='kp_provider_assigned_staff_read'),'assigned staff can read their provider');
select ok(exists(select 1 from pg_policy where polrelid='public.kp_fulfilment_locations'::regclass and polname='kp_provider_location_owner_or_staff_read'),'location owners and assigned provider staff can read scoped locations');
select ok(exists(select 1 from pg_policy where polrelid='public.kp_provider_services'::regclass and polname='kp_provider_service_assigned_staff_read'),'assigned provider staff can read provider services');
select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='kp_outbox_pending_delivery_idx'),'outbox worker lookup is indexed');
select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='kp_commerce_audit_resource_idx'),'audit resource lookup is indexed');
select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='kp_fulfilment_providers_type_status_idx'),'provider status lookup is indexed');
select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='kp_provider_staff_user_status_idx'),'provider staff lookup is indexed');
select ok(not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname ilike '%provider_invite%'),'no provider self-invitation RPC is enabled');

select * from finish();
rollback;
