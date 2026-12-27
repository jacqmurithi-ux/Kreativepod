begin;
select plan(12);

select ok(has_function('public','kp_guest_cart_add_item',array['text','uuid','uuid','integer']),
  'guest cart add command exists');
select ok(has_function('public','kp_guest_cart_get',array['text']),
  'guest cart read command exists');
select ok(has_function('public','kp_guest_cart_set_quantity',array['text','uuid','integer']),
  'guest cart quantity command exists');
select ok(has_function('public','kp_guest_cart_remove_item',array['text','uuid']),
  'guest cart remove command exists');

select ok(has_function_privilege('anon',
  'public.kp_guest_cart_add_item(text,uuid,uuid,integer)','EXECUTE'),
  'anonymous clients can add through the token-bound command');
select ok(has_function_privilege('anon',
  'public.kp_guest_cart_get(text)','EXECUTE'),
  'anonymous clients can read only through the token-bound command');
select ok(has_function_privilege('anon',
  'public.kp_guest_cart_set_quantity(text,uuid,integer)','EXECUTE'),
  'anonymous clients can change quantity through the token-bound command');
select ok(has_function_privilege('anon',
  'public.kp_guest_cart_remove_item(text,uuid)','EXECUTE'),
  'anonymous clients can remove through the token-bound command');

select ok(not has_function_privilege('authenticated',
  'public.kp_guest_cart_add_item(text,uuid,uuid,integer)','EXECUTE')
  and not has_function_privilege('authenticated',
  'public.kp_guest_cart_get(text)','EXECUTE')
  and not has_function_privilege('authenticated',
  'public.kp_guest_cart_set_quantity(text,uuid,integer)','EXECUTE')
  and not has_function_privilege('authenticated',
  'public.kp_guest_cart_remove_item(text,uuid)','EXECUTE'),
  'signed-in users cannot use the anonymous guest credential API');

select ok(not has_table_privilege('anon','public.kp_carts','SELECT')
  and not has_table_privilege('anon','public.kp_carts','INSERT')
  and not has_table_privilege('anon','public.kp_cart_items','SELECT')
  and not has_table_privilege('anon','public.kp_cart_items','INSERT'),
  'anonymous clients have no direct cart table access');

select ok((select prosecdef from pg_proc
  where oid='public.kp_guest_cart_add_item(text,uuid,uuid,integer)'::regprocedure)
  and (select proconfig @> array['search_path=pg_catalog, public'] from pg_proc
  where oid='public.kp_guest_cart_add_item(text,uuid,uuid,integer)'::regprocedure),
  'guest cart add command is definer-scoped with pinned search path');

select ok((select pg_get_functiondef('public.kp_guest_cart_add_item(text,uuid,uuid,integer)'::regprocedure)
  ilike '%extensions.digest%' and pg_get_functiondef('public.kp_guest_cart_get(text)'::regprocedure)
  ilike '%extensions.digest%'),
  'guest cart credentials are hashed before lookup and storage');

select * from finish();
rollback;
