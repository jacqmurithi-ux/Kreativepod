begin;
select plan(17);

select has_column('public','kp_fulfilments','dispatch_reference',
  'fulfilment records can retain dispatch evidence');
select has_function('public','kp_creator_fulfilment_transition',array['uuid','text','uuid','text'],
  'creator fulfilment transition RPC exists');
select ok(exists(select 1 from pg_trigger
  where tgrelid='public.kp_orders'::regclass
    and tgname='kp_orders_paid_fulfilment_workflow'
    and not tgisinternal),
  'paid-order trigger consumes reservations and creates fulfilment groups');
select ok((select prosecdef from pg_proc
  where oid='private.kp_orders_after_payment_paid()'::regprocedure),
  'paid-order workflow runs in a trusted trigger context');
select ok(not has_function_privilege('authenticated',
  'private.kp_orders_after_payment_paid()','EXECUTE')
  and not has_function_privilege('anon',
  'private.kp_orders_after_payment_paid()','EXECUTE'),
  'clients cannot invoke the paid-order trigger function');
select ok(has_function_privilege('authenticated',
  'public.kp_creator_fulfilment_transition(uuid,text,uuid,text)','EXECUTE'),
  'authenticated creators can call the guarded transition RPC');
select ok(not has_function_privilege('anon',
  'public.kp_creator_fulfilment_transition(uuid,text,uuid,text)','EXECUTE'),
  'anonymous users cannot call the creator transition RPC');
select ok((select prosecdef from pg_proc
  where oid='public.kp_creator_fulfilment_transition(uuid,text,uuid,text)'::regprocedure),
  'creator transition RPC executes behind server-side authorization');
select ok((select relrowsecurity from pg_class
  where oid='public.kp_fulfilments'::regclass),
  'creator fulfilment rows remain protected by RLS');
select ok(exists(select 1 from pg_policy
  where polrelid='public.kp_fulfilments'::regclass
    and polname='kp_fulfilments_creator_read'),
  'creator reads remain scoped to their own fulfilment groups');
select ok(not has_table_privilege('authenticated','public.kp_fulfilments','UPDATE'),
  'creators cannot bypass the transition RPC with direct updates');
select ok(not has_table_privilege('authenticated','public.kp_fulfilment_items','UPDATE'),
  'creators cannot directly alter fulfilment item states');
select ok((select pg_get_functiondef(
  'public.kp_creator_fulfilment_transition(uuid,text,uuid,text)'::regprocedure)
  ilike '%private.is_active_creator%'
  and pg_get_functiondef('public.kp_creator_fulfilment_transition(uuid,text,uuid,text)'::regprocedure)
  ilike '%payment_status <> ''paid''%'
  and pg_get_functiondef('public.kp_creator_fulfilment_transition(uuid,text,uuid,text)'::regprocedure)
  ilike '%p_request_id%'),
  'transitions require active creator membership, paid order and request idempotency');
select ok((select pg_get_functiondef(
  'private.kp_orders_after_payment_paid()'::regprocedure)
  ilike '%quantity_on_hand = quantity_on_hand -%'
  and pg_get_functiondef('private.kp_orders_after_payment_paid()'::regprocedure)
  ilike '%quantity_reserved = quantity_reserved -%'
  and pg_get_functiondef('private.kp_orders_after_payment_paid()'::regprocedure)
  ilike '%status = ''consumed''%'),
  'verified payment consumes on-hand and reserved stock atomically');

select ok((select pg_get_functiondef(
  'private.kp_orders_after_payment_paid()'::regprocedure)
  ilike '%kp_payment_attempts%'
  and pg_get_functiondef('private.kp_orders_after_payment_paid()'::regprocedure)
  ilike '%verified_at is not null%'
  and pg_get_functiondef('private.kp_orders_after_payment_paid()'::regprocedure)
  ilike '%pa.amount_minor = new.total_minor%'),
  'fulfilment requires a successful server-verified Paystack attempt matching the order total');

select ok(pg_get_function_result(
  'public.kp_creator_fulfilment_transition(uuid,text,uuid,text)'::regprocedure)
  ilike '%result_fulfilment_id uuid%'),
  'RPC output name cannot shadow the fulfilment_items.fulfilment_id column');

select ok((select pg_get_functiondef(
  'public.kp_creator_fulfilment_transition(uuid,text,uuid,text)'::regprocedure)
  ilike '%update public.kp_fulfilment_items as fi%'
  and pg_get_functiondef('public.kp_creator_fulfilment_transition(uuid,text,uuid,text)'::regprocedure)
  ilike '%where fi.fulfilment_id = p_fulfilment_id%'),
  'fulfilment item update qualifies the column that shares an output parameter name');

select * from finish();
rollback;
