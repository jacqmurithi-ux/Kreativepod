begin;
select plan(14);

select has_function('public','kp_cart_add_item',array['uuid','uuid','integer'],'authenticated add-to-cart RPC exists');
select has_function('public','kp_cart_set_quantity',array['uuid','integer'],'authenticated quantity RPC exists');
select has_function('public','kp_cart_remove_item',array['uuid'],'authenticated remove RPC exists');

select ok(has_function_privilege('authenticated','public.kp_cart_add_item(uuid,uuid,integer)','EXECUTE'),'authenticated users can add to their cart');
select ok(has_function_privilege('authenticated','public.kp_cart_set_quantity(uuid,integer)','EXECUTE'),'authenticated users can change their own cart quantity');
select ok(has_function_privilege('authenticated','public.kp_cart_remove_item(uuid)','EXECUTE'),'authenticated users can remove their own cart item');
select ok(not has_function_privilege('anon','public.kp_cart_add_item(uuid,uuid,integer)','EXECUTE'),'anonymous users cannot add cart items');
select ok(not exists (select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a where p.oid='public.kp_cart_add_item(uuid,uuid,integer)'::regprocedure and a.grantee=0 and a.privilege_type='EXECUTE'),'PUBLIC cannot execute add-to-cart');

select ok((select prosecdef from pg_proc where oid='public.kp_cart_add_item(uuid,uuid,integer)'::regprocedure),'add-to-cart is a controlled security-definer function');
select ok((select prosecdef from pg_proc where oid='public.kp_cart_set_quantity(uuid,integer)'::regprocedure),'quantity change is a controlled security-definer function');
select ok((select prosecdef from pg_proc where oid='public.kp_cart_remove_item(uuid)'::regprocedure),'remove is a controlled security-definer function');
select ok((select proconfig @> array['search_path=pg_catalog, public'] from pg_proc where oid='public.kp_cart_add_item(uuid,uuid,integer)'::regprocedure),'add-to-cart pins its search path');

select ok(not has_table_privilege('authenticated','public.kp_carts','INSERT') and not has_table_privilege('authenticated','public.kp_cart_items','INSERT') and not has_table_privilege('authenticated','public.kp_cart_items','UPDATE') and not has_table_privilege('authenticated','public.kp_cart_items','DELETE'),'browser roles still have no direct cart mutation privileges');
select ok(not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname ilike '%checkout%'),'cart RPCs do not activate checkout');

select * from finish();
rollback;
