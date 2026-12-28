begin;
select plan(16);

select ok(has_function('public','kp_marketplace_admin_access',''), 'admin capability wrapper exists');
select ok(has_function('public','kp_submit_product_for_review','uuid'), 'submission wrapper exists');
select ok(has_function('public','kp_adjust_variant_inventory','uuid, integer, text'), 'inventory wrapper exists');
select ok(has_function('public','kp_review_product','uuid, text, text'), 'product review wrapper exists');
select ok(has_function('public','kp_review_creator_application','uuid, text, text, text'), 'application review wrapper exists');

select ok(not (select prosecdef from pg_proc where oid='public.kp_marketplace_admin_access()'::regprocedure), 'admin capability wrapper is SECURITY INVOKER');
select ok(not (select prosecdef from pg_proc where oid='public.kp_submit_product_for_review(uuid)'::regprocedure), 'submission wrapper is SECURITY INVOKER');
select ok(not (select prosecdef from pg_proc where oid='public.kp_adjust_variant_inventory(uuid,integer,text)'::regprocedure), 'inventory wrapper is SECURITY INVOKER');
select ok(not (select prosecdef from pg_proc where oid='public.kp_review_product(uuid,text,text)'::regprocedure), 'product review wrapper is SECURITY INVOKER');
select ok(not (select prosecdef from pg_proc where oid='public.kp_review_creator_application(uuid,text,text,text)'::regprocedure), 'application review wrapper is SECURITY INVOKER');

select ok(has_function_privilege('authenticated','public.kp_marketplace_admin_access()','EXECUTE'), 'authenticated can read marketplace-admin capability');
select ok(has_function_privilege('authenticated','public.kp_submit_product_for_review(uuid)','EXECUTE'), 'authenticated can submit own product for review');
select ok(has_function_privilege('authenticated','public.kp_adjust_variant_inventory(uuid,integer,text)','EXECUTE'), 'authenticated can invoke guarded inventory adjustment');
select ok(has_function_privilege('authenticated','public.kp_review_product(uuid,text,text)','EXECUTE'), 'authenticated can invoke guarded product review');
select ok(has_function_privilege('authenticated','public.kp_review_creator_application(uuid,text,text,text)','EXECUTE'), 'authenticated can invoke guarded application review');

select ok(not has_function_privilege('anon','public.kp_adjust_variant_inventory(uuid,integer,text)','EXECUTE'), 'anonymous cannot adjust inventory');
select * from finish();
rollback;
