begin;
select plan(14);

select has_function('public','kp_finance_post_refund_compensating_ledger',array['uuid','uuid'],
  'refund compensating ledger function exists');
select ok(has_function_privilege('service_role','public.kp_finance_post_refund_compensating_ledger(uuid,uuid)','EXECUTE'),
  'trusted service role can post refund compensating entries');
select ok(not has_function_privilege('authenticated','public.kp_finance_post_refund_compensating_ledger(uuid,uuid)','EXECUTE'),
  'browser clients cannot post refund reversals');
select ok(not has_function_privilege('anon','public.kp_refund_record_provider_result(uuid,boolean,text,uuid)','EXECUTE'),
  'anonymous users cannot forge provider refund result');
select ok(has_function_privilege('service_role','public.kp_refund_record_provider_result(uuid,boolean,text,uuid)','EXECUTE'),
  'only trusted service role can record provider refund result');

select ok((select pg_get_functiondef('public.kp_finance_post_refund_compensating_ledger(uuid,uuid)'::regprocedure)
  ilike '%partial_refund_financial_review%'
  and pg_get_functiondef('public.kp_finance_post_refund_compensating_ledger(uuid,uuid)'::regprocedure)
  ilike '%refund_financial_reversal_pending%'),
  'partial refunds and missing original earnings are held for manual review');
select ok((select pg_get_functiondef('public.kp_finance_post_refund_compensating_ledger(uuid,uuid)'::regprocedure)
  ilike '%merchandise_total_minor%'
  and pg_get_functiondef('public.kp_finance_post_refund_compensating_ledger(uuid,uuid)'::regprocedure)
  ilike '%quantity<>v_order_item.quantity%'),
  'automatic refund ledger reversal is limited to full order-item refunds');
select ok((select pg_get_functiondef('public.kp_finance_post_refund_compensating_ledger(uuid,uuid)'::regprocedure)
  ilike '%kp_ledger_post_balanced%'
  and pg_get_functiondef('public.kp_finance_post_refund_compensating_ledger(uuid,uuid)'::regprocedure)
  ilike '%kp-refund-reversal:%'),
  'refund reversal uses the balanced ledger primitive with idempotency');
select ok((select pg_get_functiondef('public.kp_finance_post_refund_compensating_ledger(uuid,uuid)'::regprocedure)
  ilike '%creator_payable_%'
  and pg_get_functiondef('public.kp_finance_post_refund_compensating_ledger(uuid,uuid)'::regprocedure)
  ilike '%kp_provider_production_payable%'
  and pg_get_functiondef('public.kp_finance_post_refund_compensating_ledger(uuid,uuid)'::regprocedure)
  ilike '%kp_platform_fee_revenue%'
  and pg_get_functiondef('public.kp_finance_post_refund_compensating_ledger(uuid,uuid)'::regprocedure)
  ilike '%kp_creator_processor_fee_recovery%'),
  'refund reverses creator, provider, platform fee and processor-charge allocations');
select ok((select pg_get_functiondef('public.kp_finance_post_refund_compensating_ledger(uuid,uuid)'::regprocedure)
  ilike '%status=''reversed''%'
  and pg_get_functiondef('public.kp_finance_post_refund_compensating_ledger(uuid,uuid)'::regprocedure)
  ilike '%reversal_of_entry_id%'
  and pg_get_functiondef('public.kp_finance_post_refund_compensating_ledger(uuid,uuid)'::regprocedure)
  ilike '%kp_creator_earning_events%'),
  'refund records append immutable earning reversal evidence');
select ok((select pg_get_functiondef('public.kp_finance_post_refund_compensating_ledger(uuid,uuid)'::regprocedure)
  ilike '%kp_payout_item_earning_entries%'
  and pg_get_functiondef('public.kp_finance_post_refund_compensating_ledger(uuid,uuid)'::regprocedure)
  ilike '%eligible_payout_minor%'),
  'refund prevents reserved earning entries from remaining in a future payout');
select ok((select pg_get_functiondef('public.kp_refund_record_provider_result(uuid,boolean,text,uuid)'::regprocedure)
  ilike '%kp_finance_post_refund_compensating_ledger%'
  and pg_get_functiondef('public.kp_refund_record_provider_result(uuid,boolean,text,uuid)'::regprocedure)
  ilike '%commerce.refund.provider_result%'),
  'provider-confirmed successful refund invokes finance reconciliation and emits an outbox event');
select ok((select pg_get_functiondef('public.kp_refund_record_provider_result(uuid,boolean,text,uuid)'::regprocedure)
  not ilike '%paystack.refund%'
  and pg_get_functiondef('public.kp_refund_record_provider_result(uuid,boolean,text,uuid)'::regprocedure)
  not ilike '%http%'),
  'refund result recorder does not initiate external provider calls');
select ok(not exists(select 1 from public.kp_finance_reconciliation_holds),
  'migration does not create live finance holds');

select * from finish();
rollback;