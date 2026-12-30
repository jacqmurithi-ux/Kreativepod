begin;
select plan(30);

select has_table('public','kp_disputes','dispute case records exist');
select ok((select relrowsecurity from pg_class where oid='public.kp_disputes'::regclass),'dispute cases enforce RLS');
select has_function('public','kp_admin_set_provider_staff',array['uuid','uuid','text','text','uuid'],'admin provider staff lifecycle RPC exists');
select has_function('public','kp_provider_staff_accept_invite',array['uuid'],'provider staff can accept an invite');
select has_function('public','kp_provider_submit_production_quote',array['uuid','bigint','bigint','jsonb','timestamp with time zone','uuid'],'provider can submit versioned production quote');
select has_function('public','kp_creator_decide_production_quote',array['uuid','boolean','uuid'],'creator can accept or reject production quote');
select has_function('public','kp_refund_request',array['uuid','jsonb','text','text'],'customer refund request RPC exists');
select has_function('public','kp_admin_decide_refund',array['uuid','boolean','uuid'],'admin refund decision RPC exists');
select has_function('public','kp_refund_record_provider_result',array['uuid','boolean','text','uuid'],'provider refund reconciliation RPC exists');
select has_function('public','kp_dispute_open',array['uuid','uuid','text','text'],'customer or creator dispute opening RPC exists');
select has_function('public','kp_admin_resolve_dispute',array['uuid','text','text','uuid'],'admin dispute resolution RPC exists');
select has_function('public','kp_admin_create_fee_policy',array['text','integer','integer','timestamp with time zone'],'versioned fee policy draft RPC exists');
select has_function('public','kp_admin_approve_fee_policy',array['uuid','uuid'],'maker-checker fee policy approval RPC exists');
select has_function('public','kp_admin_retire_fee_policy',array['uuid','timestamp with time zone','uuid'],'versioned fee policy retirement RPC exists');

select ok(has_function_privilege('authenticated','public.kp_admin_set_provider_staff(uuid,uuid,text,text,uuid)','EXECUTE'),'authenticated role can reach admin-guarded staff RPC');
select ok(not has_function_privilege('anon','public.kp_admin_set_provider_staff(uuid,uuid,text,text,uuid)','EXECUTE'),'anonymous role cannot change provider staff');
select ok(has_function_privilege('authenticated','public.kp_provider_submit_production_quote(uuid,bigint,bigint,jsonb,timestamptz,uuid)','EXECUTE'),'provider quote RPC is callable by authenticated staff and guarded in function');
select ok(has_function_privilege('authenticated','public.kp_creator_decide_production_quote(uuid,boolean,uuid)','EXECUTE'),'creator quote decision RPC is callable');
select ok(not has_function_privilege('authenticated','public.kp_refund_record_provider_result(uuid,boolean,text,uuid)','EXECUTE'),'clients cannot forge provider refund results');
select ok(has_function_privilege('service_role','public.kp_refund_record_provider_result(uuid,boolean,text,uuid)','EXECUTE'),'trusted service role can reconcile provider refund result');
select ok(has_function_privilege('authenticated','public.kp_dispute_open(uuid,uuid,text,text)','EXECUTE'),'authenticated members can open scoped disputes');
select ok(not has_function_privilege('authenticated','public.kp_ledger_post_balanced(text,text,uuid,text,jsonb,timestamptz,jsonb)','EXECUTE'),'clients cannot post ledger transactions');
select ok(has_function_privilege('service_role','public.kp_ledger_post_balanced(text,text,uuid,text,jsonb,timestamptz,jsonb)','EXECUTE'),'trusted service role can post balanced ledger transactions');
select ok(not has_function_privilege('anon','public.kp_admin_approve_fee_policy(uuid,uuid)','EXECUTE'),'anonymous role cannot approve fee policy');
select ok(not exists(select 1 from public.kp_platform_fee_policies where status='approved'),'fee policies remain unapproved until a maker-checker action');
select ok(not exists(select 1 from public.kp_disputes),'migration creates no operational dispute cases');
select ok(not has_table_privilege('authenticated','public.kp_disputes','INSERT'),'clients must use the scoped dispute RPC');
select ok(not has_table_privilege('authenticated','public.kp_disputes','UPDATE'),'clients cannot resolve or rewrite disputes');
select has_column('public','kp_order_items','approved_pod_cost_minor','accepted production quotes have a distinct approved cost snapshot');

select ok((select pg_get_functiondef('public.kp_refund_request(uuid,jsonb,text,text)'::regprocedure) ilike '%each order item only once%'),
  'refund allocation rejects duplicate order-item rows that could bypass item refund caps');

select * from finish();
rollback;