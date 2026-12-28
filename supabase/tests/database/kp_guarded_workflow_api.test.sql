begin;

select plan(
  case when
    to_regprocedure('private.kp_is_marketplace_admin()') is not null
    and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null
    and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null
    and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null
    and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null
  then 16 else 1 end
);

select pass('clean-install schema has no hosted kp_* workflow functions; wrappers correctly remain absent')
where to_regprocedure('private.kp_is_marketplace_admin()') is null
   or to_regprocedure('private.kp_submit_product_for_review(uuid)') is null
   or to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is null
   or to_regprocedure('private.kp_review_product(uuid,text,text)') is null
   or to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is null;

select ok(to_regprocedure('public.kp_marketplace_admin_access()') is not null, 'admin capability wrapper exists')
where to_regprocedure('private.kp_is_marketplace_admin()') is not null
  and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null
  and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null
  and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null
  and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null;
select ok(to_regprocedure('public.kp_submit_product_for_review(uuid)') is not null, 'submission wrapper exists')
where to_regprocedure('private.kp_is_marketplace_admin()') is not null
  and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null
  and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null
  and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null
  and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null;
select ok(to_regprocedure('public.kp_adjust_variant_inventory(uuid,integer,text)') is not null, 'inventory wrapper exists')
where to_regprocedure('private.kp_is_marketplace_admin()') is not null
  and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null
  and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null
  and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null
  and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null;
select ok(to_regprocedure('public.kp_review_product(uuid,text,text)') is not null, 'product review wrapper exists')
where to_regprocedure('private.kp_is_marketplace_admin()') is not null
  and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null
  and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null
  and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null
  and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null;
select ok(to_regprocedure('public.kp_review_creator_application(uuid,text,text,text)') is not null, 'application review wrapper exists')
where to_regprocedure('private.kp_is_marketplace_admin()') is not null
  and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null
  and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null
  and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null
  and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null;

select ok(not (select prosecdef from pg_proc where oid='public.kp_marketplace_admin_access()'::regprocedure), 'admin capability wrapper is SECURITY INVOKER')
where to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null;
select ok(not (select prosecdef from pg_proc where oid='public.kp_submit_product_for_review(uuid)'::regprocedure), 'submission wrapper is SECURITY INVOKER')
where to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null;
select ok(not (select prosecdef from pg_proc where oid='public.kp_adjust_variant_inventory(uuid,integer,text)'::regprocedure), 'inventory wrapper is SECURITY INVOKER')
where to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null;
select ok(not (select prosecdef from pg_proc where oid='public.kp_review_product(uuid,text,text)'::regprocedure), 'product review wrapper is SECURITY INVOKER')
where to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null;
select ok(not (select prosecdef from pg_proc where oid='public.kp_review_creator_application(uuid,text,text,text)'::regprocedure), 'application review wrapper is SECURITY INVOKER')
where to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null;

select ok(has_function_privilege('authenticated','public.kp_marketplace_admin_access()','EXECUTE'), 'authenticated can read marketplace-admin capability')
where to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null;
select ok(has_function_privilege('authenticated','public.kp_submit_product_for_review(uuid)','EXECUTE'), 'authenticated can submit own product for review')
where to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null;
select ok(has_function_privilege('authenticated','public.kp_adjust_variant_inventory(uuid,integer,text)','EXECUTE'), 'authenticated can invoke guarded inventory adjustment')
where to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null;
select ok(has_function_privilege('authenticated','public.kp_review_product(uuid,text,text)','EXECUTE'), 'authenticated can invoke guarded product review')
where to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null;
select ok(has_function_privilege('authenticated','public.kp_review_creator_application(uuid,text,text,text)','EXECUTE'), 'authenticated can invoke guarded application review')
where to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)','EXECUTE') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null;

select ok(not has_function_privilege('anon','public.kp_adjust_variant_inventory(uuid,integer,text)','EXECUTE'), 'anonymous cannot adjust inventory')
where to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null;

select * from finish();
rollback;
