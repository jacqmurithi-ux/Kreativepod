begin;
select plan(9);

select has_function('public','kp_sync_commerce_finance_hold',array[]::text[],
  'refund and dispute finance hold synchronizer exists');
select ok(exists(select 1 from pg_trigger where tgname='kp_refunds_finance_hold_sync' and not tgisinternal),
  'refund state changes create or resolve finance holds');
select ok(exists(select 1 from pg_trigger where tgname='kp_disputes_finance_hold_sync' and not tgisinternal),
  'dispute state changes create or resolve finance holds');
select ok((select pg_get_functiondef('public.kp_sync_commerce_finance_hold()'::regprocedure)
  ilike '%kp_finance_reconciliation_holds%'
  and pg_get_functiondef('public.kp_sync_commerce_finance_hold()'::regprocedure)
  ilike '%refund_hold%'
  and pg_get_functiondef('public.kp_sync_commerce_finance_hold()'::regprocedure)
  ilike '%dispute_hold%'),
  'active refunds and disputes place order-level finance holds');
select ok((select pg_get_functiondef('public.kp_sync_commerce_finance_hold()'::regprocedure)
  ilike '%kp_payout_items%'
  and pg_get_functiondef('public.kp_sync_commerce_finance_hold()'::regprocedure)
  ilike '%kp_payout_item_earning_entries%'),
  'active cases freeze reserved unexecuted payout items');
select ok((select pg_get_functiondef('public.kp_sync_commerce_finance_hold()'::regprocedure)
  ilike '%status=''resolved''%'
  and pg_get_functiondef('public.kp_sync_commerce_finance_hold()'::regprocedure)
  ilike '%if not v_is_open%'),
  'resolved cases clear holds only when no other active case remains');
select ok(not has_function_privilege('authenticated','public.kp_sync_commerce_finance_hold()','EXECUTE'),
  'clients cannot manipulate finance hold synchronization directly');
select ok(not has_function_privilege('anon','public.kp_sync_commerce_finance_hold()','EXECUTE'),
  'anonymous users cannot manipulate finance hold synchronization');
select ok(not exists(select 1 from public.kp_finance_reconciliation_holds),
  'migration creates no operational holds');

select * from finish();
rollback;