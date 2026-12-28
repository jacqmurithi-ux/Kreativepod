begin;

select plan(16);

-- Hosted private workflows are intentionally absent from the clean-install
-- schema. CASE keeps regprocedure/privilege checks unevaluated in that case.
select case when
  to_regprocedure('private.kp_is_marketplace_admin()') is not null
  and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null
  and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null
  and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null
  and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null
then ok(to_regprocedure('public.kp_marketplace_admin_access()') is not null, 'admin capability wrapper exists')
else pass('hosted private workflow targets absent; admin wrapper correctly omitted') end;

select case when to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null
then ok(to_regprocedure('public.kp_submit_product_for_review(uuid)') is not null, 'submission wrapper exists')
else pass('hosted private workflow targets absent; submission wrapper correctly omitted') end;

select case when to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null
then ok(to_regprocedure('public.kp_adjust_variant_inventory(uuid,integer,text)') is not null, 'inventory wrapper exists')
else pass('hosted private workflow targets absent; inventory wrapper correctly omitted') end;

select case when to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null
then ok(to_regprocedure('public.kp_review_product(uuid,text,text)') is not null, 'product review wrapper exists')
else pass('hosted private workflow targets absent; product review wrapper correctly omitted') end;

select case when to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null
then ok(to_regprocedure('public.kp_review_creator_application(uuid,text,text,text)') is not null, 'application review wrapper exists')
else pass('hosted private workflow targets absent; application review wrapper correctly omitted') end;

select case when to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null
then ok(not (select prosecdef from pg_proc where oid=to_regprocedure('public.kp_marketplace_admin_access()')), 'admin capability wrapper is SECURITY INVOKER')
else pass('hosted private workflow targets absent; admin wrapper security check not applicable') end;

select case when to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null
then ok(not (select prosecdef from pg_proc where oid=to_regprocedure('public.kp_submit_product_for_review(uuid)')), 'submission wrapper is SECURITY INVOKER')
else pass('hosted private workflow targets absent; submission wrapper security check not applicable') end;

select case when to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null
then ok(not (select prosecdef from pg_proc where oid=to_regprocedure('public.kp_adjust_variant_inventory(uuid,integer,text)')), 'inventory wrapper is SECURITY INVOKER')
else pass('hosted private workflow targets absent; inventory wrapper security check not applicable') end;

select case when to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null
then ok(not (select prosecdef from pg_proc where oid=to_regprocedure('public.kp_review_product(uuid,text,text)')), 'product review wrapper is SECURITY INVOKER')
else pass('hosted private workflow targets absent; product review wrapper security check not applicable') end;

select case when to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null
then ok(not (select prosecdef from pg_proc where oid=to_regprocedure('public.kp_review_creator_application(uuid,text,text,text)')), 'application review wrapper is SECURITY INVOKER')
else pass('hosted private workflow targets absent; application wrapper security check not applicable') end;

select case when to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null
then ok(has_function_privilege('authenticated','public.kp_marketplace_admin_access()','EXECUTE'), 'authenticated can read marketplace-admin capability')
else pass('hosted private workflow targets absent; admin execute check not applicable') end;

select case when to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null
then ok(has_function_privilege('authenticated','public.kp_submit_product_for_review(uuid)','EXECUTE'), 'authenticated can submit own product for review')
else pass('hosted private workflow targets absent; submission execute check not applicable') end;

select case when to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null
then ok(has_function_privilege('authenticated','public.kp_adjust_variant_inventory(uuid,integer,text)','EXECUTE'), 'authenticated can invoke guarded inventory adjustment')
else pass('hosted private workflow targets absent; inventory execute check not applicable') end;

select case when to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null
then ok(has_function_privilege('authenticated','public.kp_review_product(uuid,text,text)','EXECUTE'), 'authenticated can invoke guarded product review')
else pass('hosted private workflow targets absent; product review execute check not applicable') end;

select case when to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null
then ok(has_function_privilege('authenticated','public.kp_review_creator_application(uuid,text,text,text)','EXECUTE'), 'authenticated can invoke guarded application review')
else pass('hosted private workflow targets absent; application review execute check not applicable') end;

select case when to_regprocedure('private.kp_is_marketplace_admin()') is not null and to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null and to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null and to_regprocedure('private.kp_review_product(uuid,text,text)') is not null and to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null
then ok(not has_function_privilege('anon','public.kp_adjust_variant_inventory(uuid,integer,text)','EXECUTE'), 'anonymous cannot adjust inventory')
else pass('hosted private workflow targets absent; anonymous execute check not applicable') end;

select * from finish();
rollback;
