begin;
select plan(13);
select has_function('public','kp_guest_confirm_fulfilment_handoff',array['text','text','uuid','text','uuid'],
  'guest handoff confirmation RPC exists');
select ok(has_function_privilege('anon','public.kp_guest_confirm_fulfilment_handoff(text,text,uuid,text,uuid)','EXECUTE'),
  'guest can call the credential-verifying handoff RPC');
select ok(not has_function_privilege('authenticated','public.kp_guest_confirm_fulfilment_handoff(text,text,uuid,text,uuid)','EXECUTE'),
  'signed-in clients cannot use the guest-only confirmation endpoint');
select ok((select pg_get_functiondef('public.kp_guest_confirm_fulfilment_handoff(text,text,uuid,text,uuid)'::regprocedure)
  ilike '%guest_access_secret_hash%' and pg_get_functiondef('public.kp_guest_confirm_fulfilment_handoff(text,text,uuid,text,uuid)'::regprocedure)
  ilike '%extensions.digest%' and pg_get_functiondef('public.kp_guest_confirm_fulfilment_handoff(text,text,uuid,text,uuid)'::regprocedure)
  ilike '%status=''paid''%'),
  'guest confirmation verifies the private access-secret hash and paid order status');
select ok((select pg_get_functiondef('public.kp_guest_confirm_fulfilment_handoff(text,text,uuid,text,uuid)'::regprocedure)
  ilike '%to_party_snapshot->>''party_type''=''guest_customer''%' and pg_get_functiondef('public.kp_guest_confirm_fulfilment_handoff(text,text,uuid,text,uuid)'::regprocedure)
  ilike '%order_number=btrim(p_order_number)%'),
  'guest confirmation is scoped to the supplied order and guest handoff');
select ok((select pg_get_functiondef('public.kp_guest_confirm_fulfilment_handoff(text,text,uuid,text,uuid)'::regprocedure)
  ilike '%handoff_type in (''pickup'',''delivery'')%' and pg_get_functiondef('public.kp_guest_confirm_fulfilment_handoff(text,text,uuid,text,uuid)'::regprocedure)
  ilike '%status=''pending''%'),
  'only a pending pickup or delivery handoff can be confirmed');
select ok((select pg_get_functiondef('public.kp_guest_confirm_fulfilment_handoff(text,text,uuid,text,uuid)'::regprocedure)
  ilike '%set status=''completed''%' and pg_get_functiondef('public.kp_guest_confirm_fulfilment_handoff(text,text,uuid,text,uuid)'::regprocedure)
  ilike '%confirmed_at=now()%'),
  'confirmation records proof and completes the fulfilment item');
select ok((select pg_get_functiondef('public.kp_creator_create_customer_handoff(uuid,uuid)'::regprocedure)
  ilike '%guest_customer%' and pg_get_functiondef('public.kp_creator_create_customer_handoff(uuid,uuid)'::regprocedure)
  ilike '%guest_contact_name%'),
  'creator can create a guest handoff without assigning a user identity');
select ok((select pg_get_functiondef('public.kp_guest_confirm_fulfilment_handoff(text,text,uuid,text,uuid)'::regprocedure)
  ilike '%guest_fulfilment_handoff_confirmed%' and pg_get_functiondef('public.kp_guest_confirm_fulfilment_handoff(text,text,uuid,text,uuid)'::regprocedure)
  ilike '%commerce.handoff.confirmed%'),
  'guest confirmation is audited and emits the standard outbox event');
select has_function('public','kp_guest_list_pending_fulfilment_handoffs',array['text','text'],
  'guest can list only pending handoffs after credential verification');
select ok(has_function_privilege('anon','public.kp_guest_list_pending_fulfilment_handoffs(text,text)','EXECUTE'),
  'anonymous guest can retrieve their pending handoff identifiers');
select ok(not has_function_privilege('authenticated','public.kp_guest_list_pending_fulfilment_handoffs(text,text)','EXECUTE'),
  'signed-in clients cannot invoke the guest-only handoff lookup');
select ok(not exists(select 1 from public.kp_fulfilment_handoffs),
  'migration creates no customer handoff records');
select * from finish();
rollback;
