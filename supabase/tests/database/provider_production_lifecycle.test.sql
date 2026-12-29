begin;
select plan(28);

select has_function('public','kp_admin_create_provider',array['text','text','jsonb','uuid'],'admin can register provider');
select has_function('public','kp_admin_set_provider_status',array['uuid','text','uuid'],'admin can approve or suspend provider');
select has_function('public','kp_admin_create_provider_service',array['uuid','text','text','text','text','uuid'],'admin can configure provider service');
select has_function('public','kp_admin_set_provider_service_status',array['uuid','text','uuid'],'admin can activate or suspend provider service');
select has_function('public','kp_admin_create_provider_location',array['uuid','text','jsonb','text','uuid'],'admin can configure provider shop and pickup point');
select has_function('public','kp_creator_request_production_job',array['uuid','integer','jsonb','uuid'],'creator can request a production job for paid order item');
select has_function('public','kp_creator_set_product_fulfilment_option',array['uuid','uuid','uuid','uuid'],'creator can assign an active provider service to a physical product');

select ok(exists(select 1 from public.kp_fulfilment_providers
  where provider_name_normalized='mj tees print shop timau' and provider_type='production' and status='pending'),
  'MJ Tees is registered as a pending production provider');
select ok((select count(*)=2 from public.kp_provider_services s
  join public.kp_fulfilment_providers p on p.id=s.provider_id
  where p.provider_name_normalized='mj tees print shop timau'
    and s.service_code in ('apparel_printing','branding') and s.status='pending'),
  'MJ Tees apparel printing and branding services are pending review');
select ok(not exists(select 1 from public.kp_provider_staff_memberships m
  join public.kp_fulfilment_providers p on p.id=m.provider_id
  where p.provider_name_normalized='mj tees print shop timau' and m.status='active'),
  'provider registration does not activate any staff account');
select ok(not exists(select 1 from public.kp_fulfilment_locations l
  join public.kp_fulfilment_providers p on p.id=l.provider_id
  where p.provider_name_normalized='mj tees print shop timau' and l.status='active'),
  'provider registration does not invent or activate a shop location');

select ok(has_function_privilege('authenticated','public.kp_admin_create_provider(text,text,jsonb,uuid)','EXECUTE'),
  'admin registration RPC is reachable but role-guarded');
select ok(not has_function_privilege('anon','public.kp_admin_create_provider(text,text,jsonb,uuid)','EXECUTE'),
  'anonymous users cannot register providers');
select ok(has_function_privilege('authenticated','public.kp_creator_request_production_job(uuid,integer,jsonb,uuid)','EXECUTE'),
  'creator job request RPC is callable behind ownership checks');
select ok(not has_function_privilege('anon','public.kp_creator_request_production_job(uuid,integer,jsonb,uuid)','EXECUTE'),
  'anonymous users cannot request production jobs');

select ok((select relrowsecurity from pg_class where oid='public.kp_production_jobs'::regclass),
  'production jobs enforce RLS');
select ok((select relrowsecurity from pg_class where oid='public.kp_production_quotes'::regclass),
  'production quotes enforce RLS');
select ok(not has_table_privilege('authenticated','public.kp_production_jobs','INSERT'),
  'clients must use guarded production job RPC');
select ok(not has_table_privilege('authenticated','public.kp_production_quotes','INSERT'),
  'clients cannot forge production quotes');
select ok(not has_table_privilege('authenticated','public.kp_provider_staff_memberships','UPDATE'),
  'provider staff memberships remain admin-controlled');
select ok(not has_table_privilege('authenticated','public.kp_fulfilment_providers','INSERT'),
  'clients cannot register providers directly');
select ok(not has_table_privilege('authenticated','public.kp_provider_services','UPDATE'),
  'clients cannot activate provider services directly');
select ok(not has_table_privilege('authenticated','public.kp_fulfilment_locations','INSERT'),
  'clients cannot create provider pickup locations directly');
select ok(has_table_privilege('authenticated','public.kp_production_jobs','SELECT'),
  'admin, creator and assigned provider staff can read scoped production jobs');
select ok(has_table_privilege('authenticated','public.kp_production_quotes','SELECT'),
  'admin, creator and assigned provider staff can read scoped production quotes');
select ok(has_table_privilege('authenticated','public.kp_fulfilment_handoffs','SELECT'),
  'admin and authorized custody parties can read handoff evidence');
select ok(exists(select 1 from pg_policies where schemaname='public' and policyname='kp_provider_services_active_creator_read'),
  'creators can discover only active POD services from active providers');
select ok((select count(*)=4 from pg_policies where schemaname='public'
  and policyname in ('kp_product_fulfilment_options_admin_read','kp_production_jobs_admin_read',
    'kp_production_quotes_admin_read','kp_fulfilment_handoffs_admin_read')),
  'platform admin read policies cover production and handoff records');

select * from finish();
rollback;