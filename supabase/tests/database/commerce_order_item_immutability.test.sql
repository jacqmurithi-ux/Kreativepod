begin;
select plan(7);

select ok(exists (
  select 1 from pg_trigger
  where tgrelid = 'public.kp_order_items'::regclass
    and tgname = 'kp_order_items_immutable'
    and not tgisinternal
    and (tgtype & 16) = 16
    and (tgtype & 8) = 8
), 'order-item snapshot trigger rejects UPDATE and DELETE');

select ok(exists (
  select 1 from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'private'
    and p.proname = 'kp_reject_order_item_mutation'
    and p.prosecdef = false
), 'immutability trigger function runs as invoker');

select ok((select proconfig @> array['search_path=pg_catalog, public, private']
  from pg_proc where oid = 'private.kp_reject_order_item_mutation()'::regprocedure),
  'immutability trigger pins its search path');

select ok(not has_function_privilege('anon',
  'private.kp_reject_order_item_mutation()','EXECUTE'),
  'anonymous callers cannot execute trigger function');

select ok(not has_function_privilege('authenticated',
  'private.kp_reject_order_item_mutation()','EXECUTE'),
  'authenticated callers cannot execute trigger function');

select ok(not has_table_privilege('authenticated',
  'public.kp_order_items','UPDATE')
  and not has_table_privilege('authenticated','public.kp_order_items','DELETE'),
  'browser roles cannot mutate order-item snapshots directly');

select ok(exists (
  select 1 from pg_constraint
  where conrelid = 'public.kp_order_items'::regclass
    and conname = 'kp_order_items_snapshot_arithmetic'
), 'immutable snapshots retain arithmetic integrity constraints');

select * from finish();
rollback;
