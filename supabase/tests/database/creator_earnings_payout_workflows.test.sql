begin;
select plan(21);

select has_table('public','kp_finance_reconciliation_holds','order finance holds exist');
select has_table('public','kp_payout_item_earning_entries','payouts link immutable earning entries');
select has_function('public','kp_finance_post_order_earnings',array['uuid','uuid'],'verified order earnings posting RPC exists');
select has_function('public','kp_admin_prepare_payout_batch',array['date','text'],'scheduled payout preparation RPC exists');
select has_function('public','kp_admin_approve_payout_batch',array['uuid','uuid'],'maker-checker payout approval RPC exists');
select has_function('public','kp_payout_record_transfer_result',array['uuid','boolean','text','bigint','uuid','uuid'],'verified payout reconciliation RPC exists');

select ok(has_function_privilege('service_role','public.kp_finance_post_order_earnings(uuid,uuid)','EXECUTE'),
  'only trusted service role can post order earnings');
select ok(not has_function_privilege('authenticated','public.kp_finance_post_order_earnings(uuid,uuid)','EXECUTE'),
  'authenticated users cannot post earnings');
select ok(not has_function_privilege('authenticated','public.kp_payout_record_transfer_result(uuid,boolean,text,bigint,uuid,uuid)','EXECUTE'),
  'clients cannot forge payout transfer results');
select ok(has_function_privilege('service_role','public.kp_payout_record_transfer_result(uuid,boolean,text,bigint,uuid,uuid)','EXECUTE'),
  'trusted service role can reconcile payout transfer results');
select ok(has_function_privilege('authenticated','public.kp_admin_prepare_payout_batch(date,text)','EXECUTE'),
  'admin payout preparation is available behind admin guard');
select ok(has_function_privilege('authenticated','public.kp_admin_approve_payout_batch(uuid,uuid)','EXECUTE'),
  'admin payout approval is available behind maker-checker guard');

select ok((select relrowsecurity from pg_class where oid='public.kp_finance_reconciliation_holds'::regclass),
  'finance holds enforce RLS');
select ok((select relrowsecurity from pg_class where oid='public.kp_payout_item_earning_entries'::regclass),
  'payout earning links enforce RLS');
select ok(not has_table_privilege('authenticated','public.kp_finance_reconciliation_holds','INSERT'),
  'clients cannot create finance holds');
select ok(not has_table_privilege('authenticated','public.kp_payout_item_earning_entries','INSERT'),
  'clients cannot reserve earning entries for payouts');
select ok((select pg_get_functiondef('public.kp_admin_prepare_payout_batch(date,text)'::regprocedure) ilike '%fa.status=''active''%'),
  'payout preparation excludes suspended or closed creator financial accounts');
select ok(not exists(select 1 from public.kp_payout_batches),'migration creates no payout batches');
select ok(not exists(select 1 from public.kp_creator_earning_entries),'migration creates no creator earnings');
select ok(not exists(select 1 from pg_constraint where conrelid='public.kp_platform_fee_entries'::regclass
  and conname='kp_platform_fee_entries_ledger_transaction_id_key'),
  'a single order-level ledger transaction can support multiple item-level fee snapshots');

select ok((select pg_get_functiondef('public.kp_admin_prepare_payout_batch(date,text)'::regprocedure) ilike '%v_existing_date is distinct from p_schedule_date%'),
  'payout idempotency keys cannot be reused for a different scheduled date');

select * from finish();
rollback;