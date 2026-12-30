begin;
select plan(12);

select has_function('public','kp_creator_submit_payout_destination',array['text','text','uuid'],
  'creator payout destination submission RPC exists');
select has_function('public','kp_admin_verify_payout_destination',array['uuid','boolean','boolean','uuid'],
  'admin ownership verification RPC exists');
select has_function('public','kp_creator_list_payout_destinations',array[]::text[],
  'creator masked destination list RPC exists');
select has_function('public','kp_admin_list_pending_payout_destinations',array[]::text[],
  'admin masked pending destination review RPC exists');

select ok(not has_table_privilege('authenticated','public.kp_payout_destinations','SELECT'),
  'protected payout references are never directly selectable by browser clients');
select ok(not has_table_privilege('authenticated','public.kp_payout_destinations','INSERT'),
  'clients must use the guarded payout destination submission RPC');
select ok(has_function_privilege('authenticated','public.kp_creator_submit_payout_destination(text,text,uuid)','EXECUTE'),
  'active creators can submit protected payout references');
select ok(has_function_privilege('authenticated','public.kp_admin_verify_payout_destination(uuid,boolean,boolean,uuid)','EXECUTE'),
  'payout verification RPC is reachable behind the platform-admin guard');
select ok(not has_function_privilege('anon','public.kp_admin_verify_payout_destination(uuid,boolean,boolean,uuid)','EXECUTE'),
  'anonymous users cannot verify payout ownership');
select ok((select pg_get_functiondef('public.kp_admin_list_pending_payout_destinations()'::regprocedure)
  ilike '%right(d.protected_destination_reference,4)%'),
  'admin review projection masks all but the final four reference characters');
select ok((select pg_get_functiondef('public.kp_creator_list_payout_destinations()'::regprocedure)
  ilike '%right(d.protected_destination_reference,4)%'),
  'creator status projection masks all but the final four reference characters');
select ok(not exists(select 1 from public.kp_payout_destinations),
  'migration creates no payout destination or verified banking data');

select * from finish();
rollback;