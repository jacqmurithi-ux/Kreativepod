begin;
select plan(18);

select has_function('public','kp_creator_handoff_job_to_provider',array['uuid','uuid'],
  'creator-to-provider custody handoff RPC exists');
select has_function('public','kp_provider_update_production_job_status',array['uuid','text','uuid'],
  'provider production status transition RPC exists');
select has_function('public','kp_provider_create_return_handoff',array['uuid','uuid'],
  'provider-to-creator return handoff RPC exists');
select has_function('public','kp_creator_create_customer_handoff',array['uuid','uuid'],
  'creator-to-customer pickup or delivery handoff RPC exists');
select has_function('public','kp_confirm_fulfilment_handoff',array['uuid','text','uuid'],
  'receiving-party handoff confirmation RPC exists');

select ok(exists(select 1 from pg_policies where schemaname='public'
  and policyname='kp_fulfilment_handoffs_customer_read'),
  'customers can read handoffs for their own orders');
select ok(not has_table_privilege('authenticated','public.kp_fulfilment_handoffs','INSERT'),
  'all custody records must be created through scoped workflow RPCs');
select ok(not has_table_privilege('authenticated','public.kp_fulfilment_handoffs','UPDATE'),
  'clients cannot forge or rewrite custody confirmation');

select ok((select pg_get_functiondef('public.kp_creator_handoff_job_to_provider(uuid,uuid)'::regprocedure)
  ilike '%status<>''approved''%' and pg_get_functiondef('public.kp_creator_handoff_job_to_provider(uuid,uuid)'::regprocedure)
  ilike '%accepted_quote_id%'),
  'creator can hand over only an approved job with an accepted quote');
select ok((select pg_get_functiondef('public.kp_provider_update_production_job_status(uuid,text,uuid)'::regprocedure)
  ilike '%status not in%' and pg_get_functiondef('public.kp_provider_update_production_job_status(uuid,text,uuid)'::regprocedure)
  ilike '%sum(other.quantity)%'),
  'provider production completion checks allocated quantities and valid state progression');
select ok((select pg_get_functiondef('public.kp_provider_create_return_handoff(uuid,uuid)'::regprocedure)
  ilike '%v_job.status<>''completed''%' and pg_get_functiondef('public.kp_provider_create_return_handoff(uuid,uuid)'::regprocedure)
  ilike '%custody_out%'),
  'provider can return only completed production jobs');
select ok((select pg_get_functiondef('public.kp_creator_create_customer_handoff(uuid,uuid)'::regprocedure)
  ilike '%custody_out%'' and pg_get_functiondef('public.kp_creator_create_customer_handoff(uuid,uuid)'::regprocedure)
  ilike '%status=''confirmed''%'),
  'creator must confirm provider return before customer handoff');
select ok((select pg_get_functiondef('public.kp_confirm_fulfilment_handoff(uuid,text,uuid)'::regprocedure)
  ilike '%to_creator_id=v_actor%' and pg_get_functiondef('public.kp_confirm_fulfilment_handoff(uuid,text,uuid)'::regprocedure)
  ilike '%to_customer_user_id=v_actor%' and pg_get_functiondef('public.kp_confirm_fulfilment_handoff(uuid,text,uuid)'::regprocedure)
  ilike '%to_provider_id%'),
  'only the intended receiving creator, customer or assigned provider staff can confirm');
select ok((select pg_get_functiondef('public.kp_confirm_fulfilment_handoff(uuid,text,uuid)'::regprocedure)
  ilike '%proof_reference%' and pg_get_functiondef('public.kp_confirm_fulfilment_handoff(uuid,text,uuid)'::regprocedure)
  ilike '%confirmed_at%'),
  'handoff confirmation stores proof reference and timestamp');
select ok((select pg_get_functiondef('public.kp_confirm_fulfilment_handoff(uuid,text,uuid)'::regprocedure)
  ilike '%payment_status=''paid''%' and pg_get_functiondef('public.kp_confirm_fulfilment_handoff(uuid,text,uuid)'::regprocedure)
  ilike '%commerce.handoff.confirmed%'),
  'confirmed handoffs emit a notification outbox event');
select ok((select pg_get_functiondef('public.kp_creator_handoff_job_to_provider(uuid,uuid)'::regprocedure)
  ilike '%payment_status=''paid''%'),
  'creator cannot transfer custody for an unpaid or reversed order');
select ok((select pg_get_functiondef('public.kp_provider_update_production_job_status(uuid,text,uuid)'::regprocedure)
  ilike '%payment_status=''paid''%'),
  'provider cannot advance production after payment reversal');
select ok(not exists(select 1 from public.kp_fulfilment_handoffs),
  'migration creates no custody or delivery records');

select * from finish();
rollback;